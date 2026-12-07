import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { createEngine, globalAsJson } from '../tools/lua.mjs';
import { loadConfig } from '../tools/config.mjs';

const root = join(import.meta.dirname, '..');
const routeFile = join(root, 'addon/Tauracle_RouteHorde/Route.lua');
const questDir = join(root, 'data/quests/Horde');
const dataDir = join(root, 'addon/Tauracle_Data');
const wowRoot = (() => {
  try { return loadConfig().wowRoot; } catch { return null; }
})();
const sizesFile = wowRoot && join(wowRoot, 'Interface/AddOns/RXPGuides/DB/cata/db.lua');
const missing = [routeFile, questDir, join(dataDir, 'Mobs.lua'), sizesFile ?? 'wowRoot'].filter((f) => !existsSync(f));

const STEELSNAP = 1131, NEEDLES = 1441;

const zoneYards = (source) => {
  const out = {};
  for (const m of source.matchAll(/\{\s*([\d.]+), -- \[1\]\s*([\d.]+), -- \[2\][^}]*?\["name"\] = "([^"]+)",\s*\["instance"\] = [01],/g)) {
    out[m[3]] ??= [Number(m[1]), Number(m[2])];
  }
  return out;
};

const toLua = (v) => {
  if (Array.isArray(v)) return `{${v.map(toLua).join(',')}}`;
  if (v && typeof v === 'object') return `{${Object.entries(v).map(([k, x]) => `[${/^\d+$/.test(k) ? k : JSON.stringify(k)}]=${toLua(x)}`).join(',')}}`;
  return v === null || v === undefined ? 'nil' : typeof v === 'string' ? JSON.stringify(v) : String(v);
};

const REPLAY = String.raw`
local ns = __addon_ns
local P, T = ns.RoutePort, ns.Threat
local inLog, complete, need = {}, {}, {}
for _, q in ipairs(__log) do
  inLog[q.id], complete[q.id] = true, q.complete == true
  need[q.id] = {}
  for i, o in ipairs(q.objectives) do need[q.id][i] = o.need end
end
local function objectives(q)
  local out = {}
  for i, o in ipairs((__quests[q] or {}).objectives or {}) do
    if (o.kind == "item" or o.kind == "creature" or o.kind == "killcredit") and o.npcs and #o.npcs > 0 then
      out[#out + 1] = { npcs = o.npcs, need = need[q] and need[q][i], points = o.points, mobs = o.mobs }
    end
  end
  return out
end
local function assess(q, level)
  return T.Quest(objectives(q), { level = level, faction = "Horde", source = ns.Mobs,
    size = function(uiMapId) local s = __sizes[uiMapId] if s then return s[1], s[2] end end,
    spawns = function(_, npcId) return ns.Mobs:Spawns(npcId) end })
end
__out = { levels = {} }
local first = assess(__steelsnap, 28)
__out.at28 = { held = first.held, back = first.back, text = first.text, adds = #first.pull.adds, score = first.score,
  spot = { x = first.spot.x, y = first.spot.y } }
for level = 28, 34 do
  local a = assess(__steelsnap, level)
  __out.levels[#__out.levels + 1] = { level = level, held = a.held, score = a.score, adds = #a.pull.adds }
end
local death = { target = 4548, unique = true, spot = { uiMapId = 1441, x = 0.1504, y = 0.1923 }, width = __sizes[1441][1],
  height = __sizes[1441][2], level = 28, faction = "Horde", source = ns.Mobs }
local deathPull, deathBack = T.Pull(death), T.HoldUntil(death)
__out.death = { back = deathBack, score = T.PullScore(deathPull, 28), text = T.Warning(deathPull, 28, deathBack) }
local released = assess(__steelsnap, first.back)
__out.release = { level = first.back, held = released.held, text = released.text }

local ctx = { class = "DRUID", race = "Tauren", faction = "Horde", level = 28, game = "FOREVER", variant = "standard" }
local steps = P.Chain(__route.guides, ctx)
local mark
for _, s in ipairs(steps) do
  for _, e in ipairs(s.elements) do if e.kind == "turnin" and e.questId == __steelsnap then mark = s.id end end
end
ctx.mark = { id = mark }
__out.mark = mark
local from = P.Find(steps, mark)
local done = {}
for i = 1, from - 1 do
  for _, e in ipairs(steps[i].elements) do if e.questId and not inLog[e.questId] then done[e.questId] = true end end
end
local holds = {}
local st = { Done = function(_, q) return done[q] == true end, InLog = function(_, q) return inLog[q] == true end,
  Complete = function(_, q) return complete[q] == true end, Objective = function() return false end,
  Objectives = function(_, q) return need[q] and #need[q] or nil end, Level = function() return 28 end, Xp = function() return 0, 40000 end,
  QuestLevel = function(_, q) return __quests[q] and __quests[q].level end,
  Held = function(_, q)
    if holds[q] == nil then
      local a = inLog[q] and not complete[q] and assess(q, 28)
      holds[q] = a and a.held and a.back or false
    end
    return holds[q] or nil
  end }
local function describe(list, state)
  local out = {}
  for _, u in ipairs(list) do
    local quests = {}
    for _, e in ipairs(u.step.elements) do
      local status = e.questId and P.Element(e, ctx, state)
      if status == "open" or status == "unfinished" then
        local info = __quests[e.questId] or {}
        local a = e.kind == "complete" and assess(e.questId, 28) or nil
        quests[#quests + 1] = { kind = e.kind, id = e.questId, name = info.name, level = info.level,
          threat = a and string.format("score %.2f, %d-mob pull, %s", a.score, #a.pull.adds + 1, a.held and ("held to " .. tostring(a.back)) or "solo") or (e.kind == "complete" and "no kill objective" or nil) }
      end
    end
    out[#out + 1] = { id = u.step.id, quests = quests }
  end
  return out
end
__out.walk = describe(P.Upcoming(steps, ctx, st, 5), st)
local unheld = {}
for k, v in pairs(st) do unheld[k] = v end
unheld.Held = nil
__out.before = describe(P.Upcoming(steps, ctx, unheld, 1), unheld)
__out.steelsnapSteps = {}
for i, s in ipairs(steps) do
  for _, e in ipairs(s.elements) do
    if e.questId == __steelsnap then __out.steelsnapSteps[#__out.steelsnapSteps + 1] = s.id .. " " .. e.kind .. (i < from and " (before the mark)" or "") end
  end
end
`;

test('threat: Turok (28) is held off Steelsnap and its pull, told why, and released at the level the score allows', { skip: missing.length ? `missing ${missing.join(', ')}` : false }, async (t) => {
  const Q = {};
  for (const f of readdirSync(questDir).filter((x) => x.endsWith('.json'))) {
    for (const q of JSON.parse(readFileSync(join(questDir, f), 'utf8')).quests ?? []) Q[q.id] ??= q;
  }
  const log = JSON.parse(readFileSync(join(root, 'tests/fixtures/route/turok-28-questlog.json'), 'utf8')).quests;
  const byName = zoneYards(readFileSync(sizesFile, 'utf8'));
  const lua = await createEngine();
  let out;
  try {
    for (const f of ['Begin.lua', 'Zones.lua', 'Mobs.lua']) await lua.doString(readFileSync(join(dataDir, f), 'utf8'));
    await lua.doString('__zones = TauracleData.zones');
    const zones = await globalAsJson(lua, '__zones');
    const sizes = {};
    for (const row of Object.values(zones)) if (row[0] && row[4] && byName[row[4]] && !sizes[row[0]]) sizes[row[0]] = byName[row[4]];
    assert.deepEqual(sizes[NEEDLES].map((v) => Math.round(v)), [4400, 2933], 'Thousand Needles is 4400 by 2933 yards');
    await lua.doString('__addon_ns = { ClientApi = { QuestGreenRange = function() return 7 end }, Events = { On = function() end }, Features = { OnChange = function() end } }');
    for (const f of ['Core/Boot.lua', 'Core/ClientApi/Base.lua', 'Core/ClientApi/Frames.lua', 'Sources/TauracleData/Adapter.lua',
      'Features/Survival/Threat.lua', 'Features/Route/Filter.lua', 'Features/Route/Port.lua']) {
      lua.global.set('__src', readFileSync(join(root, 'addon/Tauracle', f), 'utf8'));
      await lua.doString(`assert(load(__src, "@${f}"))("Tauracle", __addon_ns)`);
    }
    lua.global.set('__src', readFileSync(routeFile, 'utf8'));
    await lua.doString('local s = {}; assert(load(__src, "@Route.lua"))("R", s); __route = s.GeneratedRoute; __src = nil');
    const wanted = new Set([STEELSNAP, ...log.map((q) => q.id)]);
    await lua.doString(`__quests = ${toLua(Object.fromEntries(Object.entries(Q).map(([k, q]) => [k, wanted.has(Number(k))
      ? { name: q.name, level: q.level, objectives: q.objectives } : { name: q.name, level: q.level }])))}`);
    await lua.doString(`__sizes = ${toLua(sizes)}`);
    await lua.doString(`__log = ${toLua(log.map((q) => ({ id: q.id, complete: q.complete, objectives: q.objectives.map((o) => ({ need: o.need })) })))}`);
    await lua.doString(`__steelsnap = ${STEELSNAP}`);
    await lua.doString(REPLAY);
    out = await globalAsJson(lua, '__out');
  } finally {
    lua.global.close();
  }
  const show = (s) => `${s.id}: ${s.quests.map((q) => `${q.kind} ${q.id} ${q.name} (L${q.level})${q.threat ? ` [${q.threat}]` : ''}`).join('; ')}`;
  t.diagnostic(`Steelsnap at 28: ${out.at28.text} (score ${out.at28.score.toFixed(2)}, spot ${(out.at28.spot.x * 100).toFixed(1)},${(out.at28.spot.y * 100).toFixed(1)})`);
  for (const l of out.levels) t.diagnostic(`  level ${l.level}: score ${l.score.toFixed(2)}, ${l.adds + 1}-mob pull, ${l.held ? 'held' : 'solo'}`);
  t.diagnostic(`at the death spot 15.04,19.23: ${out.death.text} (score ${out.death.score.toFixed(2)})`);
  t.diagnostic(`released at ${out.release.level}: ${out.release.text ?? 'no warning'}`);
  t.diagnostic(`route steps naming Steelsnap: ${out.steelsnapSteps.join(' | ')}`);
  t.diagnostic(`walk from ${out.mark} without the hold: ${out.before.map(show).join(' | ')}`);
  for (const s of out.walk) t.diagnostic(`walk with the hold: ${show(s)}`);

  assert.equal(out.at28.held, true, 'at 28 the Steelsnap step is held');
  assert.ok(out.at28.adds >= 2, `the pull at Steelsnap's typical spot holds 2+ adds (${out.at28.adds})`);
  assert.match(out.at28.text, /^Steelsnap is level 30 \(\+2\) with .*Pesterhide Snarler \(29\).* close by: likely a \d+-mob pull\. Come back at \d+, pull the .+ first, or bring help\.$/);
  assert.ok(out.at28.text.includes(`Come back at ${out.release.level},`), 'the warning names the release level');
  assert.ok(out.death.back > 28, `the pull where Turok died is held too (until ${out.death.back})`);
  assert.equal(out.release.held, false, `at ${out.release.level} the step is released`);
  const before = out.levels.filter((l) => l.level < out.release.level);
  assert.ok(before.every((l) => l.held), 'every level below the release holds');
  assert.equal(out.before[0].id, out.mark, 'without the hold the walk waits at the Steelsnap turn-in (route-turok-28)');
  assert.notEqual(out.walk[0].id, out.mark, 'with the hold the walk moves on past the Steelsnap turn-in');
  assert.ok(!out.walk.some((s) => s.quests.some((q) => q.id === STEELSNAP)), 'no step of the walk sends Turok at Steelsnap');
});
