// The hover panel's Next list (Display/RouteLine.lua RouteLine:Upcoming -> Port.Upcoming) on the real Horde route, for
// every race and class: it lists the route's own next steps in route order, never a step of a guide the character's
// chain does not hold. The case behind it: Turok (level-28 Tauren druid in Ashenvale) saw "Get the The Sepulcher flight
// path" after 17-22 #268 and 20-23 #185. That is "22-25 Hillsbrad / South Barrens" #12, the step at Karos Razok in
// Silverpine Forest (RestedXP Horde 20-30.lua, `.fp The Sepulcher` under `#name 22-25 Hillsbrad / South Barrens`), on
// the road from Undercity to Hillsbrad that every Horde race takes at this band; the number is the step's in its own
// guide, the steps the compile drops counted. The Sepulcher path of the Undead start ("12-14 Silverpine Forest") stays
// off a chain that does not go through Silverpine (Tauren, Troll, an Orc shaman: RestedXP's `#next` of their 10-12 guides names 12-17 The Barrens).
// The compiled route is machine-local (git-ignored): the test is skipped without it.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { createEngine, globalAsJson } from '../tools/lua.mjs';
import { skipIf } from './skip-if.mjs';

const root = join(import.meta.dirname, '..');
const routeFile = join(root, 'addon/Tauracle_RouteHorde/Route.lua');
const HILLSBRAD = '22-25 Hillsbrad / South Barrens';
const SILVERPINE = '12-14 Silverpine Forest';

// Each character at level 28, none of whose flight paths is known (KnowsFlight false: the step stays open).
const CASES = [
  { race: 'Tauren', cls: 'DRUID', silverpine: false },
  { race: 'Troll', cls: 'HUNTER', silverpine: false },
  { race: 'Orc', cls: 'SHAMAN', silverpine: false },
  { race: 'Orc', cls: 'WARRIOR', silverpine: true },
  { race: 'Undead', cls: 'ROGUE', silverpine: true },
  { race: 'Undead', cls: 'PRIEST', silverpine: true },
];

// From the guide's first step with Journey to Hillsbrad Foothills (493) taken: #9 is its accept, #10 and #11 wait on
// quests not in the log, #13 is a travel hint (completewith); #12 gets The Sepulcher path, #14 accepts Time To Strike
// (494), #15 gets the Tarren Mill path (RestedXP Horde 20-30.lua, read by hand).
const WANT = [`${HILLSBRAD}#12`, `${HILLSBRAD}#14`, `${HILLSBRAD}#15`];

const WALK = String.raw`
local P = __addon_ns.RoutePort
__out = {}
for _, c in ipairs(__cases) do
  local ctx = { class = c.cls, race = c.race, faction = "Horde", level = 28, game = "FOREVER", variant = "standard",
    mark = { id = __hillsbrad .. "#1" } }
  local steps = P.Chain(__route.guides, ctx)
  local st = { Done = function(_, q) return q == 493 end, InLog = function() return false end, Complete = function() return false end,
    Objective = function() return false end, Level = function() return 28 end, Xp = function() return 0, 1000 end,
    KnowsFlight = function() return false end }
  local guides, walk, positions = {}, {}, {}
  for _, s in ipairs(steps) do guides[s.guide] = true end
  for _, u in ipairs(P.Upcoming(steps, ctx, st, 3)) do walk[#walk + 1], positions[#positions + 1] = u.step.id, u.position end
  local names = {}
  for g in pairs(guides) do names[#names + 1] = g end
  __out[#__out + 1] = { walk = walk, positions = positions, guides = names }
end
`;

const toLua = (v) => {
  if (Array.isArray(v)) return `{${v.map(toLua).join(',')}}`;
  if (v && typeof v === 'object') return `{${Object.entries(v).map(([k, x]) => `[${JSON.stringify(k)}]=${toLua(x)}`).join(',')}}`;
  return typeof v === 'string' ? JSON.stringify(v) : String(v);
};

test('route Next list: the route\'s own steps in route order, for every Horde race and class', skipIf(existsSync(routeFile) ? false : `missing ${routeFile}`), async (t) => {
  t.diagnostic(`real data: ${routeFile}`);
  const lua = await createEngine();
  let out;
  try {
    await lua.doString('__addon_ns = { ClientApi = {} }');
    for (const f of ['Core/Boot.lua', 'Features/Route/Filter.lua', 'Features/Route/Port.lua']) {
      lua.global.set('__src', readFileSync(join(root, 'addon/Tauracle', f), 'utf8'));
      await lua.doString(`assert(load(__src, "@${f}"))("Tauracle", __addon_ns)`);
    }
    lua.global.set('__src', readFileSync(routeFile, 'utf8'));
    await lua.doString('local s = {}; assert(load(__src, "@Route.lua"))("R", s); __route = s.GeneratedRoute; __src = nil');
    await lua.doString(`__cases = ${toLua(CASES)}; __hillsbrad = ${JSON.stringify(HILLSBRAD)}`);
    await lua.doString(WALK);
    out = await globalAsJson(lua, '__out');
  } finally {
    lua.global.close();
  }
  for (const [i, c] of CASES.entries()) {
    const r = out[i];
    await t.test(`${c.race} ${c.cls}`, () => {
      assert.deepEqual(r.walk, WANT, 'the Sepulcher path, then Time To Strike, then the Tarren Mill path');
      for (let k = 1; k < r.positions.length; k++) assert.ok(r.positions[k] > r.positions[k - 1], `route order: ${r.positions}`);
      assert.equal(r.guides.includes(SILVERPINE), c.silverpine, `${SILVERPINE} on the chain: ${r.guides}`);
    });
  }
});
