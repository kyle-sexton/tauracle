import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { addonRoot } from '../tools/config.mjs';
import { globalAsJson } from '../tools/lua.mjs';
import { auditFaction, defaultFrames } from '../tools/route-audit.mjs';
import { readAbsentMobs } from '../tools/data.mjs';

const frames = defaultFrames();
const missing = (faction) => (!frames ? 'no client map frames'
  : [join(`Tauracle_Route${faction}`, 'Aggregate.lua'), join('Tauracle_Data', 'Mobs.lua')].find((f) => !existsSync(join(addonRoot, f)))) ?? false;

const LINES = `
local ns, api = __addon_ns, __addon_ns.ClientApi
api.PlayerClass = function() return "WARRIOR" end
__rows = {}
for _, r in ipairs(__routes) do
  for _, g in ipairs(r.source == "aggregate" and r.guides or {}) do
    for _, s in ipairs(g.steps) do
      local e = s.elements[1]
      local info = __env.info(e.questId)
      local opensAt = math.max(g.from, tonumber(info and info.requiredLevel) or 0)
      local p = ns.RoutePort.MapPoint(s.point, api.MapPosFromWorld)
      __rows[#__rows + 1] = { questId = e.questId, kind = e.kind, level = opensAt, line = p and __env.holds:Nearby(p, opensAt, __faction) or nil }
    end
  end
end
__absent = {}
for _, id in ipairs(__ids) do __absent[tostring(id)] = ns.Mobs:Spawns(id) and #ns.Mobs:Spawns(id) or 0 end`;

async function linesOf(faction) {
  return auditFaction(faction, { frames, then: async (lua) => {
    await lua.doString(`__ids = {${[89, 217049, ...readAbsentMobs()].join(',')}}`);
    await lua.doString(LINES);
    return { rows: await globalAsJson(lua, '__rows'), standing: await globalAsJson(lua, '__absent') };
  } });
}

for (const faction of ['Horde', 'Alliance']) {
  test(`${faction}: under a third of the route's steps name a danger, and none a roaming, summoned or event mob`, { skip: missing(faction) }, async (t) => {
    const { rows, standing } = await linesOf(faction);
    const named = rows.filter((r) => r.line);
    t.diagnostic(`${named.length} of ${rows.length} steps name a danger`);
    assert.ok(named.length > 0 && named.length < rows.length / 3, `${named.length} of ${rows.length}`);
    assert.deepEqual(Object.entries(standing).filter(([, n]) => n), [], 'Infernal, Mirror Image and the absent list stand nowhere');
    const counts = Object.groupBy(named, (r) => r.line.replace(/ \(level.*/, ''));
    assert.deepEqual(Object.keys(counts).filter((n) => /^(Infernal|Mirror Image|Minion of Omen|Omen|Anachronos)$/.test(n)), []);
    assert.ok((counts['The Windreaver'] ?? []).length <= 5, 'one roaming rare elite is named only at its spawn');
    assert.deepEqual(named.filter((r) => /level (9999|-|0)/.test(r.line)), []);
  });
}

test('Horde: a lone elite standing on a step is named until the player outlevels it', { skip: missing('Horde') }, async () => {
  const { rows } = await linesOf('Horde');
  const bulwark = rows.filter((r) => r.line?.startsWith('Fallen Hero (level 60 elite)'));
  assert.ok(bulwark.length > 0 && bulwark.every((r) => r.level <= 60));
});
