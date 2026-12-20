import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { readGlobals } from '../../lua.mjs';
import { tocMetadata } from './lib.mjs';

export const SOURCE = 'spoken';

/** PlayableRaceBit masks of each side's races (a race's bit, Skyborne's 32 and 33). */
const SIDES = Object.freeze({ A: 0x4dn | (1n << 32n), H: 0xb2n | (1n << 33n) });

/** A, H or AH for a race mask; undefined for one that names no playable race. */
export function sideOfRaces(mask) {
  const races = BigInt(mask);
  return ['A', 'H'].filter((side) => races & SIDES[side]).join('') || undefined;
}

/** Spoken_Quests' compendium ({ <questId>: { title, zones, races, classes, prev, ender, enderObject } }) as quest records: name, faction, classes, ends, extra.previous. */
export const questRecords = (quests) =>
  Object.entries(quests ?? {})
    .filter(([id]) => /^\d+$/.test(id))
    .map(([id, q]) => ({
      id: Number(id),
      fields: {
        name: q['1'],
        faction: q.races ? sideOfRaces(q.races) : undefined,
        classes: q.classes || undefined,
        ends: q.ender
          ? [{ kind: 'npc', id: q.ender }]
          : q.enderObject
            ? [{ kind: 'object', id: q.enderObject }]
            : undefined,
        extra: { previous: q.prev },
      },
    }));

/** { build, byType } for Spoken_Quests under the AddOns folder; a missing addon adds nothing. */
export async function extract(addonsDir) {
  const root = join(addonsDir, 'Spoken_Quests');
  const file = join(root, 'Data', 'Compendium.lua');
  if (!existsSync(file)) return { build: null, byType: {} };
  const toc = ['Spoken_Quests.toc', 'Spoken_Quests_Camelot.toc']
    .map((f) => join(root, f))
    .find((f) => existsSync(f));
  const build = toc ? (tocMetadata(readFileSync(toc, 'utf8')).get('Version') ?? null) : null;
  const { SpokenQuestsCompendium: book } = await readGlobals(readFileSync(file, 'utf8'), [
    'SpokenQuestsCompendium',
  ]);
  if (!book?.quests)
    throw Object.assign(
      new Error(
        'Spoken_Quests Data/Compendium.lua holds no quests table; update tools/forever/extract/spoken.mjs',
      ),
      { code: 'SPOKEN_SHAPE' },
    );
  return { build, byType: { quest: questRecords(book.quests) } };
}
