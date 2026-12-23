import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { readPawnScales, readRXPStatWeights } from '../vendor.mjs';
import { HEADER, luaLiteral } from './literal.mjs';

export async function readGear(addonsDir) {
  const rxp = join(addonsDir, 'RXPGuides');
  const pawn = existsSync(join(addonsDir, 'Pawn', 'ClassicHawsJon.lua'))
    ? await readPawnScales(addonsDir)
    : [];
  const leveling = existsSync(join(rxp, 'DB', 'forever', 'StatWeights.lua'))
    ? await readRXPStatWeights(rxp)
    : [];
  if (!pawn.length && !leveling.length) return null;
  return { pawn, leveling, licenses: leveling.length ? [join(rxp, 'LICENSE')] : [] };
}

export function compileGear({ pawn = [], leveling = [], licenses = [] }) {
  const byClass = {};
  for (const s of pawn) {
    byClass[s.class] ??= {};
    byClass[s.class][s.spec] = s.weights;
  }
  return { rows: [...pawn, ...leveling], skipped: 0, pawn: byClass, leveling, licenses };
}

export function renderGearLua(_rows, { pawn, leveling }) {
  return [
    HEADER,
    '-- pawn[classId][spec] = the stat weights Pawn applies on Forever (ClassicHawsJon.lua over its templates);',
    "-- leveling = RestedXP's level-banded weight sets { class, kind, min, max, title, spec?, weights }.",
    'TauracleData.gear = {',
    `pawn=${luaLiteral(pawn)},`,
    `leveling=${luaLiteral(leveling)},`,
    '}',
    '',
  ].join('\n');
}

export const gear = {
  name: 'gear',
  file: 'Gear.lua',
  build: async ({ addonsDir }) => {
    const input = addonsDir && (await readGear(addonsDir));
    return input ? compileGear(input) : null;
  },
  render: renderGearLua,
};
