import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { createEngine, globalAsJson } from '../tools/lua.mjs';
import { skipIf } from './skip-if.mjs';

const root = join(import.meta.dirname, '..');
const routeFile = join(root, 'addon/Tauracle_RouteHorde/Route.lua');
const questDir = join(root, 'data/quests/Horde');
const xpFile = join(root, 'addon/Tauracle_QuestieDB/support/Forever/QuestXP/xpDB-classic.lua');
const missing = [routeFile, questDir, xpFile].filter((f) => !existsSync(f));

const FROM = '17-22 Stonetalon/Barrens/Ashenvale#268';
const TURNIN = '26-30 Ashenvale / Thousand Needles#147';
const STEELSNAP = 1131,
  THUNDER_BLUFF = 1456,
  NEEDLES = 1441;
const SPYING = '26-30 Ashenvale / Thousand Needles#162',
  HINT = '26-30 Ashenvale / Thousand Needles#131';
const CLOSER = '26-30 Ashenvale / Thousand Needles#134';

const WALK = String.raw`
local P, R = __addon_ns.RoutePort, __addon_ns.QuestRules
local levels, xp, inLog, complete, objectives = __levels, __xp, {}, {}, {}
for _, q in ipairs(__log) do inLog[q.id], complete[q.id], objectives[q.id] = true, q.complete == true, q.objectives end
local ctx = { class = "DRUID", race = "Tauren", faction = "Horde", level = 28, game = "FOREVER", variant = "standard", mark = { id = __from } }
local steps = P.Chain(__route.guides, ctx)
local from = P.Find(steps, __from)
local done = {}
for i = 1, from - 1 do
  for _, e in ipairs(steps[i].elements) do if e.questId and not inLog[e.questId] then done[e.questId] = true end end
end
local function worth(q) local r = xp[q] return r and R.Xp(r[2], r[1], 28, 60) or 0 end
local st = { Done = function(_, q) return done[q] == true end, InLog = function(_, q) return inLog[q] == true end,
  Complete = function(_, q) return complete[q] == true end,
  Objective = function(_, q, i) local o = objectives[q] and objectives[q][i] return o ~= nil and o.done == true end,
  Objectives = function(_, q) return objectives[q] and #objectives[q] or nil end,
  Level = function() return 28 end, Xp = function() return 0, 40000 end, Gray = function(_, q) return R.IsGray(q, levels[q], 28, 7) end,
  Worth = function(_, q) return worth(q) end, QuestLevel = function(_, q) return levels[q] end }
local look = { greenRange = 7, level = function(q) return levels[q] end, xp = worth, from = from, least = R.LOW_SHARE * 40000,
  seconds = function(s) return s.point and s.point.uiMapId == __tb and 30 or nil end }
local function opened(step)
  local out = {}
  for _, e in ipairs(step.elements) do
    if e.questId and P.Element(e, ctx, st) == "open" then out[#out + 1] = { kind = e.kind, questId = e.questId } end
  end
  return out
end
local function walkFrom(id)
  local c = { class = ctx.class, race = ctx.race, faction = ctx.faction, level = 28, game = "FOREVER", variant = "standard", mark = { id = id } }
  local out = {}
  for _, u in ipairs(P.Upcoming(steps, c, st, 5)) do out[#out + 1] = { id = u.step.id, open = opened(u.step) } end
  local first = P.Upcoming(steps, c, st, 1)[1]
  local kept = P.Ahead(steps, c, st, first.position)[__steelsnap] == true
  for _, b in ipairs(P.Behind(steps, c, st, first.position)) do
    for _, q in ipairs(b.quests) do if q == __steelsnap then kept = true end end
  end
  return out, kept
end
local position, landed, why = P.Realign(steps, ctx, st, look)
__out = { from = from, turnin = P.Find(steps, __turnin), landed = landed and { id = landed.id, open = opened(landed) }, why = why }
__out.walk, __out.kept = walkFrom(__turnin)
local RL = __addon_ns.RouteLine
local frameLook = { progress = function(q, i)
  local o = objectives[q] and objectives[q][i]
  if o then return __names[q] and __names[q][i], o.have or (o.done and 1 or 0), o.need or 1 end
end }
local function alsoAt(id)
  local also = P.Also(steps, ctx, st, P.Find(steps, id), __needles)
  return also and { line = RL.AlsoLine(also, frameLook, RL.ALSO), id = also.step.id } or { line = "none" }
end
__out.also = alsoAt(__spying)
for i = P.Find(steps, __hint) + 1, #steps do
  for _, l in ipairs(steps[i].carriedLabels or {}) do if l == "steelsnap" and not __out.closer then __out.closer = steps[i].id end end
end
objectives[__steelsnap] = { { done = true, have = 1, need = 1 } }
complete[__steelsnap] = true
__out.readyWalk = walkFrom(__turnin)
__out.readyAlso = alsoAt(__spying)
`;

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

test(
  "route: Turok (28) with Steelsnap's Rib 0/1 is never sent to hand Steelsnap in",
  skipIf(missing.length ? `missing ${missing.join(', ')}` : false),
  async (t) => {
    t.diagnostic(`real data: ${[routeFile, questDir, xpFile].join(', ')}`);
    const Q = {};
    for (const f of readdirSync(questDir).filter((x) => x.endsWith('.json'))) {
      for (const q of JSON.parse(readFileSync(join(questDir, f), 'utf8')).quests ?? [])
        Q[q.id] ??= q;
    }
    const XP = {};
    for (const m of readFileSync(xpFile, 'utf8').matchAll(/\[(\d+)\] = \{(\d+), (\d+)\}/g))
      XP[m[1]] = [Number(m[2]), Number(m[3])];
    const log = JSON.parse(
      readFileSync(join(root, 'tests/fixtures/route/turok-28-questlog.json'), 'utf8'),
    ).quests;
    const steelsnap = log.find((q) => q.id === STEELSNAP);
    assert.deepEqual(
      steelsnap && { complete: steelsnap.complete, objectives: steelsnap.objectives },
      { complete: false, objectives: [{ have: 0, need: 1, done: false }] },
      'the fixture holds Steelsnap at 0/1',
    );
    const lua = await createEngine();
    let out;
    try {
      await lua.doString(
        '__addon_ns = { ClientApi = { QuestGreenRange = function() return 7 end }, Events = { On = function() end }, Features = { OnChange = function() end } }',
      );
      for (const f of [
        'Core/Boot.lua',
        'Features/Route/Filter.lua',
        'Features/Route/Port.lua',
        'Features/Quests/Rules.lua',
        'Display/RouteLine.lua',
      ]) {
        lua.global.set('__src', readFileSync(join(root, 'addon/Tauracle', f), 'utf8'));
        await lua.doString(`assert(load(__src, "@${f}"))("Tauracle", __addon_ns)`);
      }
      lua.global.set('__src', readFileSync(routeFile, 'utf8'));
      await lua.doString(
        'local s = {}; assert(load(__src, "@Route.lua"))("R", s); __route = s.GeneratedRoute; __src = nil',
      );
      await lua.doString(
        `__levels = ${toLua(Object.fromEntries(Object.entries(Q).map(([k, q]) => [k, q.level])))}`,
      );
      await lua.doString(`__xp = ${toLua(XP)}`);
      await lua.doString(
        `__names = ${toLua({ [STEELSNAP]: (Q[STEELSNAP]?.objectives ?? []).map((o) => o.name) })}`,
      );
      await lua.doString(
        `__log = ${toLua(log.map((q) => ({ id: q.id, complete: q.complete, objectives: q.objectives.map((o) => ({ done: o.done, have: o.have, need: o.need })) })))}`,
      );
      await lua.doString(
        `__from, __turnin, __steelsnap, __tb, __needles, __spying = ${JSON.stringify(FROM)}, ${JSON.stringify(TURNIN)}, ${STEELSNAP}, ${THUNDER_BLUFF}, ${NEEDLES}, ${JSON.stringify(SPYING)}`,
      );
      await lua.doString(`__hint = ${JSON.stringify(HINT)}`);
      await lua.doString(WALK);
      out = await globalAsJson(lua, '__out');
    } finally {
      lua.global.close();
    }
    t.diagnostic(
      'done set: quests the chain names before the mark and not in the log (UNVERIFIED, as route-turok-27); travel: Thunder Bluff steps near, others REALIGN_FAR',
    );
    const show = (s) => `${s.id} ${s.open.map((e) => `${e.kind}:${e.questId}`).join(',')}`;
    t.diagnostic(`realign from ${FROM}: ${out.landed ? show(out.landed) : 'none'} (${out.why})`);
    t.diagnostic(`walk from #147, 0/1: ${out.walk.map(show).join(' | ')}`);
    t.diagnostic(`walk from #147, 1/1: ${out.readyWalk.map(show).join(' | ')}`);
    t.diagnostic(`frame at #162, 0/1: ${out.also.line}`);
    t.diagnostic(`frame at #162, 1/1: ${out.readyAlso.line}`);

    assert.ok(
      out.turnin > out.from,
      `#147 is after the mark, where D48 weighs it (${out.turnin} > ${out.from})`,
    );
    assert.notEqual(out.landed?.id, TURNIN, 'Realign never lands on the Steelsnap turn-in at 0/1');
    const ready = new Set(log.filter((q) => q.complete).map((q) => q.id));
    for (const e of out.landed?.open ?? []) {
      if (e.kind === 'turnin')
        assert.ok(
          ready.has(e.questId),
          `Realign landed on a turn-in of ${e.questId}, not ready in the log`,
        );
    }
    assert.equal(
      out.walk[0].id,
      TURNIN,
      'the walk from the saved #147 mark waits there, as RXPGuides does until the quest is turned in',
    );
    assert.ok(
      !out.walk.some((s) => s.open.some((e) => e.kind === 'turnin' && e.questId === STEELSNAP)),
      'no step offers the Steelsnap turn-in as ready to hand in',
    );
    assert.equal(out.kept, true, 'Steelsnap stays on the route (Port.Ahead or Port.Behind)');
    assert.equal(
      out.readyWalk[0].id,
      TURNIN,
      "with Steelsnap's Rib 1/1 the walk stops at the turn-in",
    );
    assert.equal(
      out.closer,
      CLOSER,
      'the steelsnap label of the dropped Thalanaar Moonwell step (RestedXP Horde 20-30.lua:3874) sits on the next kept step',
    );
    assert.equal(
      out.also.id,
      HINT,
      'at #162 Grimtotem Spying the closed Steelsnap hint is the Also line (D69): the quest is in the log, 0/1, its turn-in on the route',
    );
    assert.equal(
      out.also.line,
      "Also: Keep an eye out for Steelsnap. He patrols around the zone. \u00b7 Steelsnap's Rib 0/1",
      "the guide's text and the live count",
    );
    assert.notEqual(
      out.readyAlso.id,
      HINT,
      "with Steelsnap's Rib 1/1 the Steelsnap Also line is gone",
    );
    assert.ok(
      !out.readyAlso.line.includes('Steelsnap'),
      `with Steelsnap's Rib 1/1 no Also line names Steelsnap (${out.readyAlso.line})`,
    );
  },
);
