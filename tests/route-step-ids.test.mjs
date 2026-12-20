import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { compileRoutes, renderRouteLua } from '../tools/route.mjs';
import { createEngine, globalAsJson } from '../tools/lua.mjs';

const root = join(import.meta.dirname, '..');
const rxp = join(import.meta.dirname, 'fixtures', 'addons', 'RXPGuides');
const GUIDE = '20-23 Stonetalon';

const CHAIN = String.raw`
local ctx = { class = "DRUID", race = "Tauren", faction = "Horde", level = 20, game = "FOREVER", variant = "standard" }
__out = {}
for _, step in ipairs(__addon_ns.RoutePort.Chain(__route.guides, ctx)) do __out[#__out + 1] = { id = step.id, index = step.index } end
`;

async function chainIds(questIds) {
  const guide = compileRoutes(rxp, { questIds: new Set(questIds) }).guides.find(
    (g) => g.name === GUIDE,
  );
  const route = renderRouteLua({
    guides: [{ ...guide, defaultfor: 'Tauren', next: undefined }],
    report: { version: 'v', hash: 'h' },
  });
  const lua = await createEngine();
  try {
    await lua.doString('__addon_ns = {}');
    for (const f of ['Core/Boot.lua', 'Features/Route/Filter.lua', 'Features/Route/Port.lua']) {
      lua.global.set('__src', readFileSync(join(root, 'addon/Tauracle', f), 'utf8'));
      await lua.doString(`assert(load(__src, "@${f}"))("Tauracle", __addon_ns)`);
    }
    lua.global.set('__src', route);
    await lua.doString(
      'local s = {}; assert(load(__src, "@Route.lua"))("R", s); __route = s.GeneratedRoute',
    );
    await lua.doString(CHAIN);
    return await globalAsJson(lua, '__out');
  } finally {
    lua.global.close();
  }
}

const id = (n) => ({ id: `${GUIDE}#${n}`, index: n });
const CASES = [
  {
    shape:
      'the quest data has 747: the unknown-quest step #2 and the Silvermoon City step #3 drop, the salute stays #4',
    questIds: [747],
    want: [id(1), id(4)],
  },
  {
    shape: 'the quest data gains 6002: #2 comes back and the salute is still #4',
    questIds: [747, 6002],
    want: [id(1), id(2), id(4)],
  },
  {
    shape: 'the quest data lacks every quest of #1 and #2: the salute is still #4',
    questIds: [],
    want: [id(4)],
  },
  {
    shape:
      'every quest known: only the zone drop is left, and the steps before it keep their place',
    questIds: [747, 6001, 6002],
    want: [id(1), id(2), id(4)],
  },
];

for (const c of CASES) {
  test(`route step ids do not move with the compile's quest data: ${c.shape}`, async () => {
    assert.deepEqual(await chainIds(c.questIds), c.want);
  });
}
