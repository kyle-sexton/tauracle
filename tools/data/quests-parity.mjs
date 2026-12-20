/**
 * The QuestSource of Tauracle_Data (Sources/TauracleData/Quests.lua) against the QuestieDB one it replaces, on the
 * installed QuestieDB loaded headlessly as one faction. The quests domain is compiled from that same load with no store
 * and no placement or naming rule (compileQuests `places`, `cleanNames`), the flight masters QuestieDB leaves unflagged set aside
 * (so the answers can only differ by how the data is shipped), then both ports answer every method for a sample.
 * Usage: node tools/data/quests-parity.mjs [--faction Horde|Alliance] [--every <n>] [--addons <AddOns>] [--quests <Quests.lua>]
 */
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { isDeepStrictEqual, parseArgs } from 'node:util';
import { addonRoot, loadConfig } from '../config.mjs';
import { globalAsJson } from '../lua.mjs';
import { compileQuests, FLIGHT_MASTER_TITLE, renderQuestsLua } from './quests.mjs';

const DRIVER = String.raw`
local ns = __tauracle
local a = ns.SourceAdapters.QuestieDB.provides.QuestSource
local b = ns.SourceAdapters.TauracleData.provides.QuestSource
local function both(method, ...) return { a = a[method](a, ...), b = b[method](b, ...) } end
__out = { quests = {}, npcs = {}, items = {}, drops = {}, maps = {} }
local npcIds, itemIds = {}, {}
for i, id in ipairs(TauracleQuestieDB.Quest.GetAllIds()) do
  if i % __every == 0 then
    local r = {}
    for _, m in ipairs({ "Quest", "Rules", "Prerequisites", "Followers", "Xp", "QuestItems", "QuestName" }) do r[m] = both(m, id) end
    __out.quests[tostring(id)] = r
    local startedBy = TauracleQuestieDB.Quest.Get(id, "startedBy") or {}
    for _, n in ipairs(startedBy[1] or {}) do npcIds[n] = true end
    for _, it in ipairs(startedBy[3] or {}) do itemIds[it] = true end
    for _, o in ipairs((TauracleQuestieDB.Quest.Get(id, "objectives") or {})[3] or {}) do
      itemIds[o[1]] = true
      for _, n in ipairs(TauracleQuestieDB.Item.Get(o[1], "npcDrops") or {}) do
        npcIds[n] = true
      end
    end
  end
end
for i, id in ipairs(TauracleQuestieDB.Npc.GetAllIds()) do if i % (__every * 5) == 0 then npcIds[id] = true end end
for id in pairs(npcIds) do __out.npcs[tostring(id)] = { Npc = both("Npc", id), NpcQuests = both("NpcQuests", id) } end
for id in pairs(itemIds) do __out.items[tostring(id)] = { ItemVendors = both("ItemVendors", id), ItemStartsQuest = both("ItemStartsQuest", id) } end
local flags = a:NpcFlags()
__out.flags = { NpcFlags = both("NpcFlags"), NpcsWithFlags = both("NpcsWithFlags", { TRAINER = flags.TRAINER, FLIGHT_MASTER = flags.FLIGHT_MASTER }),
  ObjectsNamed = both("ObjectsNamed", { Mailbox = true }) }
for _, uiMapId in ipairs({ 1411, 1412, 1426, 1429, 1438, 1440 }) do
  local qa, qb = a:QuestsOn(uiMapId) or {}, b:QuestsOn(uiMapId) or {}
  __out.maps[tostring(uiMapId)] = { a = #qa, b = #qb }
end
`;

const snap = (v) => Math.round(v * 1000 + 1e-6) / 1000;
const isPoint = (v) =>
  v &&
  typeof v === 'object' &&
  !Array.isArray(v) &&
  typeof v.uiMapId === 'number' &&
  typeof v.x === 'number';
const isPath = (v) => v && typeof v === 'object' && !Array.isArray(v) && Array.isArray(v.points);
const sorted = (list) => [...list].sort((p, q) => (JSON.stringify(p) < JSON.stringify(q) ? -1 : 1));

/**
 * An answer as the parity compares it: map coordinates (a point's x and y, a path's [x, y]) snapped to the tenth of a
 * percent the packing keeps, rounding halves up as the compiler does; point and path lists in sorted order, as the
 * ports build them by walking spawn tables in hash order.
 */
export function canonical(v, inPoints = false) {
  if (typeof v === 'number') return inPoints ? snap(v) : v;
  if (Array.isArray(v)) {
    if (v.length && v.every(isPoint))
      return sorted(v.map((p) => ({ ...p, x: snap(p.x), y: snap(p.y) })));
    if (v.length && v.every(isPath)) return sorted(v.map((p) => canonical(p)));
    return v.map((x) => canonical(x, inPoints));
  }
  if (v && typeof v === 'object')
    return Object.fromEntries(
      Object.entries(v).map(([k, x]) => [k, canonical(x, inPoints || k === 'points')]),
    );
  return v;
}

/** null when `a` and `b` answer alike once canonical, else the first path that differs. */
export function firstDifference(a, b, path = '') {
  if (path === '') [a, b] = [canonical(a), canonical(b)];
  if (isDeepStrictEqual(a, b)) return null;
  if ((a === undefined || a === null) && (b === undefined || b === null)) return null;
  if (a && b && typeof a === 'object' && typeof b === 'object') {
    for (const k of new Set([...Object.keys(a), ...Object.keys(b)])) {
      const d = firstDifference(a[k], b[k], `${path}.${k}`);
      if (d) return d;
    }
    return null;
  }
  return path || '(value)';
}

/**
 * Runs both ports for `faction` over every `every`-th QuestieDB quest (and the NPCs and items those name):
 * { compared, differences: [{ kind, id, method, path }], maps }. `zones` is a compiled Zones.lua; `quests` a compiled
 * Quests.lua to answer from instead of one compiled from this load without the store.
 */
export async function questParity({
  addonsDir,
  faction = 'Horde',
  every = 10,
  zones = join(addonRoot, 'Tauracle_Data', 'Zones.lua'),
  quests = null,
}) {
  const { loadQuestieDB, loadAdapter, run } = await import('../questie.mjs');
  const { gatherQuestie } = await import('./quests.mjs');
  const zoneRows = [];
  for (const m of readFileSync(zones, 'utf8').matchAll(/^\[(\d+)\]=\{(\d+),/gm))
    zoneRows.push([Number(m[1]), Number(m[2])]);
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-parity-'));
  const { lua } = await loadQuestieDB(addonsDir, { faction });
  try {
    const compiled = quests
      ? null
      : compileQuests({
          factions: { [faction]: await gatherQuestie(lua) },
          areaToMap: new Map(zoneRows.filter((r) => r[1])),
          places: false,
          cleanNames: false,
        });
    writeFileSync(join(dir, 'Begin.lua'), 'TauracleData = {}\n');
    writeFileSync(join(dir, 'Zones.lua'), readFileSync(zones, 'utf8'));
    writeFileSync(join(dir, 'End.lua'), '\n');
    writeFileSync(
      join(dir, 'Quests.lua'),
      quests ? readFileSync(quests, 'utf8') : renderQuestsLua(compiled.rows, compiled),
    );
    await loadAdapter(lua, { dataAddon: dir });
    await run(lua, join(dir, 'Quests.lua'), 'Tauracle_Data/Quests.lua', '"Tauracle_Data"', '{}');
    await run(
      lua,
      join(addonRoot, 'Tauracle', 'Sources', 'TauracleData', 'Quests.lua'),
      'Tauracle/Sources/TauracleData/Quests.lua',
      '"Tauracle"',
      '__tauracle',
    );
    lua.global.set('__every', every);
    await lua.doString(DRIVER);
    const out = await globalAsJson(lua, '__out');
    const { a: theirs, b: ours } = out.flags.NpcsWithFlags;
    const flagged = new Set(theirs.FLIGHT_MASTER.map((n) => n.id));
    ours.FLIGHT_MASTER = ours.FLIGHT_MASTER.filter(
      (n) => flagged.has(n.id) || !FLIGHT_MASTER_TITLE.test(n.subName ?? ''),
    );
    const differences = [];
    let compared = 0;
    for (const kind of ['quests', 'npcs', 'items', 'drops', 'flags']) {
      const rows = kind === 'drops' || kind === 'flags' ? { '': out[kind] } : out[kind];
      for (const [id, methods] of Object.entries(rows ?? {})) {
        for (const [method, { a, b }] of Object.entries(methods ?? {})) {
          compared += 1;
          const path = firstDifference(a, b);
          if (path) differences.push({ kind, id: id || method, method, path });
        }
      }
    }
    return { compared, differences, maps: out.maps };
  } finally {
    lua.global.close();
    rmSync(dir, { recursive: true, force: true });
  }
}

if (import.meta.main) {
  const { values } = parseArgs({
    options: {
      faction: { type: 'string' },
      every: { type: 'string' },
      addons: { type: 'string' },
      quests: { type: 'string' },
    },
  });
  const addonsDir = values.addons ?? join(loadConfig().wowRoot, 'Interface', 'AddOns');
  if (!existsSync(join(addonsDir, 'QuestieDB'))) throw new Error(`no QuestieDB in ${addonsDir}`);
  const r = await questParity({
    addonsDir,
    faction: values.faction ?? 'Horde',
    every: Number(values.every ?? 10),
    quests: values.quests ?? null,
  });
  console.log(
    `compared=${r.compared} differences=${r.differences.length} maps=${JSON.stringify(r.maps)}`,
  );
  const byPath = new Map();
  for (const d of r.differences) {
    const key = `${d.method} ${d.path.replace(/\.\d+/g, '.n')}`;
    byPath.set(key, [...(byPath.get(key) ?? []), d.id]);
  }
  for (const [key, ids] of [...byPath].sort((x, y) => y[1].length - x[1].length))
    console.log(`${ids.length} ${key} e.g. ${ids.slice(0, 5).join(',')}`);
}
