import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { readGlobals } from '../../lua.mjs';
import { readRXPTrainerList, tableLiteral } from '../../vendor.mjs';
import { luaList } from './lib.mjs';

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
  return { build, byType };
}
