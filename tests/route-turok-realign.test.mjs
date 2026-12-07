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
const missing = [join(routeDir, 'Route.lua'), questDir, join(dataDir, 'Mobs.lua'), xpFile, mapFile ?? 'wowRoot'].filter((f) => !existsSync(f));

const G = '26-30 Ashenvale / Thousand Needles';
const STEELSNAP = 1131, TEST_OF_ENDURANCE = 1150, HYPERCAPACITOR_GIZMO = 5151;
const HELD_BY_THREAT_IN_JOURNAL = [STEELSNAP, TEST_OF_ENDURANCE, HYPERCAPACITOR_GIZMO];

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

const REPLAY = String.raw`
local ns = __addon_ns
ns.ClientApi.HasBit = function(mask, bitValue) return math.floor(mask / bitValue) % 2 == 1 end
local P, F, R = ns.RoutePort, ns.RouteFill, ns.QuestRules
local LEVEL, GREEN, Q = 28, 7, __quests
local WALK = 7
local function size(uiMapId) local m = __maps[uiMapId] if m then return m[1], m[2] end end
local function world(p)
  local m = p and __maps[p.uiMapId]
  if not m then return nil end
  return { x = m[3] - m[1] * p.x, y = m[4] - m[2] * p.y, inst = m[5] }
end
local function walk(a, b)
  if not (a and b) or a.inst ~= b.inst then return nil end
  return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) / WALK
end
local function xp(q) local r = __xp[q] return r and R.Xp(r[2], r[1], LEVEL, 60) or 0 end
local base = { class = "DRUID", race = "Tauren", faction = "Horde", level = LEVEL, game = "FOREVER", variant = "standard" }
local steps = P.Chain(__route.guides, base)

-- A state from a saved log and mark: quests the chain names before the mark and not in the log count as done.
local function situation(log, mark, gone, skippedGuide)
  local inLog, complete, have = {}, {}, {}
  for _, q in ipairs(log) do
    if not (gone and gone[q.id]) then inLog[q.id], complete[q.id], have[q.id] = true, q.complete == true, q.objectives end
  end
  local ctx = {}
  for k, v in pairs(base) do ctx[k] = v end
  ctx.mark = { id = mark }
  local from = P.Find(steps, mark)
  local done = {}
  for i = 1, from - 1 do
    if steps[i].guide ~= skippedGuide then
      for _, e in ipairs(steps[i].elements) do if e.questId and not inLog[e.questId] then done[e.questId] = true end end
    end
  end
  for q in pairs(gone or {}) do done[q] = true end
  local st = { Done = function(_, q) return done[q] == true end, InLog = function(_, q) return inLog[q] == true end,
    Complete = function(_, q) return complete[q] == true end,
    Objective = function(_, q, i) local o = have[q] and have[q][i] return o ~= nil and o.done == true end,
    Objectives = function(_, q) return have[q] and #have[q] or nil end,
    Level = function() return LEVEL end, Xp = function() return __into, __max end,
    Grey = function(_, q) return R.IsGrey(q, Q[q] and Q[q].level, LEVEL, GREEN) end,
    QuestLevel = function(_, q) return Q[q] and Q[q].level end, Worth = function(_, q) return xp(q) end,
    Held = function(_, q) return __held[q] and 1 or nil end }
  return ctx, st, from, have
end

local function look(from, player)
  local l = { greenRange = GREEN, level = function(q) return Q[q] and Q[q].level end, from = from, xp = xp }
  l.least = R.LOW_SHARE * __max
  l.seconds = function(s) return walk(player, world(s.point and { uiMapId = s.point.uiMapId, x = s.point.zx or s.point.x, y = s.point.zy or s.point.y })) end
  return l
end

-- Port.Realign as it was before this fix: a "log" step before the mark landed on when worth at least look.least.
local function oldRealign(ctx, st, l)
  local level = LEVEL
  local grey, red = level - GREEN, level + P.REALIGN_RED
  local best = {}
  for i, step in ipairs(steps) do
    local serves, fit, tooHigh, worth, counted = false, false, false, 0, {}
    local open = false
    for _, e in ipairs(step.elements) do
      local id = e.questId
      if id and P.Element(e, ctx, st) == "open" then
        open = true
        local q = l.level(id)
        local pays = false
        if st:InLog(id) then
          if e.kind ~= "accept" and q ~= nil and q >= level - P.REALIGN_FULL then serves, pays = true, true end
        else
          if q ~= nil and q >= grey then fit, pays = true, true end
          if q ~= nil and q > red then tooHigh = true end
        end
        if pays and not counted[id] then counted[id] = true worth = worth + xp(id) end
      end
    end
    local early = i < l.from and worth < l.least
    if open and (serves or fit) and not tooHigh and not early and not step.optional and not step.completewith
      and P.Applies(step, ctx, st) and not P.Skipped(step, ctx) then
      local why = serves and "log" or "new"
      local score = worth / ((l.seconds(step) or P.REALIGN_FAR) + P.REALIGN_WORK)
      if not best[why] or score > best[why].score then best[why] = { i = i, score = score } end
    end
  end
  local pick = best.log or best.new
  return pick and pick.i, best.new and best.new.i
end

local function ids(list, n)
  local out = {}
  for i, item in ipairs(list) do if i <= n then out[#out + 1] = item.step.id end end
  return out
end

local function fillLook(have)
  return { quest = function(q) return Q[q] end, xp = xp, world = world, travel = walk, zone = function(m) return __names[m] end,
    held = function() return false end, mob = function(npcId) return ns.Mobs:Mob(npcId) end,
    progress = function(q)
      local out = {}
      for i, o in ipairs(have[q] or {}) do out[i] = { left = o.done and 0 or math.max(1, (o.need or 0) - (o.have or 0)) } end
      return out
    end }
end

local function grindAt(pos)
  local w, h = size(pos.uiMapId)
  local spawns = ns.Mobs:Near(pos.uiMapId, pos.x, pos.y, F.GRIND_YARDS / w, F.GRIND_YARDS / h)
  return F.GrindRate(spawns, { level = LEVEL, faction = "Horde", mob = function(npcId) return ns.Mobs:Mob(npcId) end })
end

__out = { presses = {} }
local presses = {
  { line = 131, mark = __save.mark, pos = { uiMapId = 1441, x = 0.164, y = 0.227 }, gone = {} },
  { line = 141, mark = "${G}#181", pos = { uiMapId = 1441, x = 0.462, y = 0.507 }, gone = { [5064] = true, [4767] = true, [4904] = true } },
  -- After the Ashenvale turn-ins Turok abandoned the three greys the old triage offered (Unending Torment, Serena
  -- Bloodfeather, WANTED: Bruuz); the frame then showed 22-25 Hillsbrad / South Barrens #17 (owner screenshot).
  { line = "after abandoning", log = __ashenvale.quests, mark = "${G}#45", pos = __ashenvale.position,
    gone = { [97291] = true, [876] = true, [92706] = true }, skipped = "22-25 Hillsbrad / South Barrens" },
}
for _, press in ipairs(presses) do
  local ctx, st, from = situation(press.log or __save.quests, press.mark, press.gone, press.skipped)
  local player = world(press.pos)
  local old, oldNew = oldRealign(ctx, st, look(from, player))
  local l = look(from, player)
  local at, landed, why, aside = P.Realign(steps, ctx, st, l)
  local bar = 0
  local grind = grindAt(press.pos)
  local side = {}
  for _, a in ipairs(aside or {}) do
    for _, q in ipairs(a.quests) do side[#side + 1] = { quest = q, name = Q[q] and Q[q].name, step = a.step.id, xpPerMinute = math.floor(a.score * 60) } end
  end
  local after = {}
  local ctx2 = {}
  for k, v in pairs(ctx) do ctx2[k] = v end
  ctx2.mark = { id = steps[at or from].id }
  for _, u in ipairs(P.Upcoming(steps, ctx2, st, 6)) do after[#after + 1] = u.step.id end
  __out.presses[#__out.presses + 1] = { line = press.line, from = from, fromId = steps[from].id, old = old, oldId = old and steps[old].id, oldNewId = oldNew and steps[oldNew].id,
    new = at, newId = landed and landed.id, why = why, aside = side, grind = grind, walk = after }
end

-- Ruul Snowhoof absent at #45 (journal lines 147-150): the journal's meanwhile stop (#62) and the new rule over it and
-- over the walk rebuilt from Turok's later log (which differs from the game's then: it starts at #50).
do
  -- His log just after (the Ashenvale fixture: 216 and 6462 finished, 6482 not yet taken).
  local ctx, st = situation(__ashenvale.quests, "${G}#45", {})
  local giver = steps[P.Find(steps, "${G}#45")]
  local here = world({ uiMapId = giver.point.uiMapId, x = giver.point.zx or giver.point.x, y = giver.point.zy or giver.point.y })
  local up = P.Upcoming(steps, ctx, st, 6)
  table.remove(up, 1)
  local function pointOf(s) return s.point and { uiMapId = s.point.uiMapId, x = s.point.zx or s.point.x, y = s.point.zy or s.point.y } end
  local mlook = { here = giver.point.uiMapId, zone = function(s) return s.point and s.point.uiMapId end,
    seconds = function(s) return walk(here, world(pointOf(s))) end }
  local pick = P.MeanwhileStep(up, mlook)
  local s62 = steps[P.Find(steps, "${G}#62")]
  local journal = P.MeanwhileStep({ { step = s62 } }, mlook)
  local yards = {}
  for i, u in ipairs(up) do
    local s = walk(here, world(pointOf(u.step)))
    yards[i] = u.step.id .. "=" .. (s and math.floor(s * WALK) or "?") .. "yd"
  end
  __out.meanwhile = { walk = up[1] and up[1].step.id, new = pick and pick.step.id, yards = yards,
    newSeconds = pick and mlook.seconds(pick.step), journalYards = math.floor(mlook.seconds(s62) * WALK), journalNew = journal and journal.step.id }
end

-- After the Ashenvale turn-ins at Zoram'gar: one worth-it rule for side stops and the Quests triage.
do
  local log = __ashenvale.quests
  local inLog, complete, have = {}, {}, {}
  for _, q in ipairs(log) do inLog[q.id], complete[q.id], have[q.id] = true, q.complete == true, q.objectives end
  local player = world(__ashenvale.position)
  local bar = grindAt(__ashenvale.position) or 0
  local fl = fillLook(have)
  local ctx = {}
  for k, v in pairs(base) do ctx[k] = v end
  __out.ashenvale = { bar = bar, quests = {} }
  local who = { level = LEVEL, greenRange = GREEN, needed = __max }
  for _, q in ipairs(log) do
    local info = Q[q.id]
    local c = info and F.Candidate(q.id, complete[q.id] and "turnin" or "complete", info, { look = fl, player = player, ctx = ctx })
    local grey = info and info.level and info.level < LEVEL - GREEN or false
    local item = { grey = grey, perMinute = c and c.perMinute or 0 }
    local worth = P.Worth(item, bar)
    local bucket, reason = R.Triage({ id = q.id, name = info and info.name or ("quest " .. q.id), level = info and info.level, xp = xp(q.id),
      complete = complete[q.id], onRoute = false, followers = {}, reward = { value = 0 }, near = true, worth = worth }, who)
    __out.ashenvale.quests[#__out.ashenvale.quests + 1] = { id = q.id, name = info and info.name, level = info and info.level, grey = grey,
      perMinute = math.floor(item.perMinute), worth = worth, bucket = bucket, reason = reason, zone = c and c.zone }
  end
end
`;

test('route: Turok (28) replay of 2026-12-06 — Realign never moves the mark back, side stops only when worth it', { skip: missing.length ? `missing ${missing.join(', ')}` : false }, async (t) => {
  const Q = {};
  for (const f of readdirSync(questDir).filter((x) => x.endsWith('.json'))) {
    for (const q of JSON.parse(readFileSync(join(questDir, f), 'utf8')).quests ?? []) Q[q.id] ??= q;
  }
  const XP = {};
  for (const m of readFileSync(xpFile, 'utf8').matchAll(/\[(\d+)\] = \{(\d+), (\d+)\}/g)) XP[m[1]] = [Number(m[2]), Number(m[3])];
  const save = JSON.parse(readFileSync(join(root, 'tests/fixtures/route/turok-28-grind.json'), 'utf8'));
  const ashenvale = JSON.parse(readFileSync(join(root, 'tests/fixtures/route/turok-28-ashenvale.json'), 'utf8'));
  const byName = mapData(readFileSync(mapFile, 'utf8'));
  const lua = await createEngine();
  let out;
  try {
    for (const f of ['Begin.lua', 'Zones.lua', 'Mobs.lua']) await lua.doString(readFileSync(join(dataDir, f), 'utf8'));
    await lua.doString('__zones = TauracleData.zones');
    const zones = await globalAsJson(lua, '__zones');
    const maps = {}, names = {};
    for (const row of Object.values(zones)) {
      if (row[0] && row[4] && byName[row[4]] && !maps[row[0]]) { maps[row[0]] = byName[row[4]]; names[row[0]] = row[4]; }
    }
    await lua.doString('__addon_ns = { ClientApi = { QuestGreenRange = function() return 7 end }, Events = { On = function() end }, Features = { OnChange = function() end } }');
    for (const f of ['Core/Boot.lua', 'Core/ClientApi/Base.lua', 'Core/ClientApi/Frames.lua', 'Sources/TauracleData/Adapter.lua',
      'Features/Survival/Threat.lua', 'Features/Route/Filter.lua', 'Features/Route/Port.lua', 'Features/Route/Guide.lua', 'Features/Route/Fill.lua',
      'Features/Quests/Rules.lua']) {
      lua.global.set('__src', readFileSync(join(root, 'addon/Tauracle', f), 'utf8'));
      await lua.doString(`assert(load(__src, "@${f}"))("Tauracle", __addon_ns)`);
    }
    lua.global.set('__src', readFileSync(join(routeDir, 'Route.lua'), 'utf8'));
    await lua.doString('local s = {}; assert(load(__src, "@Route.lua"))("R", s); __route = s.GeneratedRoute; __src = nil');
    await lua.doString(`__quests = ${toLua(Q)}`);
    await lua.doString(`__xp = ${toLua(XP)}`);
    await lua.doString(`__maps = ${toLua(maps)}`);
    await lua.doString(`__names = ${toLua(names)}`);
    await lua.doString(`__save = ${toLua(save)}`);
    await lua.doString(`__ashenvale = ${toLua(ashenvale)}`);
    await lua.doString(`__held = ${toLua(Object.fromEntries(HELD_BY_THREAT_IN_JOURNAL.map((q) => [q, true])))}`);
    await lua.doString(`__into, __max = ${save.xp}, ${save.max}`);
    await lua.doString(REPLAY.replaceAll('${G}', G));
    out = await globalAsJson(lua, '__out');
  } finally {
    lua.global.close();
  }

  t.diagnostic('before (journal): #134 -realign-> #179, turn-ins 5064 4767, #179 Thalia absent -> meanwhile #181, #179 -> #181 passed,'
    + ' #181 -realign-> #44 (Ashenvale), work:216, #44 -> #45, Ruul absent -> meanwhile #62 Mastok Wrilehiss (2096 yd)');
  for (const p of out.presses) {
    t.diagnostic(`journal line ${p.line}: mark ${p.fromId}; old Realign -> ${p.oldId ?? 'none'}; new -> ${p.newId ?? `stays at ${p.fromId}`} (${p.why ?? '-'}); old rule's best new accept: ${p.oldNewId ?? 'none'}`);
    for (const s of p.aside ?? []) t.diagnostic(`  side stop: ${s.name} [${s.quest}] from ${s.step}, ${s.xpPerMinute} xp/min`);
    t.diagnostic(`  then: ${(p.walk ?? []).join(' | ')}`);
  }
  t.diagnostic(`Ruul Snowhoof absent at #45: journal meanwhile #62 at ${out.meanwhile.journalYards} yd (new rule: ${out.meanwhile.journalNew ?? 'not shown'}); rebuilt walk's next ${out.meanwhile.walk}; new ${out.meanwhile.new ?? 'none (the giver step stays)'}; from the giver: ${out.meanwhile.yards.join(', ')}`);
  t.diagnostic(`Zoram'gar: grinding about ${out.ashenvale.bar} xp/min (Classic mob formula, UNVERIFIED on Forever)`);
  for (const q of out.ashenvale.quests) {
    t.diagnostic(`  [${q.level}] ${q.name} (${q.id})${q.grey ? ' grey' : ''}: ${q.perMinute} xp/min${q.zone ? ` (${q.zone})` : ''} -> ${q.worth ? 'worth it' : 'not worth it'}; triage ${q.bucket}: ${q.reason}`);
  }

  const [first, second] = out.presses;
  assert.equal(first.oldId, `${G}#179`, 'the old rule reproduces the first press (journal line 131)');
  assert.equal(second.oldId, `${G}#44`, 'the old rule reproduces the jump back to #44 (journal line 141)');
  for (const p of out.presses) {
    assert.ok(p.new == null || p.new >= p.from, `line ${p.line}: Realign lands at or after the mark, not ${p.newId}`);
  }
  assert.notEqual(second.newId, `${G}#44`, 'the #181 -> #44 jump does not happen');
  assert.ok(second.aside.every((s) => s.quest !== 6462), 'Troll Charm (#44, Ashenvale) is not worth a side stop from Thousand Needles');
  assert.ok(Math.abs(out.meanwhile.journalYards - 2096) < 20, `Mastok Wrilehiss (#62) is about 2096 yd from Ruul, as the frame said (${out.meanwhile.journalYards})`);
  assert.equal(out.meanwhile.journalNew, undefined, 'the new rule never shows #62 meanwhile');
  assert.ok(out.meanwhile.new === undefined || out.meanwhile.newSeconds <= 90, `the new meanwhile stop is within 90 s of Ruul (${out.meanwhile.new})`);
  const byId = Object.fromEntries(out.ashenvale.quests.map((q) => [q.id, q]));
  for (const [id, name] of [[868, 'Egg Hunt'], [1062, 'Goblin Invaders']]) {
    assert.equal(byId[id]?.worth, false, `${name} is not worth a side stop from Zoram'gar`);
    assert.equal(byId[id]?.bucket, 'abandon', `${name} is not worth finishing`);
  }
});
