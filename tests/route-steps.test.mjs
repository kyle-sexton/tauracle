import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { createEngine, globalAsJson } from '../tools/lua.mjs';
import { skipIf } from './skip-if.mjs';

const root = join(import.meta.dirname, '..');
const routeFile = (faction) => join(root, `addon/Tauracle_Route${faction}/Route.lua`);
const skip = (faction) =>
  existsSync(routeFile(faction)) ? false : `missing ${routeFile(faction)}`;

const WALK = String.raw`
local Port, c = __addon_ns.RoutePort, __case
local set = function(list) local t = {} for _, q in ipairs(list or {}) do t[q] = true end return t end
local inLog, done, complete = set(c.inLog), set(c.done), set(c.complete)
local st = {
  Done = function(_, q) return done[q] == true end, InLog = function(_, q) return inLog[q] == true end,
  Complete = function(_, q) return complete[q] == true end,
  Objective = function(_, q, i) for _, o in ipairs((c.objectives or {})[tostring(q)] or {}) do if o == i then return true end end return false end,
  Fulfilled = function(_, q, i) return ((c.fulfilled or {})[tostring(q)] or {})[i] end,
  Items = function(_, item) return (c.items or {})[tostring(item)] or 0 end,
  Level = function() return c.level end, Xp = function() return 0, 1000 end, KnowsFlight = function() return nil end,
}
local ctx = { class = c.class, race = c.race, faction = c.faction, level = c.level, game = "FOREVER", gender = 2, variant = "standard" }
local steps = Port.Chain(__route.guides, ctx)
local function view(s)
  local open = {}
  for _, e in ipairs(s.elements) do
    local status = Port.Element(e, ctx, st)
    if status then open[#open + 1] = e.kind .. ":" .. tostring(e.questId) .. "=" .. status end
  end
  return { id = s.id, text = s.text, point = s.point, key = Port.Key(s), open = open }
end
__result = { upcoming = {}, steps = {} }
if c.mark then
  ctx.mark = { id = c.mark }
  for i, item in ipairs(Port.Upcoming(steps, ctx, st, c.n or 3)) do __result.upcoming[i] = view(item.step) end
end
for _, id in ipairs(c.show or {}) do
  local at = Port.Find(steps, id)
  if at then __result.steps[id] = view(steps[at]) end
end
`;

async function walk(c) {
  const lua = await createEngine();
  try {
    await lua.doString('__addon_ns = {}');
    for (const f of ['Core/Boot.lua', 'Features/Route/Filter.lua', 'Features/Route/Port.lua']) {
      lua.global.set('__src', readFileSync(join(root, 'addon/Tauracle', f), 'utf8'));
      await lua.doString(`assert(load(__src, "@${f}"))("Tauracle", __addon_ns)`);
    }
    lua.global.set('__src', readFileSync(routeFile(c.faction), 'utf8'));
    await lua.doString(
      'local s = {}; assert(load(__src, "@Route.lua"))("Tauracle_Route", s); __route = s.GeneratedRoute; __src = nil',
    );
    await lua.doString(`__case = ${toLua(c)}`);
    await lua.doString(WALK);
    return await globalAsJson(lua, '__result');
  } finally {
    lua.global.close();
  }
}

const toLua = (v) => {
  if (Array.isArray(v)) return `{${v.map(toLua).join(',')}}`;
  if (v && typeof v === 'object')
    return `{${Object.entries(v)
      .map(([k, x]) => `[${JSON.stringify(k)}]=${toLua(x)}`)
      .join(',')}}`;
  return v === null || v === undefined
    ? 'nil'
    : typeof v === 'string'
      ? JSON.stringify(v)
      : String(v);
};

const ids = (r) => r.upcoming.map((s) => s.id);
const TAUREN = { faction: 'Horde', race: 'Tauren', class: 'DRUID' };
const BARRENS = '12-17 The Barrens';
const NEEDLES = '26-30 Ashenvale / Thousand Needles';
const HILLSBRAD = '22-25 Hillsbrad / South Barrens';

test(
  'a textOnly .collect (flags 1) does not hold the step: the Blue nest clicked with 2 feathers left moves on',
  skipIf(skip('Horde')),
  async () => {
    const r = await walk({
      ...TAUREN,
      level: 16,
      mark: `${BARRENS}#287`,
      inLog: [905],
      objectives: { 905: [1] },
      items: { 5165: 2 },
    });
    assert.equal(ids(r)[0], `${BARRENS}#288`);
  },
);

test(
  'a .collect ignores its objFlags as an objective: Bear Meat stays open after Boar Intestines are done',
  skipIf(skip('Alliance')),
  async () => {
    const r = await walk({
      faction: 'Alliance',
      race: 'Dwarf',
      class: 'WARRIOR',
      level: 12,
      inLog: [418],
      objectives: { 418: [1] },
      show: ['12-14 Loch Modan (Dwarf/Gnome)#47'],
    });
    const step = r.steps['12-14 Loch Modan (Dwarf/Gnome)#47'];
    assert.ok(step, 'the Bear Meat step is in the chain');
    assert.ok(step.open.includes('complete:418=open'), `Bear Meat still to collect: ${step.open}`);
  },
);

test(
  'a vendor .collect tied to a quest is no objective: the Firebolt grimoire stays to buy, and its key is its own',
  skipIf(skip('Horde')),
  async () => {
    const r = await walk({
      faction: 'Horde',
      race: 'Orc',
      class: 'WARLOCK',
      level: 9,
      inLog: [837, 786],
      objectives: { 837: [1, 2], 786: [1] },
      show: ['6-10 Durotar#194', '6-10 Durotar#18', '6-10 Durotar#37'],
    });
    assert.ok(
      r.steps['6-10 Durotar#194'].open.includes('complete:837=open'),
      `grimoire: ${r.steps['6-10 Durotar#194'].open}`,
    );
    const warrior = await walk({
      faction: 'Horde',
      race: 'Orc',
      class: 'WARRIOR',
      level: 9,
      show: ['6-10 Durotar#18', '6-10 Durotar#37'],
    });
    assert.notEqual(
      warrior.steps['6-10 Durotar#18'].key,
      warrior.steps['6-10 Durotar#37'].key,
      'a skip of the axe purchase leaves the attack plan step',
    );
  },
);

test(
  "a .collect with objFlags 0 is done once its quest is in the log (Fizsprocket's documents)",
  skipIf(skip('Horde')),
  async () => {
    const r = await walk({
      ...TAUREN,
      level: 10,
      mark: '6-12 Mulgore#172',
      inLog: [98424],
      objectives: { 765: [1] },
    });
    assert.equal(ids(r)[0], '6-12 Mulgore#173');
  },
);

test(
  ".complete quest,objective,objMax is done at the guide's partial count",
  skipIf(skip('Horde')),
  async () => {
    const r = await walk({
      ...TAUREN,
      level: 23,
      mark: `${HILLSBRAD}#45`,
      inLog: [549],
      fulfilled: { 549: [7, 7] },
    });
    assert.ok(ids(r).length > 0 && ids(r)[0] !== `${HILLSBRAD}#45`, ids(r).join(' | '));
    const before = await walk({
      ...TAUREN,
      level: 23,
      mark: `${HILLSBRAD}#45`,
      inLog: [549],
      fulfilled: { 549: [6, 7] },
    });
    assert.equal(ids(before)[0], `${HILLSBRAD}#45`);
  },
);

test(
  '.disablecheckbox makes the element before it not count: Barrens#169 ends with the hides',
  skipIf(skip('Horde')),
  async () => {
    const r = await walk({
      ...TAUREN,
      level: 16,
      mark: `${BARRENS}#169`,
      done: [819],
      inLog: [95494, 821],
      objectives: { 95494: [1] },
    });
    assert.ok(ids(r).length > 0);
    assert.notEqual(ids(r)[0], `${BARRENS}#169`);
  },
);

test(
  'a #sticky step runs after the steps before its #requires partner, keeping its id',
  skipIf(skip('Horde')),
  async () => {
    const r = await walk({
      ...TAUREN,
      level: 23,
      mark: `${HILLSBRAD}#118`,
      inLog: [893, 879],
      n: 8,
    });
    const order = ids(r);
    const sticky = order.indexOf(`${HILLSBRAD}#119`);
    assert.ok(
      sticky > order.indexOf(`${HILLSBRAD}#120`) && order.indexOf(`${HILLSBRAD}#120`) >= 0,
      order.join(' | '),
    );
    assert.ok(
      sticky < order.indexOf(`${HILLSBRAD}#124`) || order.indexOf(`${HILLSBRAD}#124`) < 0,
      order.join(' | '),
    );
  },
);

test(
  'an #optional grind step holds as RestedXP holds it: level 16 before the hard Sludge Fen quests',
  skipIf(skip('Horde')),
  async () => {
    const r = await walk({ ...TAUREN, level: 15, mark: `${BARRENS}#192`, done: [819] });
    assert.equal(ids(r)[0], `${BARRENS}#193`);
  },
);

test(
  "#optional << filter is optional only where its filter applies: Seeking Refuge's turn-in for an Undead",
  skipIf(skip('Horde')),
  async () => {
    const r = await walk({
      faction: 'Horde',
      race: 'Scourge',
      class: 'WARRIOR',
      level: 9,
      mark: '6-12 Tirisfal Glades#69',
      inLog: [99144],
      complete: [99144],
    });
    assert.equal(ids(r)[0], '6-12 Tirisfal Glades#69');
  },
);

test(
  'filtered and later instruction lines are kept in the step text',
  skipIf(skip('Horde')),
  async () => {
    const r = await walk({ ...TAUREN, level: 28, show: [`${HILLSBRAD}#17`, `${NEEDLES}#104`] });
    assert.match(r.steps[`${HILLSBRAD}#17`].text ?? '', /Lydon/);
    assert.match(r.steps[`${NEEDLES}#104`].text ?? '', /Hagar Lightninghoof/);
  },
);

test(
  'a .goto << filter leaves the point to the characters it applies to',
  skipIf(skip('Horde')),
  async () => {
    const r = await walk({
      faction: 'Horde',
      race: 'Skyborne',
      class: 'WARRIOR',
      level: 10,
      show: ['9-13 Zephras Isle V2#187'],
    });
    const p = r.steps['9-13 Zephras Isle V2#187'].point;
    assert.deepEqual([p.uiMapId, p.zx, p.zy], [2521, 0.5681, 0.6111]);
  },
);

test(
  'Test of Faith: the jump off the platform is a step before the turn-in',
  skipIf(skip('Horde')),
  async () => {
    const r = await walk({ ...TAUREN, level: 26, mark: `${NEEDLES}#112`, inLog: [1149] });
    assert.equal(ids(r)[0], `${NEEDLES}#113`);
    assert.deepEqual(
      [r.upcoming[0].point.uiMapId, r.upcoming[0].point.zx, r.upcoming[0].point.zy],
      [1441, 0.264, 0.326],
    );
  },
);
