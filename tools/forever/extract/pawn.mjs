import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { readPawnScales } from '../../vendor.mjs';

export const SOURCE = 'pawn';

/** The scale record id of a class and spec (Pawn numbers specs 1 to 4 within a class). */
export const scaleId = (classId, spec) => classId * 100 + spec;

/** Pawn's scales ([{ class, spec, weights }]) as scale records: classes (the class bitmask), extra { classId, spec, weights }. */
export const scaleRecords = (scales) =>
  scales.map((s) => ({
    id: scaleId(s.class, s.spec),
    fields: {
      classes: 2 ** (s.class - 1),
      extra: { classId: s.class, spec: s.spec, weights: s.weights },
    },
  }));

/** { build, byType } for Pawn under the AddOns folder; a missing addon adds nothing. */
export async function extract(addonsDir) {
  const root = join(addonsDir, 'Pawn');
  if (!existsSync(join(root, 'ClassicHawsJon.lua'))) return { build: null, byType: {} };
  const toc = join(root, 'Pawn.toc');
  const build = existsSync(toc)
    ? (/^## Version:\s*(\S+)/m.exec(readFileSync(toc, 'utf8'))?.[1] ?? null)
    : null;
  return { build, byType: { scale: scaleRecords(await readPawnScales(addonsDir)) } };
}
