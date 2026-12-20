import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { buildData } from '../tools/data.mjs';
import { withStoreFlights } from '../tools/data/world.mjs';
import { extract as ellesmere } from '../tools/forever/extract/ellesmere.mjs';
import { extract as leatrix, flightRoutes } from '../tools/forever/extract/leatrix.mjs';
import { taxiNodes, writeSource } from '../tools/forever/extract/lib.mjs';
import { mergeFlights } from '../tools/forever/flights.mjs';
import { mergeEntity } from '../tools/forever/normalize.mjs';

const sandbox = (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-flights-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return dir;
};
const node = (id, name, flags, mapId = 0, paths = [{ id: 1, to: 2 }]) => ({
  id,
  fields: { name, extra: { mapId, flags, ...(paths ? { paths } : {}) } },
});
/** The client's Booty Bay rows: the old node 9 flies nowhere, 18 is the Horde's and 19 the Alliance's. */
const NODES = [
  node(2, 'Stormwind, Elwynn', 1025),
  node(9, 'Booty Bay, Stranglethorn', 1024, 0, null),
  node(18, 'Booty Bay, Stranglethorn', 1026),
  node(19, 'Booty Bay, Stranglethorn', 1025),
  node(21, 'Kargath, Badlands', 1026),
];
const withNodes = (t) => {
  const root = sandbox(t);
  writeSource(root, 'db2', { taxi: NODES });
  return root;
};
const FLIGHTS = (rows) =>
  `Leatrix = {\n\t[1415] = {\n${rows.map((r) => `\t\t${r}`).join('\n')}\n\t},\n}\n`;

test("a stop's name is the node its side flies to, not the first of that name", (t) => {
  const nodes = taxiNodes(withNodes(t));
  assert.equal(nodes.A(1415, 'Booty Bay'), 19);
  assert.equal(nodes.H(1415, 'Booty Bay'), 18);
  assert.equal(nodes.A(1415, 'Kargath'), null, "the Horde's");
  assert.equal(nodes.A(1414, 'Stormwind'), null, 'on the other continent');
  assert.throws(() => taxiNodes(sandbox(t)), { code: 'NO_TAXI' });
});

test("a flight keeps its usual route's time; a route through the other side's masters is skipped", (t) => {
  const { rows, skipped } = flightRoutes(
    FLIGHTS([
      '["0.10:0.20:0.30:0.40"] = 200, -- Stormwind, Booty Bay',
      '["0.10:0.20:0.50:0.60:0.30:0.40"] = 300, -- Stormwind, Stormwind, Booty Bay (long way)',
      '["0.30:0.40:0.70:0.80"] = 90, -- Booty Bay, Kargath',
      '["0.30:0.40:0.10:0.20"] = 205, -- Booty Bay, Stormwind',
    ]),
    taxiNodes(withNodes(t)).A,
  );
  assert.deepEqual(rows, [
    { from: 2, to: 19, seconds: 200, via: [] },
    { from: 19, to: 2, seconds: 205, via: [] },
  ]);
  assert.deepEqual(skipped, ['Booty Bay, Kargath']);
});

/** flightRoutes of [seconds, 'Stop, Stop'] rows, as { 'from>to': seconds }. */
const timesOf = (list) => {
  const stops = [...new Set(list.flatMap(([, names]) => names.split(', ')))];
  const { rows } = flightRoutes(
    FLIGHTS(
      list.map(
        ([seconds, names]) =>
          `["${names
            .split(', ')
            .map(() => '0.1:0.2')
            .join(':')}"] = ${seconds}, -- ${names}`,
      ),
    ),
    (_, name) => stops.indexOf(name),
  );
  return Object.fromEntries(rows.map((r) => [`${stops[r.from]}>${stops[r.to]}`, r.seconds]));
};

test('a first route slower than a flight that goes on past its end is a detour (Cenarion Hold to Tainted Foothills)', () => {
  const south = 'Cenarion Hold, Gadgetzan, Theramore';
  const listed = [
    [1323, `${south}, Nijel's Point, Auberdine, Talonbranch Glade, Everlook, Tainted Foothills`],
    [836, `${south}, Talrendis Point, Everlook, Tainted Foothills`],
    [873, `${south}, Talrendis Point, Everlook, Tainted Foothills, Summit of Eternity`],
  ];
  assert.equal(timesOf(listed)['Cenarion Hold>Tainted Foothills'], 836);
  assert.deepEqual(timesOf(listed.slice(0, 2)), {}, 'nothing settles it');
});

test('a slower first route stands where a flight goes on along it, and goes where none does (Thorium Point, Farholde Keep)', () => {
  const stormwind = [
    [257, 'Thorium Point, Ironforge, Stormwind'],
    [321, 'Thorium Point, Ironforge, Stormwind, Sentinel Hill'],
    [220, "Thorium Point, Morgan's Vigil, Stormwind"],
    [322, "Thorium Point, Morgan's Vigil, Stormwind, Darkshire"],
  ];
  assert.equal(timesOf(stormwind)['Thorium Point>Stormwind'], 257);
  const chillwind = [
    [736, 'Farholde Keep, Lakeshire, Stormwind, Ironforge, Chillwind Camp'],
    [457, 'Farholde Keep, Thelsamar, Refuge Pointe, Aerie Peak, Chillwind Camp'],
  ];
  assert.deepEqual(timesOf(chillwind), {});
  assert.deepEqual(
    timesOf(chillwind.toReversed()),
    { 'Farholde Keep>Chillwind Camp': 457 },
    'a first that is the quicker stands',
  );
});

test("both sides' flight files become seconds by taxi node; unreadable files fail, absent ones add nothing", async (t) => {
  const out = withNodes(t);
  const addons = sandbox(t);
  assert.deepEqual(await leatrix(addons, { out }), { build: null, byType: {} });
  const dir = join(addons, 'Leatrix_Plus');
  mkdirSync(dir);
  writeFileSync(join(dir, 'Leatrix_Plus.toc'), '## Version: 1.2\n');
  writeFileSync(
    join(dir, 'Leatrix_Plus_Flight_Horde.lua'),
    FLIGHTS(['["0.1:0.2:0.3:0.4"] = 301, -- Booty Bay, Kargath']),
  );
  writeFileSync(
    join(dir, 'Leatrix_Plus_Flight_Alliance.lua'),
    FLIGHTS(['["0.1:0.2:0.3:0.4"] = 205, -- Booty Bay, Stormwind']),
  );
  assert.deepEqual(await leatrix(addons, { out }), {
    build: '1.2',
    byType: {
      taxi: [
        { id: 18, fields: { extra: { flightSeconds: { H: { 21: 301 } } } } },
        { id: 19, fields: { extra: { flightSeconds: { A: { 2: 205 } } } } },
      ],
    },
  });
  writeFileSync(join(dir, 'Leatrix_Plus_Flight_Horde.lua'), 'Leatrix = {}\n');
  await assert.rejects(leatrix(addons, { out }), /no route/);
});

const MAP_TRAVEL_DATA_LUA = [
  'local _, module = ...',
  'function module.MapTravelData()',
  'return {',
  '  transports = { [1001] = { {10.5, 20, "boat", 1002, 35} } },',
  '  exits = { [1001] = { {1, 2, 1002} } },',
  '  instances = { [1002] = { {3, 4, 36, nil, "Deep Hole"}, {5, 6, 37} } },',
  '}',
  'end',
  '',
].join('\n');

test('flown lengths, docks, zone exits and dungeon doors are read by node and by map', async (t) => {
  const addons = sandbox(t);
  const dir = join(addons, 'EllesmereUIForeverEssentials');
  mkdirSync(dir);
  const guard =
    'if EUI_CLIENT_BLOCKED then return end\nif not (EllesmereUI and EllesmereUI.IS_FOREVER) then return end\n';
  writeFileSync(
    join(dir, 'EllesmereUIForeverEssentials_FlightTimerData.lua'),
    `${guard}EllesmereUI._FlightTimerRoutes = { [20019] = 7000, [190002] = 7100 }\n`,
  );
  writeFileSync(
    join(dir, 'EllesmereUIForeverEssentials_MapTravelData.lua'),
    `${guard}${MAP_TRAVEL_DATA_LUA}`,
  );
  const { byType } = await ellesmere(addons);
  assert.deepEqual(byType.taxi, [
    { id: 2, fields: { extra: { flownYards: { 19: 7000 } } } },
    { id: 19, fields: { extra: { flownYards: { 2: 7100 } } } },
  ]);
  assert.deepEqual(
    byType.travel.sort((a, b) => a.id - b.id),
    [
      {
        id: 1001,
        fields: {
          extra: {
            transports: [{ x: 10.5, y: 20, kind: 'boat', to: 1002, toArea: 35 }],
            exits: [{ x: 1, y: 2, to: 1002 }],
          },
        },
      },
      {
        id: 1002,
        fields: {
          extra: {
            entrances: [
              { x: 3, y: 4, instance: 36, name: 'Deep Hole' },
              { x: 5, y: 6, instance: 37 },
            ],
          },
        },
      },
    ],
  );
});

const times = (H) => ({ 'extra.flightSeconds': { H } });
const rank = (a, b) => ['rxp', 'leatrix'].indexOf(a) - ['rxp', 'leatrix'].indexOf(b);

test("the guide's time stands where two agree; a flight it lacks is filled and named as one source's", () => {
  const merged = mergeFlights(
    { rxp: times({ 25: 110 }), leatrix: times({ 25: 112, 40: 301 }) },
    rank,
  );
  assert.deepEqual(merged, {
    seconds: { H: { 25: 110, 40: 301 } },
    only: { leatrix: { H: [40] } },
    differ: {},
    from: ['rxp', 'leatrix'],
  });
  assert.equal(mergeFlights({ db2: { name: 'Nowhere' } }, rank), null);
});

test('where two times differ the flown length decides, and the source it proves wrong fills nothing from that master', () => {
  const sepulcher = {
    rxp: times({ 13: 95, 17: 212 }),
    leatrix: times({ 13: 74, 17: 145, 3273: 340 }),
    ellesmere: { 'extra.flownYards': { 13: 2893 } },
  };
  const merged = mergeFlights(sepulcher, rank);
  assert.deepEqual(
    merged.seconds,
    { H: { 13: 95, 17: 212 } },
    '2893 yards at 30.3 a second is 95 seconds',
  );
  assert.deepEqual(merged.only, {});
  assert.deepEqual(merged.differ.leatrix, { H: { 13: 74, 17: 145, 3273: 340 } });
  const swapped = { ...sepulcher, rxp: times({ 13: 74 }), leatrix: times({ 13: 95 }) };
  assert.equal(mergeFlights(swapped, rank).seconds.H[13], 95, 'the better ranked source can lose');
});

test("a master's store record merges its times flight by flight and names the lone ones", () => {
  const { record, unresolvedFields } = mergeEntity('taxi', 23, {
    db2: { name: 'Orgrimmar, Durotar' },
    rxp: { name: 'Orgrimmar, Durotar', extra: { flightSeconds: { H: { 25: 110 } } } },
    leatrix: { extra: { flightSeconds: { H: { 25: 111, 40: 301 } } } },
  });
  assert.deepEqual(record.fields.extra.flightSeconds, { H: { 25: 110, 40: 301 } });
  assert.equal(record.sources['extra.flightSeconds'], 'rxp+leatrix');
  assert.deepEqual(record.singleSource, { 'extra.flightSeconds': { leatrix: { H: [40] } } });
  assert.deepEqual([record.conflicts, unresolvedFields], [[], []]);
});

const GAP = {
  id: 12,
  type: 'taxi',
  fields: { name: 'Bravo', extra: { flightSeconds: { H: { 11: 97, 404: 5 } } } },
  singleSource: { 'extra.flightSeconds': { leatrix: { H: [11, 404] } } },
};

test("the addon's table takes the store's time for a flight the guide does not time, and no other", () => {
  const flights = {
    Horde: {
      'Camp Alpha, Zone One': { "Bravo's Rest, Zone Two": 95 },
      "Bravo's Rest, Zone Two": {},
    },
  };
  const masters = { Horde: { 11: 'Camp Alpha, Zone One', 12: "Bravo's Rest, Zone Two" } };
  const back = {
    ...GAP,
    id: 11,
    fields: { extra: { flightSeconds: { H: { 12: 300 } } } },
    singleSource: { 'extra.flightSeconds': { leatrix: { H: [12] } } },
  };
  assert.deepEqual(
    withStoreFlights(flights, masters, [GAP, back]),
    {
      flights: {
        Horde: {
          'Camp Alpha, Zone One': { "Bravo's Rest, Zone Two": 95 },
          "Bravo's Rest, Zone Two": { 'Camp Alpha, Zone One': 97 },
        },
      },
      filled: 1,
    },
    "node 404 is no master of the guide's",
  );
});

test("the data build fills the travel table from the store's taxi records", async (t) => {
  const out = sandbox(t);
  const store = join(out, 'store');
  mkdirSync(store);
  writeFileSync(join(store, 'zone.jsonl'), '');
  writeFileSync(join(store, 'taxi.jsonl'), `${JSON.stringify(GAP)}\n`);
  const addonsDir = join(out, 'AddOns');
  cpSync(join(import.meta.dirname, 'fixtures', 'vendor', 'AddOns'), addonsDir, { recursive: true });
  const { domains } = await buildData({ storeDir: store, outRoot: out, addonsDir });
  assert.equal(domains.travel.filled, 1);
  assert.match(
    readFileSync(join(out, 'Tauracle_Data', 'Travel.lua'), 'utf8'),
    /\["Camp Alpha, Zone One"\]=97/,
  );
});
