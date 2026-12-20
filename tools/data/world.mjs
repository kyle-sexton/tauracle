import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import {
  GATHER_ICONS,
  readGatherNodes,
  readGatherObjects,
  readRXPDangers,
  readRXPEmergency,
  rxpTravel,
} from '../vendor.mjs';
import { mobName } from '../forever/extract/rxp.mjs';
import { dangersToForever, installedFrames, share, withoutEraCopies } from '../forever/frames.mjs';
import { readJsonl } from '../forever/lib/jsonl.mjs';
import { repoRoot } from '../config.mjs';
import { HEADER, luaLiteral } from './literal.mjs';

const rxpForever = (addonsDir) => join(addonsDir, 'RXPGuides', 'DB', 'forever');
const rxpLicence = (addonsDir) => join(addonsDir, 'RXPGuides', 'LICENSE');

export async function readGather(addonsDir) {
  const src = join(addonsDir, 'GatherLite');
  if (!existsSync(join(src, 'scripts', 'nodes.lua'))) return null;
  const nodes = existsSync(join(src, 'plugins', 'database', 'data', 'forever.lua'))
    ? await readGatherNodes(src)
    : {};
  return { objects: await readGatherObjects(src), nodes, licences: [join(src, 'LICENSE')] };
}

/** The store's spawns of the `type` records `wanted` takes, by `keyOf` (id or name); empty without the store's file. */
async function storeSpawns(storeDir, type, keyOf, wanted) {
  const out = new Map();
  const path = storeDir && join(storeDir, `${type}.jsonl`);
  if (!path || !existsSync(path)) return out;
  for await (const r of readJsonl(path)) {
    const key = keyOf(r);
    if (wanted.has(key) && r.fields?.spawns)
      (out.get(key) ?? out.set(key, []).get(key)).push(...r.fields.spawns);
  }
  return out;
}

const pairs = (flat) =>
  Array.from({ length: flat.length / 2 }, (_, i) => [flat[2 * i], flat[2 * i + 1]]);

/** Gather nodes without those on a zone's Classic Era map that the store's `spawns` (object id -> points) give on the new one. */
export function nodesInForever(nodes, spawns, redrawn) {
  const onMap = (id, uiMapId, flat) => {
    if (!redrawn.has(uiMapId)) return flat;
    const points = pairs(flat).map(([x, y]) => ({ uiMapId, x: x * 100, y: y * 100 }));
    return withoutEraCopies(points, spawns.get(id) ?? [], redrawn).flatMap((p) => [
      share(p.x),
      share(p.y),
    ]);
  };
  return Object.fromEntries(
    Object.entries(nodes).map(([id, byMap]) => [
      id,
      Object.fromEntries(
        Object.entries(byMap).map(([m, flat]) => [m, onMap(Number(id), Number(m), flat)]),
      ),
    ]),
  );
}

export function compileGather({ objects = {}, nodes = {}, licences = [] }) {
  const kinds = [];
  const index = new Map();
  const ids = {};
  for (const id of Object.keys(objects).sort((a, b) => a - b)) {
    const o = objects[id];
    if (!o.icon.startsWith(GATHER_ICONS))
      throw new Error(`GatherLite object ${id} icon ${o.icon} is outside ${GATHER_ICONS}`);
    const object = { ...o, icon: o.icon.slice(GATHER_ICONS.length) };
    const key = JSON.stringify(object);
    if (!index.has(key)) index.set(key, kinds.push(object));
    ids[id] = index.get(key);
  }
  return { rows: Object.keys(ids), skipped: 0, objects: kinds, ids, nodes, licences };
}

export function renderGatherLua(_rows, { objects, ids, nodes }) {
  return [
    HEADER,
    '-- objects = each gatherable kind { kind, name, label, aliases?, minSkill?, levels?, icon under iconRoot }, ids[objectId] =',
    "-- its index in objects; nodes[objectId][uiMapId] = { x1, y1, x2, y2, ... } in 0-1 map units (GatherLite's Forever nodes).",
    'TauracleData.gather = {',
    `iconRoot=${luaLiteral(GATHER_ICONS)},`,
    `objects=${luaLiteral(objects)},`,
    `ids=${luaLiteral(ids)},`,
    'nodes={',
    ...Object.keys(nodes)
      .sort((a, b) => a - b)
      .map((id) => `[${id}]=${luaLiteral(nodes[id])},`),
    '},',
    '}',
    '',
  ].join('\n');
}

export async function readTravel(addonsDir) {
  const dir = rxpForever(addonsDir);
  if (!['flightData.lua', 'SpiritHealerDB.lua'].every((f) => existsSync(join(dir, f)))) return null;
  const { flights, zones, healers, masters } = await rxpTravel(dir);
  return { flights, zones, healers, masters, licences: [rxpLicence(addonsDir)] };
}

const SIDES = { A: 'Alliance', H: 'Horde' };

/**
 * `flights` with the store's time for each flight between two masters the guide knows and does not time, from the taxi
 * records' singleSource (tools/forever/flights.mjs): { flights, filled }.
 */
export function withStoreFlights(flights, masters, taxi) {
  const out = structuredClone(flights);
  let filled = 0;
  for (const { id, fields, singleSource } of taxi) {
    for (const bySide of Object.values(singleSource?.['extra.flightSeconds'] ?? {})) {
      for (const [side, stops] of Object.entries(bySide)) {
        const names = masters[SIDES[side]] ?? {};
        for (const to of names[id] ? stops : []) {
          const times = out[SIDES[side]][names[id]];
          if (!names[to] || times[names[to]]) continue;
          times[names[to]] = fields.extra.flightSeconds[side][to];
          filled += 1;
        }
      }
    }
  }
  return { flights: out, filled };
}

/** Each side's named flight masters at their taxi node: faction -> taxi name -> { x, y, inst (world yards), links: the taxi names flown to without a stop }. */
export function taxiPlaces(masters, taxi) {
  const nodes = new Map(
    taxi.filter((t) => t.fields?.extra?.position).map(({ id, fields }) => [id, fields.extra]),
  );
  const place = (extra, names) => ({
    x: extra.position.y,
    y: extra.position.x,
    inst: extra.mapId,
    links: (extra.paths ?? []).map((p) => names[p.to]).filter(Boolean),
  });
  return Object.fromEntries(
    Object.entries(masters).map(([faction, names]) => [
      faction,
      Object.fromEntries(
        Object.entries(names)
          .filter(([id]) => nodes.has(Number(id)))
          .map(([id, name]) => [name, place(nodes.get(Number(id)), names)]),
      ),
    ]),
  );
}

/** Judgment, in yards: the two zones' marks of one road lie this near; marks at one spot are one mark copied to both. */
const ROAD_YARDS = 600;
const COPIED_YARDS = 1;

/** The roads both zones of a pair mark (the store's travel records, `frames` the client's maps): [{ a, b, uiMapId, x, y }], map percent. */
export function roads(records, frames) {
  const marks = new Map(
    records.flatMap((r) => (r.fields.extra.exits ?? []).map((e) => [`${r.id}:${e.to}`, e])),
  );
  return [...marks].flatMap(([key, e]) => {
    const [a, b] = key.split(':').map(Number);
    const back = a < b && marks.get(`${b}:${a}`);
    const from = back && frames?.toWorld(a, e.x / 100, e.y / 100),
      to = back && frames?.toWorld(b, back.x / 100, back.y / 100);
    if (!from || !to || from.inst !== to.inst) return [];
    const apart = Math.hypot(from.x - to.x, from.y - to.y);
    return apart <= ROAD_YARDS && apart > COPIED_YARDS
      ? [{ a, b, uiMapId: a, x: e.x, y: e.y }]
      : [];
  });
}

/** Boats a second source bears out, by their two maps: Shipping and Handling (95296), given on Powderfuse Port's docks, sends the player on "the next ship" to Steamwheedle Port. */
const BOATS = [[1446, 2548]];

/** The two ends of each of BOATS the store's travel records hold, named by area (`areaNames`): [{ kind, name, to, uiMapId, x, y }], map percent. */
export function boats(records, areaNames) {
  const byMap = new Map(records.map((r) => [r.id, r.fields.extra.transports ?? []]));
  return BOATS.flatMap((pair) => {
    const [out, back] = [pair, pair.toReversed()].map(([from, to]) =>
      byMap.get(from)?.find((t) => t.to === to),
    );
    if (!out || !back) return [];
    const [here, there] = [areaNames.get(back.toArea), areaNames.get(out.toArea)];
    return [
      { kind: out.kind, name: here, to: there, uiMapId: pair[0], x: out.x, y: out.y },
      { kind: back.kind, name: there, to: here, uiMapId: pair[1], x: back.x, y: back.y },
    ];
  });
}

async function buildTravel({ addonsDir, storeDir, zoneRows = [] }) {
  const input = addonsDir && (await readTravel(addonsDir));
  if (!input) return null;
  const path = join(storeDir, 'taxi.jsonl');
  const taxi = existsSync(path) ? await Array.fromAsync(readJsonl(path)) : [];
  const ways = existsSync(join(storeDir, 'travel.jsonl'))
    ? await Array.fromAsync(readJsonl(join(storeDir, 'travel.jsonl')))
    : [];
  const { flights, filled } = withStoreFlights(input.flights, input.masters, taxi);
  return {
    ...compileTravel({
      ...input,
      flights,
      places: taxiPlaces(input.masters, taxi),
      roads: ways.length ? roads(ways, installedFrames()) : [],
      boats: boats(ways, new Map(zoneRows.map((r) => [r[0], r[5]]))),
    }),
    filled,
  };
}

export function compileTravel({
  flights = {},
  zones = {},
  healers = {},
  places = {},
  roads = [],
  boats = [],
  licences = [],
}) {
  const rows = Object.entries(flights).flatMap(([faction, from]) =>
    Object.keys(from).map((name) => `${faction}:${name}`),
  );
  return { rows, skipped: 0, travel: { flights, zones, healers, places, roads, boats }, licences };
}

export function renderTravelLua(_rows, { travel }) {
  return [
    HEADER,
    "-- flights[faction][from][to] = seconds between two flight masters by taxi name; zones[faction][uiMapId] = the zone's",
    "-- flight master; healers[instance] = { { x, y, name } } spirit healers in world yards (RestedXP's Forever travel data;",
    "-- a flight it does not time has the store's time, from one source alone); places[faction][taxi name] = { x, y, inst, links }, the",
    "-- client's own taxi node in world yards; roads = { { a, b, uiMapId, x, y } } zone crossings and boats = { { kind, name, to,",
    '-- uiMapId, x, y } } docks, in map percent.',
    `TauracleData.travel = ${luaLiteral(travel)}`,
    '',
  ].join('\n');
}

const QUESTIE_ZONES = ['QuestieDB', 'support', 'Forever', 'Zones', 'areaIdToUiMapId.lua'];

export async function readSurvival(addonsDir) {
  if (
    !existsSync(join(rxpForever(addonsDir), 'dangerousMobs.lua')) ||
    !existsSync(join(addonsDir, ...QUESTIE_ZONES))
  )
    return null;
  const emergency = await readRXPEmergency(addonsDir);
  if (!emergency) return null;
  const { dangers } = await readRXPDangers(addonsDir);
  return { emergency, dangers, licences: [rxpLicence(addonsDir)] };
}

async function dangersOnMaps(dangers, storeDir, redrawn) {
  const rows = Object.values(dangers).flatMap((byMap) =>
    Object.entries(byMap)
      .filter(([id]) => redrawn.has(Number(id)))
      .flatMap(([, list]) => list),
  );
  if (!rows.length) return dangers;
  const spawns = await storeSpawns(
    storeDir,
    'npc',
    (r) => r.fields?.name,
    new Set(rows.map((r) => mobName(r.name))),
  );
  return dangersToForever(dangers, (name) => spawns.get(mobName(name)), redrawn);
}

const MOB_FIELDS = ['name', 'min', 'max', 'class', 'move', 'notes'];

export function compileSurvival({
  emergency = { items: {}, spells: {} },
  dangers = {},
  licences = [],
}) {
  const mobs = [];
  const index = new Map();
  const places = {};
  const rows = [];
  for (const faction of Object.keys(dangers).sort()) {
    for (const uiMapId of Object.keys(dangers[faction]).sort((a, b) => a - b)) {
      places[faction] ??= {};
      places[faction][uiMapId] = dangers[faction][uiMapId].map((row) => {
        const mob = MOB_FIELDS.map((f) => row[f] ?? false);
        const key = JSON.stringify(mob);
        if (!index.has(key)) index.set(key, mobs.push(mob));
        rows.push(row);
        const place = [index.get(key), row.x, row.y];
        if (row.patrol || row.path) place.push(row.patrol ? 1 : 0);
        if (row.path) place.push(row.path);
        return place;
      });
    }
  }
  return { rows, skipped: 0, emergency, mobs, places, licences };
}

export function renderSurvivalLua(_rows, { emergency, mobs, places }) {
  return [
    HEADER,
    '-- emergency = { items = { [itemId] = label }, spells = { [race, class or professions] = { [spellId] = label } } };',
    `-- mobs = { { ${MOB_FIELDS.join(', ')} } } (false where RestedXP gives none); dangers[faction][uiMapId] = { { mob index, x, y,`,
    "-- patrol (1 or 0)?, path? } } in 0-1 map units (RestedXP's Forever dangerous mobs).",
    'TauracleData.survival = {',
    `emergency=${luaLiteral(emergency)},`,
    `mobs=${luaLiteral(mobs)},`,
    `dangers=${luaLiteral(places)},`,
    '}',
    '',
  ].join('\n');
}

async function buildGather({ addonsDir, storeDir, redrawn = new Map() }) {
  const input = addonsDir && (await readGather(addonsDir));
  if (!input) return null;
  const spawns = redrawn.size
    ? await storeSpawns(
        storeDir,
        'object',
        (r) => r.id,
        new Set(Object.keys(input.nodes).map(Number)),
      )
    : new Map();
  return compileGather({ ...input, nodes: nodesInForever(input.nodes, spawns, redrawn) });
}

/** The mobs data/overrides/mobs.json lists as walking about a ground (`wanders`), as danger rows on every faction's list. */
function withWanderers(dangers, path = join(repoRoot, 'data', 'overrides', 'mobs.json')) {
  const { wanders } = JSON.parse(readFileSync(path, 'utf8'));
  return Object.fromEntries(
    Object.entries(dangers).map(([faction, byMap]) => {
      const out = { ...byMap };
      for (const { uiMapId, row, path: walk } of wanders) {
        const points = walk.map(([x, y]) => [share(x), share(y)]);
        out[uiMapId] = [
          ...(out[uiMapId] ?? []),
          { ...row, x: points[0][0], y: points[0][1], patrol: true, path: points },
        ];
      }
      return [faction, out];
    }),
  );
}

async function buildSurvival({ addonsDir, storeDir, redrawn = new Map() }) {
  const input = addonsDir && (await readSurvival(addonsDir));
  return input
    ? compileSurvival({
        ...input,
        dangers: withWanderers(await dangersOnMaps(input.dangers, storeDir, redrawn)),
      })
    : null;
}

export const gather = {
  name: 'gather',
  file: 'Gather.lua',
  build: buildGather,
  render: renderGatherLua,
};
export const travel = {
  name: 'travel',
  file: 'Travel.lua',
  build: buildTravel,
  render: renderTravelLua,
};
export const survival = {
  name: 'survival',
  file: 'Survival.lua',
  build: buildSurvival,
  render: renderSurvivalLua,
};
