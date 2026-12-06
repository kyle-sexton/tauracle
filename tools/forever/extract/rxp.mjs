import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { readGlobals } from '../../lua.mjs';
import { loadQuestieDB } from '../../questie.mjs';
import { readRXPDangers, readRXPStatWeights, readRXPTrainerList, tableLiteral } from '../../vendor.mjs';
import { luaList, spotOf } from './lib.mjs';

export const SOURCE = 'rxp';

const FACTIONS = { Alliance: 'A', Horde: 'H' };

/**
 * RXPGuides' flight table (FPDB: { <faction>: { <nodeId>: { name, <toNodeId>: seconds } } }, node ids are TaxiNodes ids)
 * as taxi records: name and extra.flightSeconds { <toNodeId>: seconds } per faction letter.
 */
export function taxiRecords(fpdb) {
  const byId = new Map();
  for (const [faction, nodes] of Object.entries(fpdb ?? {})) {
    const side = FACTIONS[faction] ?? faction;
    for (const [id, node] of Object.entries(nodes ?? {})) {
      if (!/^\d+$/.test(id) || !node || typeof node !== 'object') continue;
      const r = byId.get(Number(id)) ?? { id: Number(id), fields: { extra: { flightSeconds: {} } } };
      if (typeof node.name === 'string' && !r.fields.name) r.fields.name = node.name;
      const times = Object.fromEntries(Object.entries(node).filter(([to, s]) => /^\d+$/.test(to) && typeof s === 'number').map(([to, s]) => [to, s]));
      if (Object.keys(times).length) r.fields.extra.flightSeconds[side] = times;
      byId.set(r.id, r);
    }
  }
  return [...byId.values()];
}

/**
 * RXPGuides' trainer list ({ <CLASS>: { <level>: [spellId] } }) and emergency spells ({ <race or professions>:
 * { <spellId>: label } }) as spell records: level (the lowest listed), extra.trainerClasses, extra.emergency.
 */
export function spellRecords(trainerList, emergencySpells) {
  const byId = new Map();
  const at = (id) => { if (!byId.has(id)) byId.set(id, { id, fields: { extra: {} } }); return byId.get(id).fields; };
  for (const [token, levels] of Object.entries(trainerList ?? {})) {
    for (const [level, list] of Object.entries(levels ?? {})) {
      for (const id of luaList(list)) {
        const f = at(id);
        if (!(f.level <= Number(level))) f.level = Number(level);
        f.extra.trainerClasses = [...new Set([...(f.extra.trainerClasses ?? []), token])].sort();
      }
    }
  }
  for (const [who, spells] of Object.entries(emergencySpells ?? {})) {
    for (const [id, label] of Object.entries(spells ?? {})) {
      if (!/^\d+$/.test(id)) continue;
      const f = at(Number(id));
      f.extra.emergency = { label, for: [...new Set([...(f.extra.emergency?.for ?? []), who])].sort() };
    }
  }
  return [...byId.values()];
}

/** RXPGuides' emergency items ({ <itemId>: label }) as item records with extra.emergency. */
export const itemRecords = (emergencyItems) => Object.entries(emergencyItems ?? {}).filter(([id]) => /^\d+$/.test(id))
  .map(([id, label]) => ({ id: Number(id), fields: { extra: { emergency: label } } }));

/** ChrClasses ids by class token (Pawn's ClassicHawsJon.lua numbers its scales by the same ids). */
const CLASS_IDS = Object.freeze({ WARRIOR: 1, PALADIN: 2, HUNTER: 3, ROGUE: 4, PRIEST: 5, SHAMAN: 7, MAGE: 8, WARLOCK: 9, DRUID: 11 });

/**
 * RXPGuides' stat weight sets (vendor.mjs readRXPStatWeights) as scale records, one per class, spec and level band:
 * id classId * 10000 + spec * 100 + minLevel (spec the 0-based place of the set's spec name among its class's, sorted),
 * clear of Pawn's classId * 100 + spec; classes (the class bitmask); extra { classId, spec, kind, title, minLevel,
 * maxLevel, weights }. A set of an unknown class is dropped.
 */
export function weightRecords(sets) {
  const specs = {};
  for (const s of sets) (specs[s.class] ??= new Set()).add(s.spec ?? '');
  return sets.filter((s) => CLASS_IDS[s.class]).map((s) => {
    const classId = CLASS_IDS[s.class];
    const spec = [...specs[s.class]].sort().indexOf(s.spec ?? '');
    return {
      id: classId * 10000 + spec * 100 + s.min,
      fields: { classes: 2 ** (classId - 1), extra: { classId, spec: s.spec, kind: s.kind, title: s.title, minLevel: s.min, maxLevel: s.max, weights: s.weights } },
    };
  });
}

/** A dangerous mob's name as an NPC name: without a trailing <title> and outer spaces. */
export const mobName = (name) => name.replace(/\s*<[^>]*>\s*$/, '').trim();

/**
 * RXPGuides' dangerous mobs (vendor.mjs readRXPDangers: faction -> uiMapId -> rows, by mob name) as npc records by the
 * ids `idsByName` gives each mobName (every NPC of that exact name): extra.danger [{ faction: A|H, minLevel, maxLevel,
 * class, move?, notes?, places: [{ uiMapId, x, y, patrol? }] }], places in map percent. Returns { records, unresolved }
 * (the names no NPC has).
 */
export function dangerRecords(dangers, idsByName) {
  const byId = new Map();
  const unresolved = new Set();
  for (const [faction, byMap] of Object.entries(dangers ?? {})) {
    for (const [uiMapId, rows] of Object.entries(byMap)) {
      for (const row of rows) {
        const ids = idsByName.get(mobName(row.name));
        if (!ids?.length) { unresolved.add(mobName(row.name)); continue; }
        const place = { ...spotOf(Number(uiMapId), row.x, row.y), ...(row.patrol ? { patrol: true } : {}) };
        for (const id of ids) {
          const list = (byId.get(id) ?? byId.set(id, { id, fields: { extra: { danger: [] } } }).get(id)).fields.extra.danger;
          const entry = { faction: FACTIONS[faction] ?? faction, minLevel: row.min, maxLevel: row.max, class: row.class, move: row.move, notes: row.notes };
          const key = JSON.stringify(entry);
          let found = list.find((e) => JSON.stringify({ ...e, places: undefined }) === key);
          if (!found) list.push(found = { ...entry, places: [] });
          found.places.push(place);
        }
      }
    }
  }
  return { records: [...byId.values()], unresolved: [...unresolved].sort() };
}

/** name -> NPC ids for each of `names`, from QuestieDB loaded headlessly (LibQuestieDB.Npc.IdsByName). */
export async function npcIdsByName(addonsDir, names) {
  const { lua } = await loadQuestieDB(addonsDir);
  try {
    await lua.doString('__idsOf = function(name) return table.concat(LibQuestieDB.Npc.IdsByName(name) or {}, ",") end');
    const idsOf = lua.global.get('__idsOf');
    return new Map(names.map((name) => [name, String(idsOf(name)).split(',').filter(Boolean).map(Number)]));
  } finally {
    lua.global.close();
  }
}

const HEADER = /^local\s+\w+\s*,\s*addon\s*=\s*\.\.\.\s*$/m;

/** { build, byType } for RXPGuides' Forever data under the AddOns folder; a missing file adds nothing. */
export async function extract(addonsDir) {
  const root = join(addonsDir, 'RXPGuides');
  const dir = join(root, 'DB', 'forever');
  if (!existsSync(dir)) return { build: null, byType: {} };
  const toc = join(root, 'RXPGuides.toc');
  const build = existsSync(toc) ? /^## Version:\s*(\S+)/m.exec(readFileSync(toc, 'utf8'))?.[1] ?? null : null;
  const byType = {};
  const flights = join(dir, 'flightData.lua');
  if (existsSync(flights)) {
    const body = readFileSync(flights, 'utf8').replace(/^﻿/, '');
    if (!HEADER.test(body)) throw new Error('RXPGuides flightData.lua no longer starts with `local _, addon = ...`; update tools/forever/extract/rxp.mjs');
    const { __fp } = await readGlobals(`__rxp = { game = "FOREVER" }\ndo\n${body.replace(HEADER, 'local _, addon = nil, __rxp')}\nend\n__fp = __rxp.FPDB`, ['__fp']);
    byType.taxi = taxiRecords(__fp);
  }
  const db = existsSync(join(dir, 'db.lua')) ? readFileSync(join(dir, 'db.lua'), 'utf8') : '';
  const literal = (name) => tableLiteral(db, name);
  const items = literal('addon.emergencyItems');
  const spells = literal('addon.emergencySpells');
  const { __items, __spells } = await readGlobals(`__items = ${items ?? '{}'}\n__spells = ${spells ?? '{}'}`, ['__items', '__spells']);
  byType.spell = spellRecords(await readRXPTrainerList(root), __spells);
  byType.item = itemRecords(__items);
  if (existsSync(join(dir, 'StatWeights.lua'))) byType.scale = weightRecords(await readRXPStatWeights(root));
  if (existsSync(join(dir, 'dangerousMobs.lua')) && existsSync(join(addonsDir, 'QuestieDB'))) {
    const { dangers } = await readRXPDangers(addonsDir);
    const names = [...new Set(Object.values(dangers).flatMap((byMap) => Object.values(byMap).flat().map((r) => mobName(r.name))))].sort();
    byType.npc = dangerRecords(dangers, await npcIdsByName(addonsDir, names)).records;
  }
  return { build, byType };
}
