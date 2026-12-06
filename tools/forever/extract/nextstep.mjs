import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { repoRoot } from '../../config.mjs';
import { readNextStep } from '../../nextstep.mjs';

export const SOURCE = 'nextstep';

/** The QuestRoute folder: installed under the AddOns folder, else the download under .work/tauracle/nextstep/. */
export const nextStepDir = (addonsDir, repo = repoRoot) => [join(addonsDir, 'QuestRoute'), join(repo, '.work', 'tauracle', 'nextstep', 'download', 'extracted', 'QuestRoute')]
  .find((d) => existsSync(join(d, 'Learned.lua'))) ?? null;

/**
 * Next Step's learned objective spots ({ "<questId>:o<n>": { x, y, inst, zone?, sub? } } in world yards) as quest
 * records with extra.learnedSpots [{ objective, x, y, inst, zone?, sub? }], by objective.
 */
export function questRecords(spots) {
  const byId = new Map();
  for (const [key, s] of Object.entries(spots ?? {})) {
    const m = /^(\d+):o(\d+)$/.exec(key);
    if (!m) continue;
    const id = Number(m[1]);
    if (!byId.has(id)) byId.set(id, { id, fields: { extra: { learnedSpots: [] } } });
    byId.get(id).fields.extra.learnedSpots.push({ objective: Number(m[2]), x: s.x, y: s.y, inst: s.inst, zone: s.zone, sub: s.sub });
  }
  for (const r of byId.values()) r.fields.extra.learnedSpots.sort((a, b) => a.objective - b.objective);
  return [...byId.values()];
}

/** { build, byType } for Next Step (QuestRoute); no folder adds nothing. */
export async function extract(addonsDir, { repo = repoRoot } = {}) {
  const dir = nextStepDir(addonsDir, repo);
  if (!dir) return { build: null, byType: {} };
  const seed = await readNextStep(dir);
  return { build: seed.version, byType: { quest: questRecords(seed.spots) } };
}
