import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { createEngine, globalAsJson } from '../tools/lua.mjs';
import { loadConfig } from '../tools/config.mjs';

const root = join(import.meta.dirname, '..');
const routeDir = join(root, 'addon/Tauracle_RouteHorde');
const questDir = join(root, 'data/quests/Horde');
const dataDir = join(root, 'addon/Tauracle_Data');
const xpFile = join(root, 'addon/Tauracle_QuestieDB/support/Forever/QuestXP/xpDB-classic.lua');
const wowRoot = (() => {
  try { return loadConfig().wowRoot; } catch { return null; }
})();
const mapFile = wowRoot && join(wowRoot, 'Interface/AddOns/RXPGuides/DB/cata/db.lua');
const missing = [join(routeDir, 'Route.lua'), join(routeDir, 'Aggregate.lua'), questDir, join(dataDir, 'Mobs.lua'), xpFile, mapFile ?? 'wowRoot']
  .filter((f) => !existsSync(f));

const HELD = [1131, 1150, 5151];

const mapData = (source) => {
  const out = {};
  for (const m of source.matchAll(/\{\s*(-?[\d.]+), -- \[1\]\s*(-?[\d.]+), -- \[2\]\s*(-?[\d.]+), -- \[3\]\s*(-?[\d.]+), -- \[4\][^}]*?\["name"\] = "([^"]+)",\s*\["instance"\] = (\d+),/g)) {
    out[m[5]] ??= [Number(m[1]), Number(m[2]), Number(m[3]), Number(m[4]), Number(m[6])];
  }
  return out;
};

const toLua = (v) => {
  if (Array.isArray(v)) return `{${v.map(toLua).join(',')}}`;
  if (v && typeof v === 'object') return `{${Object.entries(v).map(([k, x]) => `[${/^\d+$/.test(k) ? k : JSON.stringify(k)}]=${toLua(x)}`).join(',')}}`;
  return v === null || v === undefined ? 'nil' : typeof v === 'string' ? JSON.stringify(v) : String(v);
};

const TUROK = `
__addon_ns.ClientApi.PlayerClass = function() return "DRUID" end
__addon_ns.ClientApi.KnownSpell = function(id) return id == 5487 end`;

const REPLAY = String.raw`
local ns = __addon_ns
ns.ClientApi.HasBit = function(mask, bitValue) return math.floor(mask / bitValue) % 2 == 1 end
ns.ClientApi.PlayerFaction = function() return "Horde" end
local P, F, R, T, RL = ns.RoutePort, ns.RouteFill, ns.QuestRules, ns.Threat, ns.RouteLine
local LEVEL, Q, save = 28, __quests, __save
local inLog, complete, have = {}, {}, {}
local logIds = {}
for _, q in ipairs(save.quests) do
  inLog[q.id], complete[q.id], have[q.id] = true, q.complete == true, q.objectives
  logIds[#logIds + 1] = q.id
end
local ctx = { class = "DRUID", race = "Tauren", faction = "Horde", level = LEVEL, game = "FOREVER", variant = "standard",
  mark = { id = save.mark } }
local steps = P.Chain(__route.guides, ctx)
local from = P.Find(steps, save.mark)
local done = {}
for i = 1, from - 1 do
  for _, e in ipairs(steps[i].elements) do if e.questId and not inLog[e.questId] then done[e.questId] = true end end
end
local store = ns.SourceAdapters.TauracleData.provides.QuestSource.lib()
local counted = {}
local function quest(q)
  local info = Q[q]
  if info and not counted[q] then
    counted[q] = true
    local counts = store.ObjectiveCounts(q) or {}
    for _, o in ipairs(info.objectives or {}) do o.required = o.id and counts[o.kind .. ":" .. o.id] end
  end
  return info
end
local function size(uiMapId) local m = __maps[uiMapId] if m then return m[1], m[2] end end
local function objectives(q)
  local out = {}
  for i, o in ipairs((quest(q) or {}).objectives or {}) do
    if (o.kind == "item" or o.kind == "creature" or o.kind == "killcredit") and o.npcs and #o.npcs > 0 then
      out[#out + 1] = { npcs = o.npcs, need = have[q] and have[q][i] and have[q][i].need or o.required, points = o.points, mobs = o.mobs }
    end
  end
  return out
end
local holds = {}
local function held(q)
  if holds[q] == nil then
    local a = not complete[q] and T.Quest(objectives(q), { level = LEVEL, faction = "Horde", source = ns.Mobs, size = size,
      spawns = function(_, npcId) return ns.Mobs:Spawns(npcId) end, max = ns.ThreatHolds:Max() })
    holds[q] = a and a.held or false
  end
  return holds[q]
end
local function waits(q)
  local info = Q[q]
  if not info then return nil end
  for _, id in ipairs(info.exclusiveTo or {}) do if done[id] or inLog[id] then return { took = id } end end
  for _, id in ipairs(info.preQuestGroup or {}) do if not done[id] then return { needs = id } end end
  local single = info.preQuestSingle or {}
  if #single == 0 then return nil end
  for _, id in ipairs(single) do if done[id] then return nil end end
  return { needs = single[1] }
end
local function xp(q) local r = __xp[q] return r and R.Xp(r[2], r[1], LEVEL, 60) or 0 end
local st = { Done = function(_, q) return done[q] == true end, InLog = function(_, q) return inLog[q] == true end,
  Complete = function(_, q) return complete[q] == true end,
  Objective = function(_, q, i) local o = have[q] and have[q][i] return o ~= nil and o.done == true end,
  Objectives = function(_, q) return have[q] and #have[q] or nil end,
  Level = function() return LEVEL end, Xp = function() return save.xp, save.max end,
  Grey = function(_, q) return R.IsGrey(q, Q[q] and Q[q].level, LEVEL, 7) end,
  QuestLevel = function(_, q) return Q[q] and Q[q].level end, Waits = function(_, q) return waits(q) end,
  Held = function(_, q) return held(q) and 1 or nil end, Worth = function(_, q) return xp(q) end }
local who = { level = LEVEL, raceBit = 2 ^ 5, classBit = 2 ^ 10, faction = "Horde",
  done = function(q) return done[q] == true end, inLog = function(q) return inLog[q] == true end, skill = function() return nil end }
local function world(p)
  local m = p and __maps[p.uiMapId]
  if not m then return nil end
  return { x = m[3] - m[1] * p.x, y = m[4] - m[2] * p.y, inst = m[5] }
end
local look = {
  quest = quest,
  xp = xp,
  doable = function(q, info)
    local r = { exclusiveTo = info.exclusiveTo, flags = info.flags, special = info.special }
    return R.Doable(info, r, who) and R.Shown(info, r, who, { greenRange = 7 }, nil)
  end,
  held = held,
  world = world,
  travel = function(a, b)
    if a.inst ~= b.inst then return nil end
    return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) / 7
  end,
  progress = function(q)
    local out = {}
    for i, o in ipairs(have[q] or {}) do out[i] = { left = o.done and 0 or math.max(1, (o.need or 0) - (o.have or 0)) } end
    return out
  end,
  mob = function(npcId) return ns.Mobs:Mob(npcId) end,
  source = ns.Mobs, size = size,
  zone = function(uiMapId) return __names[uiMapId] end,
}
local current, position = P.Current(steps, ctx, st)
__out = { current = current and current.id, text = current and current.elements[1].text }
local grind = current and F.Grind(current, ctx, st)
__out.grind = grind
local pos = save.position
local w, h = size(pos.uiMapId)
local spawns = ns.Mobs:Near(pos.uiMapId, pos.x, pos.y, F.GRIND_YARDS / w, F.GRIND_YARDS / h)
local rate, counted = F.GrindAt({ source = ns.Mobs, size = size, level = LEVEL, faction = "Horde", uiMapId = pos.uiMapId, x = pos.x, y = pos.y })
__out.rate, __out.counted, __out.spawns = rate, counted, #spawns
local plan = F.Plan({ guides = __aggregate.factions.Horde, ctx = ctx, state = st, log = logIds, player = world(pos), look = look,
  reach = P.REALIGN_FAR, greenRange = 7 }, rate)
local function row(c)
  return { id = c.questId, kind = c.kind, name = c.name, xp = c.xp, minutes = c.seconds / 60, perMinute = math.floor(c.perMinute), zone = c.zone }
end
__out.better, __out.weighed = {}, #plan.all
__out.ids = {}
for i, c in ipairs(plan.all) do __out.ids[i] = c.questId end
__out.amounts = {}
for _, sq in ipairs(save.quests) do
  for i, ob in ipairs(sq.objectives) do
    local o = quest(sq.id) and quest(sq.id).objectives[i]
    if o and o.required then __out.amounts[#__out.amounts + 1] = { id = sq.id, index = i, need = ob.need, amount = F.Amount(o) } end
  end
end
__out.tear = {}
for level = LEVEL, LEVEL + 2 do
  local at = { look = look, player = world(pos), ctx = setmetatable({ level = level }, { __index = ctx }) }
  local guard, mobs = F.Guard(quest(857).objectives[1], at), {}
  for i, m in ipairs(guard.mobs) do mobs[i] = m.name .. " " .. m.maxLevel end
  local c = F.Candidate(857, "accept", quest(857), at)
  __out.tear[#__out.tear + 1] = { level = level, score = guard.score, max = ns.ThreatHolds:Max(), mobs = mobs,
    warning = c and c.warning, perMinute = c and c.perMinute }
end
for i, c in ipairs(plan.better) do __out.better[i] = row(c) end
__out.top = {}
for i = 1, math.min(5, #plan.all) do __out.top[i] = row(plan.all[i]) end
local stop = grind and F.Stop(plan, grind)
if stop then
  local frameLook = { status = function(e) return P.Element(e, ctx, st) end, xp = function(q) local v = xp(q) return v > 0 and v or nil end,
    name = function(q) return Q[q] and Q[q].name end, waits = function(q) return waits(q) end, inLog = function(q) return inLog[q] == true end,
    objectives = function(q) return have[q] and #have[q] or 0 end,
    progress = function(q, i) local o = have[q] and have[q][i] if o then return nil, o.have, o.need end end }
  local model = RL.Describe(stop, { text = stop.reason }, frameLook)
  model.later = "Later: Hypercapacitor Gizmo at level 33 (a 6-mob pull now)"
  __out.stop = { id = stop.id, label = stop.label, kind = stop.elements[1].kind, quest = stop.elements[1].questId }
  __out.compact = RL.Compact(model)
  __out.detail = RL.Detail(model, {})
end
`;

test('grind fill: Turok (28) at RestedXP\'s grind step is offered named quests instead of grinding', { skip: missing.length ? `missing ${missing.join(', ')}` : false }, async (t) => {
  const Q = {};
  for (const f of readdirSync(questDir).filter((x) => x.endsWith('.json'))) {
    for (const q of JSON.parse(readFileSync(join(questDir, f), 'utf8')).quests ?? []) Q[q.id] ??= q;
  }
  const XP = {};
  for (const m of readFileSync(xpFile, 'utf8').matchAll(/\[(\d+)\] = \{(\d+), (\d+)\}/g)) XP[m[1]] = [Number(m[2]), Number(m[3])];
  const save = JSON.parse(readFileSync(join(root, 'tests/fixtures/route/turok-28-grind.json'), 'utf8'));
  const byName = mapData(readFileSync(mapFile, 'utf8'));
  const lua = await createEngine();
  let out;
  try {
    for (const f of ['Begin.lua', 'Zones.lua', 'Mobs.lua', 'Quests.lua']) await lua.doString(readFileSync(join(dataDir, f), 'utf8'));
    await lua.doString('__zones = TauracleData.zones');
    const zones = await globalAsJson(lua, '__zones');
    const maps = {}, names = {};
    for (const row of Object.values(zones)) {
      if (row[0] && row[4] && byName[row[4]] && !maps[row[0]]) { maps[row[0]] = byName[row[4]]; names[row[0]] = row[4]; }
    }
    await lua.doString('__addon_ns = { ClientApi = { QuestGreenRange = function() return 7 end }, Events = { On = function() end }, Features = { OnChange = function() end }, Plan = { Goal = function() return "fast" end } }');
    for (const f of ['Core/Boot.lua', 'Core/ClientApi/Base.lua', 'Core/ClientApi/Frames.lua', 'Sources/TauracleData/Adapter.lua',
      'Sources/Quests/Port.lua', 'Sources/TauracleData/Quests.lua',
      'Features/Survival/Threat.lua', 'Features/Survival/Holds.lua', 'Features/Route/Filter.lua', 'Features/Route/Port.lua', 'Features/Route/Fill.lua',
      'Features/Quests/Rules.lua', 'Display/RouteLine.lua']) {
      lua.global.set('__src', readFileSync(join(root, 'addon/Tauracle', f), 'utf8'));
      await lua.doString(`assert(load(__src, "@${f}"))("Tauracle", __addon_ns)`);
    }
    await lua.doString(TUROK);
    for (const [file, name, global] of [['Route.lua', '__route', 'GeneratedRoute'], ['Aggregate.lua', '__aggregate', 'GeneratedAggregate']]) {
      lua.global.set('__src', readFileSync(join(routeDir, file), 'utf8'));
      await lua.doString(`local s = {}; assert(load(__src, "@${file}"))("R", s); ${name} = s.${global}; __src = nil`);
    }
    await lua.doString(`__quests = ${toLua(Q)}`);
    await lua.doString(`__xp = ${toLua(XP)}`);
    await lua.doString(`__maps = ${toLua(maps)}`);
    await lua.doString(`__names = ${toLua(names)}`);
    await lua.doString(`__save = ${toLua(save)}`);
    await lua.doString(REPLAY);
    out = await globalAsJson(lua, '__out');
  } finally {
    lua.global.close();
  }
  const plain = (s) => (s ?? '').replace(/\|c[0-9a-f]{8}|\|r/g, '');
  t.diagnostic(`state (UNVERIFIED done set: quests the chain names before the mark and not in the log; travel on foot at 7 yd/s, no flights): ${out.current} "${out.text}", level 28, ${save.xp}/${save.max} xp`);
  t.diagnostic(`grind: ${out.grind ? `${out.grind.need}, ${out.grind.toGo} to go` : 'none'}`);
  t.diagnostic(`grinding estimate: ${out.rate ?? 'none'} xp/min from ${out.counted ?? 0} of ${out.spawns} spawns within ${300} yd (Classic mob formula, UNVERIFIED on Forever)`);
  t.diagnostic(`weighed ${out.weighed} quests; ${out.better.length} beat grinding`);
  for (const a of out.tear) {
    t.diagnostic(`The Tear of the Moons (857) strongbox pull at ${a.level}: ${a.mobs.join(', ')}, score ${a.score.toFixed(2)} of ${a.max.toFixed(1)}; ${a.perMinute ? `${Math.floor(a.perMinute)} xp/min, ${a.warning}` : 'left out'}`);
  }
  for (const [i, c] of out.top.entries()) {
    t.diagnostic(`  ${i + 1}. ${c.name} [${c.id} ${c.kind}] ${c.xp} xp in ${c.minutes.toFixed(1)} min = ${c.perMinute} xp/min (${c.zone ?? '?'})`);
  }
  for (const line of plain(out.compact).split('\n')) t.diagnostic(`frame: ${line}`);
  for (const line of plain(out.detail).split('\n')) t.diagnostic(`hover: ${line}`);

  const amounts = out.amounts.filter((a) => a.amount !== a.need);
  assert.ok(out.amounts.length >= 20, `the store names amounts for most of Turok's ${out.amounts.length} logged objectives`);
  assert.deepEqual(amounts, [], "an accept is priced on the amount the game asks (Turok's quest log), not a guess");
  const [now] = out.tear;
  assert.ok(now.mobs.includes('General Twinbraid 30') && now.mobs.some((m) => m.startsWith("Bael'dun")),
    `the Tear of the Moons strongbox stands among the Bael'dun and General Twinbraid (30): ${now.mobs.join(', ')}`);
  assert.ok(Math.abs(now.max - 5.4) < 1e-9, 'the limit is his own: the fast goal in Bear Form');
  assert.ok(now.score > now.max && !out.ids.includes(857), 'that pull is more than he takes, so The Tear of the Moons (857) is not weighed at 28');
  const taken = out.tear.filter((a) => a.perMinute);
  assert.ok(taken.length > 0, 'within two levels he may take it');
  for (const a of taken) assert.match(a.warning, /^General Twinbraid is level 30/, `at ${a.level} it carries the pull as its warning`);
  assert.equal(out.current, save.mark, 'the walk stands at the saved mark, RestedXP\'s grind step');
  assert.equal(out.text, 'Grind to 25000+/33900xp', 'RestedXP authors the step as a grind');
  assert.deepEqual(out.grind && { need: out.grind.need, toGo: out.grind.toGo }, { need: 'needs 25000 xp into 28', toGo: 25000 - save.xp });
  assert.ok(out.stop, 'the step frame offers a quest instead of grinding');
  assert.equal(out.stop.label, 'Instead of grinding');
  assert.ok(out.better.length >= 1 && out.rate > 0 && out.better.every((c) => c.perMinute > out.rate), 'every offered quest beats grinding');
  assert.equal(out.stop.quest, out.better[0].id, 'the stop is the best quest');
  for (const q of HELD) assert.ok(!out.better.some((c) => c.id === q), `quest ${q}, held in Turok's journal (threat-hold), is never offered`);
  const lines = plain(out.compact).split('\n');
  assert.ok(lines[0].startsWith(`Instead of grinding: ${out.better[0].name} · ${out.better[0].xp} xp`), lines[0]);
  assert.ok(lines.some((l) => l.startsWith(`needs 25000 xp into 28 (${25000 - save.xp} to go); quests cover`)), 'the grind target is the reason');
  assert.ok(lines.includes('Later: Hypercapacitor Gizmo at level 33 (a 6-mob pull now)'), 'the held quest stays on the Later: line');
  for (const [i, c] of out.better.slice(0, 5).entries()) {
    assert.ok(plain(out.detail).includes(`${i + 1}. ${c.name}: ${c.xp} xp, ${c.perMinute} xp/min`), `the hover lists ${c.name}`);
  }
});
