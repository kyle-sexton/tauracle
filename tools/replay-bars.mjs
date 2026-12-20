import { existsSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { parseArgs } from 'node:util';
import { loadConfig, repoRoot } from './config.mjs';
import { savePath } from './journal.mjs';
import { createEngine, globalAsJson, readGlobals } from './lua.mjs';
import { buildPlan, pickResearch, renderPlanLua } from './plan.mjs';

const CLASS_IDS = {
  WARRIOR: 1,
  PALADIN: 2,
  HUNTER: 3,
  ROGUE: 4,
  PRIEST: 5,
  SHAMAN: 7,
  MAGE: 8,
  WARLOCK: 9,
  DRUID: 11,
};

const FILES = [
  'Core/Boot.lua',
  '@plan',
  'Core/Facade.lua',
  'Core/ClientApi/Base.lua',
  'Core/ClientApi/Items.lua',
  'Core/ClientApi/Spells.lua',
  'Core/ClientApi/Settings.lua',
  'Core/ClientApi/Bars.lua',
  'Core/ClientApi/Frames.lua',
  'Core/ClientApi/Spellbook.lua',
  'Core/ClientApi/Group.lua',
  'Core/Events.lua',
  'Core/CombatQueue.lua',
  'Kernel/Journal.lua',
  'Kernel/Plan.lua',
  'Kernel/Settings.lua',
  'Kernel/Features.lua',
  'Kernel/Notices.lua',
  'Adapters/Settings/Memory.lua',
  'Display/Dialog.lua',
  'Features/Quests/Options.lua',
  'Features/Gear/Options.lua',
  'Features/Training/Options.lua',
  'Features/Talents/Options.lua',
  'Features/Gathering/Options.lua',
  'Features/Settings/Options.lua',
  'Features/Route/Options.lua',
  'Features/Automation/Options.lua',
  'Features/CombatSetup/Options.lua',
  'Features/CombatSetup/Service.lua',
  'Features/CombatSetup/Confirm.lua',
  'Features/CombatSetup/Setup.lua',
  'Features/BarLayout/Service.lua',
  'Features/BarLayout/Preview.lua',
  'Features/Context/Service.lua',
  'Features/Context/Options.lua',
  'Features/Context/Live.lua',
];

const toLua = (v) => {
  if (Array.isArray(v)) return `{${v.map(toLua).join(',')}}`;
  if (v && typeof v === 'object')
    return `{${Object.entries(v)
      .map(([k, x]) => `[${/^\d+$/.test(k) ? k : JSON.stringify(k)}]=${toLua(x)}`)
      .join(',')}}`;
  return v === null || v === undefined
    ? 'nil'
    : typeof v === 'string'
      ? JSON.stringify(v)
      : String(v);
};

/** [{ name, body }] of a macros-cache.txt: `VER 3 <id> "<name>" "<icon>"`, the body, then `END`. */
export function parseMacrosCache(text) {
  const out = [];
  let cur = null;
  for (const line of text.split(/\r?\n/)) {
    const head = line.match(/^VER \d+ \S+ "([^"]*)" "[^"]*"$/);
    if (head) cur = { name: head[1], lines: [] };
    else if (line === 'END' && cur) {
      out.push({ name: cur.name, body: cur.lines.join('\n') });
      cur = null;
    } else if (cur) cur.lines.push(line);
  }
  return out;
}

/** slot -> { kind, name, id? } of a journal slot line ("1=macro:TAUR_Attack,3=spell:Moonfire:8926"). */
export function parseSlots(line) {
  const out = {};
  for (const part of String(line ?? '').split(/,(?=\d+=)/)) {
    const m = part.match(/^(\d+)=(\w+):(.*)$/);
    if (!m) continue;
    const [, slot, kind, rest] = m;
    const id = rest.match(/^(.*):(\d+)$/);
    out[slot] = id ? { kind, name: id[1], id: Number(id[2]) } : { kind, name: rest };
  }
  return out;
}

/** id -> { name, level, rank, classMask } of Forever's spell list (wowhead-list/spell.jsonl). */
export function readForeverSpells(dir) {
  const out = new Map();
  for (const line of readFileSync(join(dir, 'out', 'wowhead-list', 'spell.jsonl'), 'utf8').split(
    '\n',
  )) {
    if (!line) continue;
    const r = JSON.parse(line);
    out.set(r.id, {
      name: r.fields?.name,
      level: r.fields?.level ?? 0,
      rank: r.fields?.rank,
      classMask: r.fields?.classMask,
    });
  }
  return out;
}

/** The class whose Forever class mask the most of these spell ids carry. */
export function classOf(ids, spells) {
  const count = new Map();
  for (const id of ids) {
    const mask = spells.get(Number(id))?.classMask ?? 0;
    for (const [file, classId] of Object.entries(CLASS_IDS))
      if (mask & (2 ** (classId - 1))) count.set(file, (count.get(file) ?? 0) + 1);
  }
  return [...count].sort((a, b) => b[1] - a[1])[0]?.[0];
}

const lastOf = (entries, kind) => entries.findLast((e) => e.kind === kind);

/**
 * The character's spellbook, one entry per spell at its highest rank: the book the last preview saw
 * (barLayout.seen), and each spell the notice named since (barLayout.noticed) at the class's highest Forever rank at
 * or below the character's level that the last trainer visit did not still offer.
 */
export function bookOf({ seen = {}, noticed = '', level, classId, unbought = [], spells }) {
  const book = new Map(Object.entries(seen).map(([name, id]) => [name, Number(id)]));
  const classBit = 2 ** (classId - 1);
  const skip = new Set(unbought.map(Number));
  for (const name of String(noticed).split(',').filter(Boolean)) {
    let best = null;
    for (const [id, s] of spells) {
      if (
        s.name !== name ||
        !((s.classMask ?? 0) & classBit) ||
        s.level > level ||
        s.level <= 0 ||
        skip.has(id)
      )
        continue;
      if (!best || s.level > best.level) best = { id, level: s.level };
    }
    if (best) book.set(name, best.id);
  }
  return [...book].map(([name, id]) => ({ name, id })).sort((a, b) => a.id - b.id);
}

/** The real data of one character: save, journal, macros, spellbook. Throws naming what is missing. */
export async function readCharacter(
  character,
  { config = loadConfig(), foreverDir = join(repoRoot, 'data', 'forever') } = {},
) {
  const file = savePath(join(config.wowRoot, 'WTF'), character);
  if (!file) throw new Error(`no Tauracle save for ${character} under ${config.wowRoot}/WTF`);
  const macrosFile = join(dirname(dirname(file)), 'macros-cache.txt');
  if (!existsSync(macrosFile)) throw new Error(`no macros-cache.txt beside ${file}`);
  const { TauracleCharacter: saved, TauracleJournal: journal } = await readGlobals(
    readFileSync(file, 'utf8'),
    ['TauracleCharacter', 'TauracleJournal'],
  );
  const entries = journal?.entries ?? [];
  const bars = lastOf(entries, 'bars');
  const preview = lastOf(entries, 'bar-layout-preview');
  const trainer = lastOf(entries, 'trainer');
  const branch = lastOf(entries, 'macro-branch');
  const mode = lastOf(entries, 'mode-switch');
  if (!bars || !preview || !branch)
    throw new Error(
      `${character}'s journal lacks a bars, bar-layout-preview or macro-branch entry: log in, open the preview, /reload`,
    );
  const level = Number(
    trainer?.data?.level ?? String(trainer?.subject ?? '').match(/level:(\d+)/)?.[1],
  );
  const spells = readForeverSpells(foreverDir);
  const ids = new Map(
    Object.values(parseSlots(preview.data.slots))
      .filter((a) => a.id)
      .map((a) => [a.name, a.id]),
  );
  const actions = Object.fromEntries(
    Object.entries(parseSlots(bars.data.slots)).map(([slot, a]) => [
      slot,
      { ...a, id: a.id ?? ids.get(a.name) },
    ]),
  );
  const stances = String(branch.data.stances)
    .split(',')
    .map((s) => Number(s.split('=')[0]));
  const spec = String(preview.data.spec).match(/^(?:spec \d+ of \d+, )?(.+) \((\d+) points\)$/);
  const classFile = classOf(Object.values(saved.barLayout?.seen ?? {}), spells);
  const book = bookOf({
    seen: saved.barLayout?.seen,
    noticed: saved.barLayout?.noticed,
    level,
    classId: CLASS_IDS[classFile],
    unbought: String(trainer?.data?.spells ?? '')
      .split(',')
      .filter(Boolean),
    spells,
  });
  return {
    character,
    file,
    macrosFile,
    saved,
    level,
    classFile,
    actions,
    stances,
    book,
    spells,
    talent: spec ? { name: spec[1], points: Number(spec[2]) } : null,
    context: mode?.data?.context,
    macros: parseMacrosCache(readFileSync(macrosFile, 'utf8')),
  };
}

function planLua(repo = repoRoot) {
  const readJson = (p) => JSON.parse(readFileSync(join(repo, p), 'utf8'));
  const shared = readJson('data/research/shared-macros.json');
  const barRoles = readJson('data/research/bar-roles.json');
  const plans = readJson('data/specs.json').specs.map((s) =>
    buildPlan(s, pickResearch(s, { repo }).research, shared, barRoles.items),
  );
  return renderPlanLua(plans, { barRoles });
}

const DRIVER = String.raw`
local ns = __addon_ns
local api = ns.ClientApi
local r = __real
TauracleCharacter = r.saved
TauracleJournal = nil
ns.Journal:Init()
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)

local inBook = {}
for _, s in ipairs(r.book) do inBook[s.id] = s.name end
Enum = { SpellBookSpellBank = { Player = 0 }, SpellBookItemType = { Spell = 1 } }
C_SpellBook = {
  GetNumSpellBookSkillLines = function() return 1 end,
  GetSpellBookSkillLineInfo = function() return { itemIndexOffset = 0, numSpellBookItems = #r.book } end,
  GetSpellBookItemType = function(slot) return 1, r.book[slot].id, r.book[slot].id end,
  GetSpellBookItemName = function(slot) return r.book[slot].name end,
  GetSpellBookItemInfo = function(slot) return { name = r.book[slot].name, spellID = r.book[slot].id } end,
  IsSpellBookItemPassive = function() return false end,
  IsSpellKnown = function(id) return inBook[id] ~= nil end,
  IsSpellInSpellBook = function(id) return inBook[id] ~= nil end,
}
C_Spell = { GetSpellInfo = function(id) local n = r.names[id] or inBook[id] return n and { name = n } end }
GetNumShapeshiftForms = function() return #r.stances end
GetShapeshiftFormInfo = function(i) return "icon", false, true, r.stances[i] end

local macros = {}
for _, m in ipairs(r.macros) do macros[#macros + 1] = { name = m.name, body = m.body } end
api.Now = function() return 1 end
api.After = function(_, fn) fn() end
api.InCombat = function() return false end
api.ModifierHeld = function() return false end
api.PlayerLevel = function() return r.level end
api.PlayerClass = function() return r.class end
api.PlayerClassId = function() return r.classId end
api.PlayerFaction = function() return r.faction end
api.TalentTabs = function() return r.talent and { r.talent } or {} end
api.SpecGroups = function() return 1, 1 end
api.ActionAt = function(slot) return r.actions[slot] end
api.Macros = function() return { list = macros, free = 18 - #macros } end
api.BindingAction = function() return "" end
api.BindingKeys = function() return {} end
api.BagUsables = function() return {} end
api.BagConsumables = function() return {} end
api.KnownMounts = function() return {} end
api.ItemCount = function() return 0 end
api.ItemName = function() return nil end
api.ItemIcon = function() return 134400 end
api.SpellIcon = function() return nil end
api.SpellSubtext = function() return nil end
api.PlayerHealth = function() return 100, 100, false end
api.PlayerMana = function() return 100, 100, false end
api.BuffUnits = function() return { "player" } end
api.UnitHasAura = function() return true end
api.GroupSnapshot = function() return { grouped = false, raid = false, size = 1, instance = "none", members = {} } end
api.Print = function() end
local writes = { bars = 0, macros = 0, other = 0 }
local KIND = { PlaceAction = "bars", PickupAction = "bars", ClearAction = "bars", MoveAction = "bars", PlaceMacro = "bars",
  PlaceSaved = "bars", CreateMacro = "macros", EditMacro = "macros", DeleteMacro = "macros", RenameMacro = "macros" }
for _, name in ipairs({ "PlaceAction", "PickupAction", "ClearAction", "MoveAction", "PlaceMacro", "PlaceSaved", "CreateMacro",
  "EditMacro", "DeleteMacro", "RenameMacro", "SetBinding", "ClearBinding", "SaveBindings", "SetCVar" }) do
  api[name] = function() writes[KIND[name] or "other"] = writes[KIND[name] or "other"] + 1 return true end
end

local Context, CS, Layout = ns.Facade.Context, ns.Facade.CombatSetup, ns.Facade.BarLayout
local roles = ns.GeneratedPlan.barRoles
local read = Context:Read()
ns.Plan:UseAuto(read.eff.by == "auto" and read.resolved or nil)
local out = { mode = Context.Line(read.eff, read.ctx, roles), bodies = {}, dropped = {} }

local setup = CS:Read()
for _, m in ipairs(setup.wanted) do
  out.bodies[m.name] = m.body
  local d = {}
  for id in pairs(m.dropped or {}) do d[#d + 1] = id end
  table.sort(d)
  out.dropped[m.name] = d
end

local offers = {}
Layout.ShowText = function(text) out.previewText = text end
Layout.OfferPreview = function(text) offers[#offers + 1] = text end
local input, label = Layout:Read()
local result = Layout.Propose(input)
out.spec = label
out.proposed = {}
for slot, a in pairs(result.proposed) do out.proposed[tostring(slot)] = { kind = a.kind, name = a.name, id = a.id } end
out.changes = {}
local function named(a) return a and (a.kind .. ":" .. tostring(a.name)) or "empty" end
for _, c in ipairs(result.changes) do out.changes[#out.changes + 1] = c.slot .. "=" .. named(c.from) .. ">" .. named(c.to) end
out.notPlaced = {}
for _, n in ipairs(result.notPlaced) do out.notPlaced[#out.notPlaced + 1] = n.name .. ":" .. n.why end
out.pages = {}
local laid = {}
for _, p in ipairs(result.pages) do laid[p.page] = true end
local lastForm = 0
for _, p in ipairs(roles.classes[r.class].pages) do
  local form
  for _, id in ipairs(p.spells or {}) do form = form or api.FormIndex(id) end
  local stealth = p.spells ~= nil and form == nil
  if laid[p.page] then
    out.pages[#out.pages + 1] = { key = p.key, page = p.page, label = p.label, form = form or (stealth and lastForm) or 0,
      stealth = stealth }
  end
  lastForm = form or lastForm
end

ns.Events:Dispatch("LEARNED_SPELL_IN_SKILL_LINE")
out.offers = offers
out.notices = {}
for _, n in ipairs(ns.Notices:Recent()) do out.notices[#out.notices + 1] = n.text end
out.writes = writes
__replay = out
`;

/** Whether one [..] group of a macro clause holds for a key pressed with no modifier, `state` the form and group. */
function holds(group, state) {
  for (const raw of group.split(',')) {
    const t = raw.trim();
    if (t === '' || t.startsWith('@')) continue;
    const [word, arg] = t.split(':');
    const forms = arg ? arg.split('/').map(Number) : null;
    const ok = {
      mod: false,
      nomod: true,
      form: forms ? forms.includes(state.form) : state.form > 0,
      noform: forms ? !forms.includes(state.form) : state.form === 0,
      stealth: state.stealth,
      nostealth: !state.stealth,
      group: state.grouped,
      nogroup: !state.grouped,
      harm: true,
      help: false,
      nodead: true,
      dead: false,
      exists: true,
      combat: false,
      nocombat: true,
    }[word];
    if (!ok) return false;
  }
  return true;
}

/** What a macro body casts on a key pressed with no modifier: the first /cast or /use clause whose conditions hold. */
export function castOf(body, state) {
  for (const line of String(body ?? '').split('\n')) {
    const m = line.match(/^\/(?:cast|use)\s+(.*)$/);
    if (!m) continue;
    for (const clause of m[1].split(';')) {
      const groups = [...clause.matchAll(/\[([^\]]*)\]/g)].map((g) => g[1]);
      const action = clause.replace(/\[[^\]]*\]/g, '').trim();
      if (groups.length === 0 || groups.some((g) => holds(g, state))) return action || null;
    }
  }
  return null;
}

/** Runs the replay for one character's real data: { mode, spec, pages: [{ key, label, keys: [{ key, slot, action, casts }] }], ... }. */
export async function replayBars(real, { repo = repoRoot } = {}) {
  const lua = await createEngine();
  try {
    const { classFile } = real;
    const names = {};
    for (const [id, s] of real.spells) if (s.name) names[id] = s.name;
    for (const a of Object.values(real.actions))
      if (a.kind === 'spell' && a.id) names[a.id] = a.name;
    await lua.doString('__addon_ns = {}');
    for (const file of FILES) {
      const source =
        file === '@plan'
          ? planLua(repo)
          : readFileSync(join(repo, 'addon', 'Tauracle', file), 'utf8');
      lua.global.set('__src', source);
      await lua.doString(
        `assert(load(__src, ${JSON.stringify(`@${file}`)}))("Tauracle", __addon_ns); __src = nil`,
      );
    }
    await lua.doString(
      `__real = ${toLua({
        saved: real.saved,
        book: real.book,
        stances: real.stances,
        macros: real.macros,
        level: real.level,
        class: classFile,
        classId: CLASS_IDS[classFile],
        faction: 'Horde',
        talent: real.talent,
        actions: Object.fromEntries(Object.entries(real.actions).map(([k, v]) => [Number(k), v])),
      })}`,
    );
    await lua.doString(`__real.names = ${toLua(names)}`);
    await lua.doString(DRIVER);
    const out = await globalAsJson(lua, '__replay');
    const pages = out.pages.map((p) => {
      const keys = [];
      for (let key = 1; key <= 12; key++) {
        const slot = (p.page - 1) * 12 + key;
        const a = out.proposed[slot];
        const state = { form: p.form, stealth: p.stealth, grouped: false };
        const saved =
          a?.kind === 'macro' ? real.macros.find((m) => m.name === a.name)?.body : undefined;
        const casts = !a
          ? null
          : a.kind === 'macro'
            ? castOf(out.bodies[a.name] ?? saved, state)
            : a.name;
        keys.push({
          key,
          slot,
          action: a ? `${a.kind}:${a.name}` : null,
          casts,
          ...(saved !== undefined ? { was: castOf(saved, state) } : {}),
        });
      }
      return { ...p, keys };
    });
    return { ...out, pages };
  } finally {
    lua.global.close();
  }
}

export function formatReplay(character, out) {
  const lines = [
    `${character}: ${out.mode}; spec ${out.spec}; preview changes=${out.changes.length}; writes: bars=${out.writes.bars} macro edits=${out.writes.macros} other=${out.writes.other}`,
  ];
  for (const p of out.pages) {
    lines.push(`${p.label} (page ${p.page}, form ${p.form}${p.stealth ? ', stealthed' : ''}):`);
    for (const k of p.keys) {
      const macro = k.action?.startsWith('macro:')
        ? ` -> ${k.casts ?? 'nothing'}${'was' in k && k.was !== k.casts ? ` (macros-cache.txt now: ${k.was ?? 'nothing'})` : ''}`
        : '';
      lines.push(`  key ${k.key} slot ${k.slot}: ${k.action ?? 'empty'}${macro}`);
    }
  }
  lines.push(`dropped form branches: ${JSON.stringify(out.dropped)}`);
  lines.push(`changes: ${out.changes.join(', ') || 'none'}`);
  lines.push(`not placed: ${out.notPlaced.join(', ') || 'none'}`);
  lines.push(
    `after a spell is learned: offers=${out.offers.length}${out.offers[0] ? ` "${out.offers[0]}"` : ''}; notice: ${out.notices[0] ?? 'none'}`,
  );
  return lines.join('\n');
}

if (import.meta.main) {
  const { values: cli } = parseArgs({
    options: {
      character: { type: 'string', default: 'Turok' },
      forever: { type: 'string' },
      json: { type: 'boolean' },
    },
  });
  const real = await readCharacter(cli.character, cli.forever ? { foreverDir: cli.forever } : {});
  const out = await replayBars(real);
  console.log(cli.json ? JSON.stringify(out, null, 1) : formatReplay(cli.character, out));
}
