import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { buildData, patrolsFrom, simplify } from '../tools/data.mjs';
import { createEngine, globalAsJson } from '../tools/lua.mjs';
import { dangerPlaces } from '../tools/vendor.mjs';

const root = join(import.meta.dirname, '..');

const RXP_STEELSNAP_LOCATION =
  '.line Thousand Needles,13.05,26.42,13.40,27.20,13.87,28.83,14.15,29.65,14.46,30.46,15.12,31.63,15.57,31.70,16.19,30.80,16.86,30.01,17.20,29.62,17.62,28.03,17.98,27.32,18.49,26.72,18.64,26.10,18.68,24.65,18.52,23.98,18.10,23.59,17.90,23.13,17.62,22.94,17.55,22.55,17.20,22.27,17.88,20.75,17.98,20.25,17.65,19.42,17.24,18.91,16.65,18.59,16.23,18.51,15.70,18.67,14.72,19.73,14.54,20.11,13.28,20.01,12.95,19.89,12.44,20.44,11.92,20.87,11.17,22.50,11.17,23.26,11.30,23.78,11.48,24.04,11.59,24.56,11.92,25.08,13.05,26.42;.mob Steelsnap';
const ZONES = new Map([
  ['Thousand Needles', 1441],
  ['Durotar', 1411],
]);

test('a danger list (RXPGuides dangerousMobs.lua) patrol line keeps its whole path, a pin its one point', async (t) => {
  const CASES = [
    {
      name: "Steelsnap's 41-point loop, its pin at the start",
      location: RXP_STEELSNAP_LOCATION,
      expect: (p) => [
        p.length,
        p[0].x,
        p[0].y,
        p[0].patrol,
        p[0].path.length,
        p[0].path[0],
        p[0].path[28],
        p[0].path[40],
      ],
      want: [1, 0.1305, 0.2642, true, 41, [0.1305, 0.2642], [0.1472, 0.1973], [0.1305, 0.2642]],
    },
    {
      name: 'a pin has no path',
      location: ".pin Thousand Needles,17.19,37.34;.mob Rok'Alim the Pounder",
      expect: (p) => [p.length, p[0].x, p[0].y, p[0].patrol, p[0].path],
      want: [1, 0.1719, 0.3734, undefined, undefined],
    },
    {
      name: 'a line in an unknown zone is unresolved',
      location: '.line Nowhere,1,2,3,4',
      expect: (p, u) => [p.length, u],
      want: [0, 1],
    },
  ];
  for (const c of CASES) {
    await t.test(c.name, () => {
      const { places, unresolved } = dangerPlaces(c.location, ZONES);
      assert.deepEqual(c.expect(places, unresolved), c.want);
    });
  }
});

const npc = (id, name, level, react, spawns, lines) => ({
  id,
  type: 'npc',
  fields: {
    name,
    level,
    minLevel: level,
    extra: { classification: 0, creatureType: 'Beast', lines, react },
    spawns,
  },
  sources: {},
  conflicts: [],
});
const RECORDS = [
  npc(4548, 'Steelsnap', 30, [-1, -1], [{ uiMapId: 1441, x: 14.6, y: 20 }], ['Hyena']),
  npc(4499, "Rok'Alim the Pounder", 30, [-1, -1], [], undefined),
  npc(4500, 'Twin Name', 20, [-1, -1], [{ uiMapId: 1411, x: 50, y: 50 }]),
  npc(4501, 'Twin Name', 40, [-1, -1], [{ uiMapId: 1441, x: 40, y: 40 }]),
  npc(4502, 'Lone Name', 25, [-1, -1], [{ uiMapId: 1441, x: 10, y: 10 }]),
];
const QUESTIE_WAYPOINTS_BY_AREA = {
  4548: {
    400: [
      [
        [17.68, 19.63],
        [17.04, 18.76],
        [16.17, 18.5],
      ],
    ],
  },
  4499: {
    400: [
      [
        [17.19, 37.34],
        [17.5, 38],
      ],
      [
        [20, 40],
        [21, 41],
      ],
    ],
    9999: [
      [
        [1, 1],
        [2, 2],
      ],
    ],
  },
};
const AREAS = new Map([
  [400, 1441],
  [14, 1411],
]);
const row = (name, path) => ({
  name,
  min: 1,
  max: 1,
  class: 'Normal',
  x: path[0][0],
  y: path[0][1],
  patrol: true,
  path,
});
const DANGERS = {
  Horde: {
    1441: [
      row('Steelsnap', [
        [0.1305, 0.2642],
        [0.134, 0.272],
      ]),
      row('Twin Name', [
        [0.4, 0.4],
        [0.41, 0.41],
      ]),
      { name: 'Pinned', min: 1, max: 1, class: 'Elite', x: 0.5, y: 0.5 },
    ],
  },
  Alliance: {
    1411: [
      row('Lone Name', [
        [0.1, 0.1],
        [0.12, 0.1],
      ]),
      row('Twin Name', [
        [0.5, 0.5],
        [0.52, 0.5],
      ]),
    ],
    1441: [
      row('Twin Name', [
        [0.4, 0.4],
        [0.41, 0.41],
      ]),
    ],
  },
};

test("patrols: QuestieDB waypoints per area's map, a danger list line only where QuestieDB has none for that mob there", () => {
  const patrols = patrolsFrom({
    waypoints: QUESTIE_WAYPOINTS_BY_AREA,
    areaToMap: AREAS,
    dangers: DANGERS,
    records: RECORDS,
  });
  const CASES = [
    [
      "Steelsnap: QuestieDB's path, the danger line for the same mob left out",
      4548,
      [
        {
          uiMapId: 1441,
          points: [
            [17.68, 19.63],
            [17.04, 18.76],
            [16.17, 18.5],
          ],
        },
      ],
    ],
    [
      "Rok'Alim: both QuestieDB paths on its area's map, the unmapped area dropped",
      4499,
      [
        {
          uiMapId: 1441,
          points: [
            [17.19, 37.34],
            [17.5, 38],
          ],
        },
        {
          uiMapId: 1441,
          points: [
            [20, 40],
            [21, 41],
          ],
        },
      ],
    ],
    [
      'a danger line goes to the namesake with a spawn on its map, once across factions',
      4501,
      [
        {
          uiMapId: 1441,
          points: [
            [40, 40],
            [41, 41],
          ],
        },
      ],
    ],
    [
      'and the other namesake gets the line on its own map',
      4500,
      [
        {
          uiMapId: 1411,
          points: [
            [50, 50],
            [52, 50],
          ],
        },
      ],
    ],
    [
      'a mob of a name no other has takes the line with no spawn on that map',
      4502,
      [
        {
          uiMapId: 1411,
          points: [
            [10, 10],
            [12, 10],
          ],
        },
      ],
    ],
  ];
  for (const [name, id, want] of CASES) assert.deepEqual(patrols.get(id), want, name);
  assert.deepEqual(
    [...patrols.keys()].sort(),
    [4499, 4500, 4501, 4502, 4548],
    'a pinned danger is no patrol',
  );
});

async function build(t, patrols) {
  const out = mkdtempSync(join(tmpdir(), 'tauracle-patrols-'));
  t.after(() => rmSync(out, { recursive: true, force: true }));
  const store = join(out, 'store');
  mkdirSync(store);
  writeFileSync(join(store, 'zone.jsonl'), '');
  writeFileSync(join(store, 'npc.jsonl'), RECORDS.map((r) => JSON.stringify(r)).join('\n'));
  await buildData({ storeDir: store, outRoot: out, patrols });
  const lua = await createEngine();
  t.after(() => lua.global.close());
  for (const f of ['Begin.lua', 'Mobs.lua'])
    await lua.doString(readFileSync(join(out, 'Tauracle_Data', f), 'utf8'));
  await lua.doString('__addon_ns = {}');
  for (const f of [
    'Core/Boot.lua',
    'Core/ClientApi/Base.lua',
    'Core/ClientApi/Frames.lua',
    'Sources/TauracleData/Adapter.lua',
  ]) {
    lua.global.set('__src', readFileSync(join(root, 'addon/Tauracle', f), 'utf8'));
    await lua.doString(`assert(load(__src, "@${f}"))("Tauracle", __addon_ns)`);
  }
  return lua;
}

const tenths = (list) =>
  (list ?? []).map((p) => ({
    npcId: p.npcId,
    points: p.points.map((q) => [Math.round(q.x * 1000), Math.round(q.y * 1000)]),
  }));

test('MobSource reads back each compiled patrol of a map at tenth-of-a-percent precision', async (t) => {
  const lua = await build(
    t,
    new Map([
      [
        4548,
        [
          {
            uiMapId: 1441,
            points: [
              [17.68, 19.63],
              [17.04, 18.76],
              [17.04, 18.76],
              [16.17, 18.5],
            ],
          },
        ],
      ],
      [
        4499,
        [
          {
            uiMapId: 1441,
            points: [
              [17.19, 37.34],
              [17.5, 38],
            ],
          },
          {
            uiMapId: 1441,
            points: [
              [0, 0],
              [100, 100],
            ],
          },
        ],
      ],
      [
        9,
        [
          {
            uiMapId: 1441,
            points: [
              [1, 1],
              [2, 2],
            ],
          },
        ],
      ],
    ]),
  );
  await lua.doString('__p, __none = __addon_ns.Mobs:Patrols(1441), __addon_ns.Mobs:Patrols(1413)');
  assert.deepEqual(
    tenths(await globalAsJson(lua, '__p')),
    [
      {
        npcId: 4499,
        points: [
          [172, 373],
          [175, 380],
        ],
      },
      {
        npcId: 4499,
        points: [
          [0, 0],
          [1000, 1000],
        ],
      },
      {
        npcId: 4548,
        points: [
          [177, 196],
          [170, 188],
          [162, 185],
        ],
      },
    ],
    'by npc id; a repeated point once; a mob not in the data (9) left out',
  );
  assert.equal(await globalAsJson(lua, '__none'), null);
  await lua.doString('__rok = __addon_ns.Mobs:Mob(4499)');
  assert.equal(
    (await globalAsJson(lua, '__rok')).name,
    "Rok'Alim the Pounder",
    'a hostile mob with a patrol and no spawn is kept',
  );
});

test('a packed path drops the points that lie within one tenth of a percent of its line, keeping every turn', () => {
  const CASES = [
    [
      "QuestieDB's interpolated points along one leg go",
      [
        [100, 100],
        [105, 105],
        [110, 110],
        [120, 120],
      ],
      [
        [100, 100],
        [120, 120],
      ],
    ],
    [
      'a point 1 off the line goes',
      [
        [0, 0],
        [5, 1],
        [10, 0],
      ],
      [
        [0, 0],
        [10, 0],
      ],
    ],
    [
      'a point 2 off the line stays',
      [
        [0, 0],
        [5, 2],
        [10, 0],
      ],
      [
        [0, 0],
        [5, 2],
        [10, 0],
      ],
    ],
    [
      'a square loop keeps its corners',
      [
        [0, 0],
        [10, 0],
        [10, 10],
        [0, 10],
        [0, 0],
      ],
      [
        [0, 0],
        [10, 0],
        [10, 10],
        [0, 10],
        [0, 0],
      ],
    ],
    [
      'two points stay as they are',
      [
        [0, 0],
        [1, 1],
      ],
      [
        [0, 0],
        [1, 1],
      ],
    ],
  ];
  for (const [name, points, want] of CASES) assert.deepEqual(simplify(points, 1), want, name);
});
