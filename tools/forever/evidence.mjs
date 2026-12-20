import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { foreverRoot } from './build.mjs';
import { recordsIn } from './lib/jsonl.mjs';

const keyOf = (kind, id) => `${kind}:${id}`;
/** The sources whose NPC and object places are on the Forever client's maps. */
const PLACED = ['questie', 'foreverdb', 'eglink', 'saves'];
const SEEN = new Set(['eglink', 'saves']);
const placedLine = (line) => line.includes('"uiMapId"');
const ENDS = { start: 'startAt', end: 'endAt' };

/** [{ source, kind, id, points }]: where the sources on the new maps place each NPC and object under `outDir`, in map percent. */
export const placedBySources = (outDir, log) =>
  PLACED.flatMap((source) =>
    ['npc', 'object'].flatMap((kind) =>
      recordsIn(join(outDir, source, `${kind}.jsonl`), { wanted: placedLine, log }).map(
        ({ id, fields }) => ({
          source,
          kind,
          id,
          points: [...(fields.spawns ?? []), ...(fields.extra?.seen?.at ?? [])],
        }),
      ),
    ),
  );

/**
 * Where the collected sources under `outDir` (<source>/<type>.jsonl) place things, in map percent:
 * placesOf(kind, id) every point of an NPC or object a source on the new maps gives, seenAt(kind, id) those players or
 * the player's own game stood at, guideAt(questId, 'start' | 'end') where the guide hands the quest over; and
 * sourcesOf(itemId) what an item's page says it comes from: [{ kind: vendor | drop | object | quest | craft | item, id,
 * chance? }], `item` the one it is found inside. A damaged line is left out and named through `log`.
 */
export function loadEvidence(outDir = join(foreverRoot, 'out'), log = console.error) {
  const places = new Map();
  const seen = new Map();
  const guide = new Map();
  const rows = (source, type) =>
    recordsIn(join(outDir, source, `${type}.jsonl`), { wanted: placedLine, log });
  const add = (map, key, points) => (map.get(key) ?? map.set(key, []).get(key)).push(...points);
  for (const { source, kind, id, points } of placedBySources(outDir, log)) {
    add(places, keyOf(kind, id), points);
    if (SEEN.has(source)) add(seen, keyOf(kind, id), points);
  }
  for (const { id, fields } of rows('rxp', 'quest'))
    for (const [end, field] of Object.entries(ENDS))
      if (fields.extra?.[field]) guide.set(keyOf(end, id), fields.extra[field]);
  const pages = join(outDir, 'wowhead-page', 'item.jsonl');
  const pageOf = (id) => {
    try {
      return lineOf.has(id) ? JSON.parse(lineOf.get(id)).fields : {};
    } catch {
      log(`could not be read: ${pages} id ${id}`);
      return {};
    }
  };
  const lineOf = new Map(
    existsSync(pages)
      ? readFileSync(pages, 'utf8')
          .split('\n')
          .map((l) => [Number(/^\{"id":(\d+)/.exec(l)?.[1]), l])
      : [],
  );
  const sourcesOf = (id) => {
    const fields = pageOf(id);
    return [
      ...(fields.sources ?? []),
      ...(fields.extra?.otherSources ?? [])
        .filter((s) => s.view === 'contained-in-item')
        .map((s) => ({ kind: 'item', id: s.id, chance: s.chance })),
    ];
  };
  return {
    sourcesOf,
    placesOf: (kind, id) => places.get(keyOf(kind, id)) ?? [],
    seenAt: (kind, id) => seen.get(keyOf(kind, id)) ?? [],
    guideAt: (questId, end) => guide.get(keyOf(end, questId)) ?? [],
  };
}
