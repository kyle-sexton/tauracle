import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { GATHER_ICONS, readGatherNodes, readGatherObjects, readRXPDangers, readRXPEmergency, rxpTravel } from '../vendor.mjs';
import { HEADER, luaLiteral } from './literal.mjs';

const rxpForever = (addonsDir) => join(addonsDir, 'RXPGuides', 'DB', 'forever');
const rxpLicence = (addonsDir) => join(addonsDir, 'RXPGuides', 'LICENSE');

export async function readGather(addonsDir) {
  const src = join(addonsDir, 'GatherLite');
  if (!existsSync(join(src, 'scripts', 'nodes.lua'))) return null;
  const nodes = existsSync(join(src, 'plugins', 'database', 'data', 'forever.lua')) ? await readGatherNodes(src) : {};
  return { objects: await readGatherObjects(src), nodes, licences: [join(src, 'LICENSE')] };
}

export function compileGather({ objects = {}, nodes = {}, licences = [] }) {
  const kinds = [];
  const index = new Map();
  const ids = {};
  for (const id of Object.keys(objects).sort((a, b) => a - b)) {
    const o = objects[id];
    if (!o.icon.startsWith(GATHER_ICONS)) throw new Error(`GatherLite object ${id} icon ${o.icon} is outside ${GATHER_ICONS}`);
    const object = { ...o, icon: o.icon.slice(GATHER_ICONS.length) };
    const key = JSON.stringify(object);
    if (!index.has(key)) index.set(key, kinds.push(object));
    ids[id] = index.get(key);
  }
  return { rows: Object.keys(ids), skipped: 0, objects: kinds, ids, nodes, licences };
}

export function renderGatherLua(rows, { objects, ids, nodes }) {
  return [
    HEADER,
    '-- objects = each gatherable kind { kind, name, label, aliases?, minSkill?, levels?, icon under iconRoot }, ids[objectId] =',
    '-- its index in objects; nodes[objectId][uiMapId] = { x1, y1, x2, y2, ... } in 0-1 map units (GatherLite\'s Forever nodes).',
    'TauracleData.gather = {',
    `iconRoot=${luaLiteral(GATHER_ICONS)},`,
    `objects=${luaLiteral(objects)},`,
    `ids=${luaLiteral(ids)},`,
    'nodes={',
    ...Object.keys(nodes).sort((a, b) => a - b).map((id) => `[${id}]=${luaLiteral(nodes[id])},`),
    '},',
    '}',
    '',
  ].join('\n');
}

export async function readTravel(addonsDir) {
  const dir = rxpForever(addonsDir);
  if (!['flightData.lua', 'SpiritHealerDB.lua'].every((f) => existsSync(join(dir, f)))) return null;
  const { flights, zones, healers } = await rxpTravel(dir);
  return { flights, zones, healers, licences: [rxpLicence(addonsDir)] };
}

export function compileTravel({ flights = {}, zones = {}, healers = {}, licences = [] }) {
  const rows = Object.entries(flights).flatMap(([faction, from]) => Object.keys(from).map((name) => `${faction}:${name}`));
  return { rows, skipped: 0, travel: { flights, zones, healers }, licences };
}

export function renderTravelLua(rows, { travel }) {
  return [
    HEADER,
    '-- flights[faction][from][to] = seconds between two flight masters by taxi name; zones[faction][uiMapId] = the zone\'s',
    '-- flight master; healers[instance] = { { x, y, name } } spirit healers in world yards (RestedXP\'s Forever travel data).',
    `TauracleData.travel = ${luaLiteral(travel)}`,
    '',
  ].join('\n');
}

const QUESTIE_ZONES = ['QuestieDB', 'support', 'Forever', 'Zones', 'areaIdToUiMapId.lua'];

export async function readSurvival(addonsDir) {
  if (!existsSync(join(rxpForever(addonsDir), 'dangerousMobs.lua')) || !existsSync(join(addonsDir, ...QUESTIE_ZONES))) return null;
  const emergency = await readRXPEmergency(addonsDir);
  if (!emergency) return null;
  const { dangers } = await readRXPDangers(addonsDir);
  return { emergency, dangers, licences: [rxpLicence(addonsDir)] };
}

const MOB_FIELDS = ['name', 'min', 'max', 'class', 'move', 'notes'];

export function compileSurvival({ emergency = { items: {}, spells: {} }, dangers = {}, licences = [] }) {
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

export function renderSurvivalLua(rows, { emergency, mobs, places }) {
  return [
    HEADER,
    '-- emergency = { items = { [itemId] = label }, spells = { [race, class or professions] = { [spellId] = label } } };',
    `-- mobs = { { ${MOB_FIELDS.join(', ')} } } (false where RestedXP gives none); dangers[faction][uiMapId] = { { mob index, x, y,`,
    '-- patrol (1 or 0)?, path? } } in 0-1 map units (RestedXP\'s Forever dangerous mobs).',
    'TauracleData.survival = {',
    `emergency=${luaLiteral(emergency)},`,
    `mobs=${luaLiteral(mobs)},`,
    `dangers=${luaLiteral(places)},`,
    '}',
    '',
  ].join('\n');
}

export const gather = { name: 'gather', file: 'Gather.lua', build: async ({ addonsDir }) => { const input = addonsDir && await readGather(addonsDir); return input ? compileGather(input) : null; }, render: renderGatherLua };
export const travel = { name: 'travel', file: 'Travel.lua', build: async ({ addonsDir }) => { const input = addonsDir && await readTravel(addonsDir); return input ? compileTravel(input) : null; }, render: renderTravelLua };
export const survival = { name: 'survival', file: 'Survival.lua', build: async ({ addonsDir }) => { const input = addonsDir && await readSurvival(addonsDir); return input ? compileSurvival(input) : null; }, render: renderSurvivalLua };
