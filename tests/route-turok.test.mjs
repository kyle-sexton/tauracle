// Realign and the walk after it for one live character, end to end on the real Horde route: Turok, a level-26 Tauren
// druid whose quest log (tests/fixtures/route/turok-questlog.json, tools/questlog.mjs --json after a /reload) holds
// Barrens and Thousand Needles quests. The owner's brief (2026-12-03) states what must hold: Realign lands on a step
// for a quest in his log; the steps after it take no grey quest and none he abandoned (Chol'aruk the Ravener, Altered
// Beings, Blood Feeders, Super Reaper 6000); the Brackenwall Village flight master (Dustwallow Marsh) is no stop on the
// way. The compiled route and the quest dump are machine-local (git-ignored): the test is skipped without them.
// Quest levels, prerequisites and maps come from data/quests; the game's grey line at 26 is 19 (green range 7,
// QuestieLib GetQuestGreyLevel: 26 - floor(26 / 10) - 5); a quest's prerequisites are done when it is in the log.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { createEngine, globalAsJson } from '../tools/lua.mjs';
import { skipIf } from './skip-if.mjs';

const root = join(import.meta.dirname, '..');
const routeFile = join(root, 'addon/Tauracle_RouteHorde/Route.lua');
const questDir = join(root, 'data/quests/Horde');
const missing = [routeFile, questDir].filter((f) => !existsSync(f));

const BARRENS = 1413,
  NEEDLES = 1441,
  STONETALON = 1442,
  DUSTWALLOW = 1445;
const ABANDONED = [97003, 97005, 880, 6461, 1093, 6393];
const GREY_BELOW = 19,
  FULL_FROM = 21;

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

function quests() {
  const out = {};
  for (const f of readdirSync(questDir).filter((x) => x.endsWith('.json'))) {
    for (const q of JSON.parse(readFileSync(join(questDir, f), 'utf8')).quests ?? []) {
      out[q.id] ??= {
        level: q.level,
        name: q.name,
        single: q.preQuestSingle ?? [],
        group: q.preQuestGroup ?? [],
        exclusive: q.exclusiveTo ?? [],
      };
    }
  }
  return out;
}

const WALK = String.raw`
local ns, Port = __addon_ns, __addon_ns.RoutePort
local Q, log, abandoned = __quests, __log, {}
for _, id in ipairs(__abandoned) do abandoned[id] = true end
local inLog, complete, done = {}, {}, {}
for _, q in ipairs(log) do inLog[q.id], complete[q.id] = true, q.complete == true end
for id in pairs(inLog) do
  local p = Q[id]
  if p then
    for _, g in ipairs(p.group) do done[g] = true end
    if p.single[1] then done[p.single[1]] = true end
  end
end
local function level(q) return Q[q] and Q[q].level or nil end
local st = {
  Done = function(_, q) return done[q] == true end, InLog = function(_, q) return inLog[q] == true end,
  Complete = function(_, q) return complete[q] == true end, Objective = function() return false end,
  Abandoned = function(_, q) return abandoned[q] == true end,
  Level = function() return 26 end, Xp = function() return 0, 1 end, KnowsFlight = function() return nil end,
  Grey = function(_, q) local l = level(q) return l ~= nil and l > 0 and l < __greyBelow end,
  Waits = function(self, q)
    local p = Q[q]
    if not p then return nil end
    for _, id in ipairs(p.exclusive) do if self:Done(id) or self:InLog(id) then return { took = id } end end
    for _, id in ipairs(p.group) do if not self:Done(id) then return { needs = id } end end
    if #p.single == 0 then return nil end
    for _, id in ipairs(p.single) do if self:Done(id) then return nil end end
    return { needs = p.single[1] }
  end,
}
local ctx = { class = "DRUID", race = "Tauren", faction = "Horde", level = 26, game = "FOREVER", gender = 2, variant = "standard" }
local steps = Port.Chain(__route.guides, ctx)
local position, landed, why = Port.Realign(steps, ctx, st, { greenRange = 7, level = level })
local function view(item)
  local s, open = item.step, {}
  for _, e in ipairs(s.elements) do
    if e.questId and Port.Element(e, ctx, st) == "open" then open[#open + 1] = { kind = e.kind, questId = e.questId, level = level(e.questId) } end
  end
  return { id = s.id, guide = s.guide, position = item.position, map = s.point and s.point.uiMapId, text = s.text, open = open }
end
__result = { why = why }
if position then
  ctx.mark = { id = landed.id }
  __result.steps = {}
  for i, item in ipairs(Port.Upcoming(steps, ctx, st, 9)) do __result.steps[i] = view(item) end
  __result.ahead = {}
  for i, item in ipairs(Port.Upcoming(steps, ctx, st, 40)) do __result.ahead[i] = view(item) end
  local maps = { [__needles] = true }
  if landed.point and landed.point.uiMapId then maps[landed.point.uiMapId] = true end
  local levels = Port.MapLevels(steps)
  __result.brackenwall = Port.FarFlight({ point = { uiMapId = __dustwallow } }, { maps = maps, level = 26,
    mapLevel = function(m) return levels[m] end }) or "none"
  __result.dustwallowLevel = levels[__dustwallow] or "none"
end
`;

test(
  'route: Turok (26, Horde) realigns to his log and walks on without grey, abandoned or far stops',
  skipIf(missing.length ? `missing ${missing.join(', ')}` : false),
  async (t) => {
    t.diagnostic(`real data: ${[routeFile, questDir].join(', ')}`);
    const log = JSON.parse(
      readFileSync(join(root, 'tests/fixtures/route/turok-questlog.json'), 'utf8'),
    ).quests;
    const lua = await createEngine();
    let result;
    try {
      await lua.doString('__addon_ns = {}');
      for (const f of ['Core/Boot.lua', 'Features/Route/Filter.lua', 'Features/Route/Port.lua']) {
        lua.global.set('__src', readFileSync(join(root, 'addon/Tauracle', f), 'utf8'));
        await lua.doString(`assert(load(__src, "@${f}"))("Tauracle", __addon_ns)`);
      }
      lua.global.set('__src', readFileSync(routeFile, 'utf8'));
      await lua.doString(
        'local s = {}; assert(load(__src, "@Route.lua"))("Tauracle_RouteHorde", s); __route = s.GeneratedRoute; __src = nil',
      );
      await lua.doString(`__quests = ${toLua(quests())}`);
      await lua.doString(`__log = ${toLua(log.map((q) => ({ id: q.id, complete: q.complete })))}`);
      await lua.doString(
        `__greyBelow, __needles, __dustwallow, __abandoned = ${GREY_BELOW}, ${NEEDLES}, ${DUSTWALLOW}, ${toLua(ABANDONED)}`,
      );
      await lua.doString(WALK);
      result = await globalAsJson(lua, '__result');
    } finally {
      lua.global.close();
    }
    const inLog = new Set(log.map((q) => q.id));
    const steps = result.steps ?? [];
    t.diagnostic(
      `landed (${result.why}): ${steps.map((s) => `${s.id} @${s.map} ${s.open.map((e) => `${e.kind}:${e.questId}[${e.level}]`).join(',')}`).join(' | ')}`,
    );
    t.diagnostic(
      `Brackenwall flight path: ${result.brackenwall}; Dustwallow's first guide level: ${result.dustwallowLevel}`,
    );

    assert.equal(result.why, 'log', 'Realign lands on a step for a quest in the log');
    const [landing, ...next] = steps;
    assert.ok(
      [BARRENS, NEEDLES].includes(landing.map),
      `landing ${landing.id} is in the Barrens or Thousand Needles (map ${landing.map})`,
    );
    assert.ok(
      landing.open.some((e) => inLog.has(e.questId) && e.kind !== 'accept' && e.level >= FULL_FROM),
      `landing ${landing.id} works a full-experience quest in the log`,
    );
    assert.equal(next.length, 8, 'eight steps follow the landing');
    for (const s of steps) {
      for (const e of s.open) {
        if (e.kind === 'accept') {
          assert.ok(!inLog.has(e.questId), `${s.id}: accept of ${e.questId} already in the log`);
          assert.ok(
            e.level == null || e.level >= GREY_BELOW,
            `${s.id}: grey accept ${e.questId} (level ${e.level})`,
          );
          assert.ok(
            !ABANDONED.includes(e.questId),
            `${s.id}: accept of abandoned quest ${e.questId}`,
          );
        } else {
          assert.ok(inLog.has(e.questId), `${s.id}: ${e.kind} of ${e.questId} not in the log`);
          assert.ok(
            e.level >= GREY_BELOW || log.find((q) => q.id === e.questId).complete,
            `${s.id}: grey unfinished ${e.questId}`,
          );
        }
      }
    }
    assert.notEqual(
      result.brackenwall,
      'none',
      'the Brackenwall Village flight master is no stop on the way',
    );

    for (const s of result.ahead ?? []) {
      for (const e of s.open) {
        assert.ok(
          !(e.kind === 'accept' && ABANDONED.includes(e.questId)),
          `${s.id}: accept of abandoned quest ${e.questId} further on`,
        );
      }
    }

    await t.test(
      "a Stonetalon pickup shown is RestedXP's own next step, not grey and not abandoned (RestedXP's 17-22 order goes there)",
      () => {
        for (const [i, s] of steps.entries()) {
          if (i === 0 || s.map !== STONETALON || !s.open.some((e) => e.kind === 'accept')) continue;
          const before = steps[i - 1];
          assert.equal(
            s.guide,
            before.guide,
            `${s.id} follows ${before.id} in the same RestedXP guide`,
          );
          assert.ok(
            s.position > before.position,
            `${s.id} comes after ${before.id} in RestedXP's order`,
          );
          for (const e of s.open.filter((x) => x.kind === 'accept')) {
            assert.ok(
              e.level != null && e.level >= GREY_BELOW,
              `${s.id}: accept of ${e.questId} is not grey (level ${e.level})`,
            );
            assert.ok(
              !ABANDONED.includes(e.questId),
              `${s.id}: accept of ${e.questId} is not abandoned`,
            );
            assert.ok(
              !inLog.has(e.questId),
              `${s.id}: accept of ${e.questId} is not already in the log`,
            );
          }
        }
      },
    );
  },
);
