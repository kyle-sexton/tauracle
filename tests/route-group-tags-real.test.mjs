import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { addonRoot } from '../tools/config.mjs';
import { createEngine, globalAsJson } from '../tools/lua.mjs';
import { aggregateGuides, auditFaction, defaultFrames } from '../tools/route-audit.mjs';
import { skipIf } from './skip-if.mjs';

const aggregate = (faction) => join(addonRoot, `Tauracle_Route${faction}`, 'Aggregate.lua');
const NEED = [
  aggregate('Horde'),
  join(addonRoot, 'Tauracle_Data', 'Quests.lua'),
  join(addonRoot, 'Tauracle', 'Generated', 'Plan.lua'),
];
const frames = defaultFrames();
const missing = NEED.filter((f) => !existsSync(f));
const noData = !frames
  ? 'missing the db2 UiMap tables (node tools/forever/db2.mjs)'
  : missing.length
    ? `missing ${missing.join(', ')} (node tools/data.mjs, tools/plan.mjs, tools/route.mjs --aggregate)`
    : false;

const POISONS_CHAIN = [2478, 2479, 2480];
const ELITE_STEP = 2478;
const DREADSTEED_CHAIN = [7623, 7624, 7625, 7629, 7630, 7631];
const DREADSTEED = 7631;

const stepsOf = (guides, questId) =>
  guides
    .flatMap((g) => g.steps.map((s, i) => ({ ...s, id: `${g.name}#${i + 1}`, first: g.from })))
    .filter((s) => s.elements.some((e) => e.questId === questId));
const isGroup = (step) => (step.guards ?? []).some((g) => g.kind === 'group');

test(
  'on real data, the Horde aggregate routes the rogue Poisons chain (2478 elite, then 2479, 2480) for rogues only, untagged, its elite step left to the threat check',
  skipIf(noData),
  async () => {
    const guides = await aggregateGuides('Horde');
    for (const q of POISONS_CHAIN) {
      const steps = stepsOf(guides, q);
      const kinds = new Set(
        steps.flatMap((s) => s.elements.filter((e) => e.questId === q).map((e) => e.kind)),
      );
      assert.ok(
        kinds.has('accept') && kinds.has('turnin'),
        `${q} is accepted and turned in on the route (${[...kinds]})`,
      );
      assert.ok(
        steps.every((s) => s.filter === 'Rogue'),
        `${q}'s steps are for rogues: ${steps.map((s) => s.filter)}`,
      );
      assert.ok(
        !steps.some(isGroup),
        `${q} carries no group guard: an ability chain's open-world elite is a threat-check call`,
      );
      assert.ok(
        steps.every((s) => s.ability),
        `${q} walks as ability-chain work`,
      );
    }
    const judged = await auditFaction('Horde', {
      frames,
      afterLoad: async (lua) => {
        await lua.doString(`__env.setClass("ROGUE")
local out = {}
for _, level in ipairs({ 20, 24 }) do
  local a = __env.holds:Assess(${ELITE_STEP}, level)
  out[#out + 1] = a and { level = level, held = a.held == true, score = a.score } or { level = level, none = true }
end
__judged = { verdicts = out, warn = __addon_ns.Threat.SOLO_MAX * __addon_ns.Threat.WARN_SHARE }`);
        return globalAsJson(lua, '__judged');
      },
    });
    for (const v of judged.verdicts) {
      assert.ok(!v.none, `the threat check judges ${ELITE_STEP}'s kills at level ${v.level}`);
      assert.ok(
        v.held || v.score > judged.warn,
        `at level ${v.level} the elite step is held or warned (score ${v.score}, warn above ${judged.warn})`,
      );
    }
  },
);

const SHOW = String.raw`
local Port = __addon_ns.RoutePort
local c = __case
local ctx = { class = c.class, race = c.race, faction = "Horde", level = 60, game = "FOREVER", gender = 2, variant = "standard", mode = "fast", skipped = {} }
local done = {}
for _, q in ipairs(c.done or {}) do done[q] = true end
local st = {
  Done = function(_, q) return done[q] == true end, InLog = function() return false end, Complete = function() return false end,
  Objective = function() return false end, Level = function() return 60 end, Xp = function() return 0, 1 end,
}
if c.group then st.GroupQuests = function() return true end end
local out = { applies = {}, later = nil }
local steps = {}
for _, g in ipairs(__guides) do
  for i, s in ipairs(g.steps) do
    s.id, s.variant, s.first, s.top = g.name .. "#" .. i, "aggregate", g.from, g.to
    steps[#steps + 1] = s
  end
end
for _, s in ipairs(steps) do
  for _, e in ipairs(s.elements) do
    if e.questId == c.quest and e.kind == "accept" then out.applies[#out.applies + 1] = Port.Applies(s, ctx, st) end
  end
end
local later = Port.GroupLater(steps, ctx, st)
out.later = later and later.text or false
out.laterQuest = later and later.questId or false
__shown = out
`;

test(
  'on real data, the warlock Dreadsteed chain (7623-7631) is on the Horde aggregate tagged group: Port hides it with Group quests on the route off and shows it on, and names it on the Later: line while off',
  skipIf(noData),
  async () => {
    const guides = await aggregateGuides('Horde');
    for (const q of DREADSTEED_CHAIN) {
      const steps = stepsOf(guides, q);
      assert.ok(
        steps.some((s) => s.elements.some((e) => e.questId === q && e.kind === 'accept')),
        `${q} is accepted on the route`,
      );
      assert.ok(steps.every(isGroup), `every step of ${q} carries the group guard`);
      assert.ok(
        steps.every((s) => s.filter === 'Warlock'),
        `${q} is for warlocks`,
      );
    }
    const lua = await createEngine();
    try {
      await lua.doString('__addon_ns = {}');
      for (const f of ['Core/Boot.lua', 'Features/Route/Filter.lua', 'Features/Route/Port.lua']) {
        lua.global.set('__src', readFileSync(join(addonRoot, 'Tauracle', f), 'utf8'));
        await lua.doString(`assert(load(__src, "@${f}"))("Tauracle", __addon_ns)`);
      }
      lua.global.set('__src', readFileSync(aggregate('Horde'), 'utf8'));
      await lua.doString(
        'local s = {}; assert(load(__src, "@Aggregate.lua"))("x", s); __guides = s.GeneratedAggregate.factions.Horde; __src = nil',
      );
      const shown = async (c) => {
        await lua.doString(
          `__case = { class = "${c.class}", race = "Orc", quest = ${c.quest}, group = ${c.group}, done = { ${(c.done ?? []).join(',')} } }`,
        );
        await lua.doString(SHOW);
        return globalAsJson(lua, '__shown');
      };
      const off = await shown({ class: 'WARLOCK', quest: 7623, group: false });
      const on = await shown({ class: 'WARLOCK', quest: 7623, group: true });
      const final = await shown({
        class: 'WARLOCK',
        quest: DREADSTEED,
        group: true,
        done: [7629, 7630],
      });
      const rogue = await shown({ class: 'ROGUE', quest: 7623, group: false });
      assert.deepEqual(off.applies, [false], "groups off: Lord Banehollow's accept is hidden");
      assert.deepEqual(on.applies, [true], 'groups on: it shows');
      assert.ok(
        final.applies.length > 0 && final.applies.every((v) => v === true),
        "groups on, Imp Delivery and Arcanite turned in: Dreadsteed of Xoroth's accept shows",
      );
      const warlockGroup = (q) =>
        q !== false &&
        stepsOf(guides, q).length > 0 &&
        stepsOf(guides, q).every((s) => isGroup(s) && s.filter === 'Warlock');
      assert.match(
        off.later,
        /^Later: group quest .+ \(Group quests on the route is off\)/,
        'groups off: the Later: line names a held chain',
      );
      assert.ok(
        warlockGroup(off.laterQuest),
        `groups off: the Later: line's quest ${off.laterQuest} is a warlock group-chain accept`,
      );
      assert.equal(on.later, false, 'groups on: nothing is left for later');
      assert.ok(!warlockGroup(rogue.laterQuest), 'a rogue is never pointed at a warlock chain');
    } finally {
      lua.global.close();
    }
  },
);
