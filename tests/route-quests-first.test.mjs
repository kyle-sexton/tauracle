import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { globalAsJson } from '../tools/lua.mjs';
import { XP_TO_LEVEL } from '../tools/route-bench.mjs';
import { harness, missing } from './route-stops/harness.mjs';
import { skipIf } from './skip-if.mjs';

const root = join(import.meta.dirname, '..');
const ALLIANCE = join(root, 'addon/Tauracle_RouteAlliance/Aggregate.lua');
const absent = [...missing, ...(existsSync(ALLIANCE) ? [] : [ALLIANCE])];
const skip = absent.length ? `missing ${absent.join(', ')}` : false;
const LEVELS = [10, 55];
const STEP = 0.05;

const MEASURE = `
local ns = __addon_ns
local Fill, api = ns.RouteFill, ns.ClientApi
__ratios = {}
local sets = { Horde = ns.GeneratedAggregate.factions.Horde, Alliance = __alliance.factions.Alliance }
for faction, guides in pairs(sets) do
  for level = ${LEVELS[0]}, ${LEVELS[1]} do
    local seen = {}
    for _, g in ipairs(guides) do
      if g.uiMapId and g.from <= level and level <= g.to and not seen[g.uiMapId] then
        seen[g.uiMapId] = true
        local camp = Fill.GrindCamp({ source = ns.Mobs, size = api.MapSize, uiMapId = g.uiMapId, x = 0.5, y = 0.5, level = level, faction = faction,
          toGo = __need[level + 1], risky = function() return false end })
        local rate = camp and Fill.GrindAt({ source = ns.Mobs, size = api.MapSize, level = level, faction = faction, uiMapId = g.uiMapId, x = camp.point.x, y = camp.point.y })
        if rate then __ratios[#__ratios + 1] = rate / Fill.EvenRate(level) end
      end
    end
  end
end`;

const quantile = (sorted, p) => {
  const i = (sorted.length - 1) * p;
  const lo = Math.floor(i);
  return sorted[lo] + (sorted[Math.ceil(i)] - sorted[lo]) * (i - lo);
};

test(
  "route: QUESTS_FIRST is the median, to 0.05, of the best grind camp's rate over the even-mob rate in the zones the route uses at 10 to 55, both factions",
  skipIf(skip),
  async (t) => {
    const h = await harness();
    try {
      h.lua.global.set('__src', readFileSync(ALLIANCE, 'utf8'));
      await h.lua.doString(
        'local s = {}; assert(load(__src, "@Aggregate"))("Tauracle_RouteAlliance", s); __alliance = s.GeneratedAggregate; __src = nil',
      );
      await h.lua.doString(`__need = {${XP_TO_LEVEL.join(',')}}`);
      await h.lua.doString(MEASURE);
      const ratios = Object.values(await globalAsJson(h.lua, '__ratios')).sort((a, b) => a - b);
      const [min, q1, median, q3, max] = [0, 0.25, 0.5, 0.75, 1].map((p) => quantile(ratios, p));
      t.diagnostic(
        `zone-levels with a camp ${ratios.length}: min ${min.toFixed(3)} q1 ${q1.toFixed(3)} median ${median.toFixed(3)} q3 ${q3.toFixed(3)} max ${max.toFixed(3)}`,
      );
      assert.ok(ratios.length > 500, `zone-levels with a camp (${ratios.length})`);
      const set = Number(
        readFileSync(join(root, 'addon/Tauracle/Features/Route/Service.lua'), 'utf8').match(
          /^local QUESTS_FIRST = ([\d.]+)$/m,
        )[1],
      );
      assert.equal(set, Number((Math.round(median / STEP) * STEP).toFixed(2)));
    } finally {
      h.close();
    }
  },
);
