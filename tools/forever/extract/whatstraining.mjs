import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { repoRoot } from '../../config.mjs';
import { readWhatsTraining } from '../../vendor.mjs';
import { luaList } from './lib.mjs';

export const SOURCE = 'whatstraining';

/**
 * WhatsTraining's class spells ({ <CLASS>: { <level>: [{ id, cost, requiredIds? }] } }) and profession ranks
 * ({ <skillLine>: [{ spell, skill, rank, source, cost?, level?, item?, quests? }] }) as spell records: level (the lowest
 * listed), extra.trainerClasses, extra.trainerCost, extra.requiredIds, extra.profession.
 */
export function spellRecords(byClass, ranks) {
  const byId = new Map();
  const at = (id) => { if (!byId.has(id)) byId.set(id, { id, fields: { extra: {} } }); return byId.get(id).fields; };
  for (const [token, levels] of Object.entries(byClass ?? {})) {
    for (const [level, list] of Object.entries(levels ?? {})) {
      for (const s of luaList(list)) {
        if (!Number.isInteger(s?.id)) continue;
        const f = at(s.id);
        if (!(f.level <= Number(level))) f.level = Number(level);
        f.extra.trainerClasses = [...new Set([...(f.extra.trainerClasses ?? []), token])].sort();
        if (Number.isFinite(s.cost)) f.extra.trainerCost = s.cost;
        if (luaList(s.requiredIds).length) f.extra.requiredIds = luaList(s.requiredIds);
      }
    }
  }
  for (const [line, list] of Object.entries(ranks ?? {})) {
    for (const r of luaList(list)) {
      if (!Number.isInteger(r?.spell)) continue;
      const f = at(r.spell);
      if (Number.isFinite(r.level) && !(f.level <= r.level)) f.level = r.level;
      f.extra.profession = { skillLine: Number(line), skill: r.skill, rank: r.rank, source: r.source, cost: r.cost, item: r.item, quests: r.quests };
    }
  }
  return [...byId.values()];
}

/** WhatsTraining's weapon skills ({ <skillId>: { classes, level?, cost?, trainers } }) as skill records. */
export const skillRecords = (weapons) => Object.entries(weapons ?? {}).filter(([id]) => /^\d+$/.test(id))
  .map(([id, w]) => ({ id: Number(id), fields: { extra: { weaponClasses: w.classes, trainLevel: w.level, trainCost: w.cost, trainers: w.trainers } } }));

/** { build, byType } for WhatsTraining under the AddOns folder; a missing addon adds nothing. */
export async function extract(addonsDir) {
  const root = join(addonsDir, 'WhatsTraining');
  if (!existsSync(join(root, 'Classes', 'Camelot'))) return { build: null, byType: {} };
  const toc = join(root, 'WhatsTraining.toc');
  const build = existsSync(toc) ? /^## Version:\s*(\S+)/m.exec(readFileSync(toc, 'utf8'))?.[1] ?? null : null;
  const { byClass, data } = await readWhatsTraining(addonsDir, join(repoRoot, 'data', 'spell-supersede.json'));
  return { build, byType: { spell: spellRecords(byClass, data.ranks), skill: skillRecords(data.weapons) } };
}
