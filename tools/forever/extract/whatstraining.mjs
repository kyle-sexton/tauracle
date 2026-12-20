import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { repoRoot } from '../../config.mjs';
import { readWhatsTraining } from '../../vendor.mjs';
import { luaList } from './lib.mjs';

export const SOURCE = 'whatstraining';

export const CLASS_IDS = Object.freeze({
  WARRIOR: 1,
  PALADIN: 2,
  HUNTER: 3,
  ROGUE: 4,
  PRIEST: 5,
  SHAMAN: 7,
  MAGE: 8,
  WARLOCK: 9,
  DRUID: 11,
});

const ids = (list) => luaList(list).filter(Number.isInteger);
const tokens = (set) =>
  Object.entries(set ?? {})
    .filter(([, on]) => on)
    .map(([token]) => token)
    .sort();

/**
 * WhatsTraining's tables (vendor.mjs readWhatsTraining) as spell records: level (the lowest listed), extra.trainerClasses,
 * extra.trainer ({ <CLASS>: { level, cost?, requiredIds?, requiredTalentId?, faction?, races? } }, its class trainer
 * row), extra.profession (a profession rank), extra.petAbility, extra.questTaught ({ <CLASS>: [{ races, level, areas,
 * quests }] }) and extra.weaponSkill ({ classes, level?, cost?, trainers: { <faction>: [{ npc, name, area, uiMapId, x, y }] } }).
 */
export function spellRecords(byClass, data = {}) {
  const byId = new Map();
  const at = (id) => {
    if (!byId.has(id)) byId.set(id, { id, fields: { extra: {} } });
    return byId.get(id).fields;
  };
  const lowest = (f, level) => {
    if (Number.isFinite(level) && !(f.level <= level)) f.level = level;
  };
  for (const [token, levels] of Object.entries(byClass ?? {})) {
    for (const [level, list] of Object.entries(levels ?? {})) {
      for (const s of luaList(list)) {
        if (!Number.isInteger(s?.id)) continue;
        const f = at(s.id);
        lowest(f, Number(level));
        f.extra.trainerClasses = [...new Set([...(f.extra.trainerClasses ?? []), token])].sort();
        const races = s.races ? ids(s.races) : Number.isInteger(s.race) ? [s.race] : [];
        f.extra.trainer ??= {};
        f.extra.trainer[token] = {
          level: Number(level),
          ...(Number.isFinite(s.cost) ? { cost: s.cost } : {}),
          ...(ids(s.requiredIds).length ? { requiredIds: ids(s.requiredIds) } : {}),
          ...(Number.isInteger(s.requiredTalentId) ? { requiredTalentId: s.requiredTalentId } : {}),
          ...(s.faction ? { faction: s.faction } : {}),
          ...(races.length ? { races } : {}),
        };
      }
    }
  }
  for (const [line, list] of Object.entries(data.ranks ?? {})) {
    for (const r of luaList(list)) {
      if (!Number.isInteger(r?.spell)) continue;
      const f = at(r.spell);
      lowest(f, r.level);
      f.extra.profession = {
        skillLine: Number(line),
        skill: r.skill,
        rank: r.rank,
        source: r.source,
        cost: r.cost,
        level: r.level,
        item: r.item,
        quests: r.quests,
      };
    }
  }
  for (const [id, on] of Object.entries(data.petAbilities ?? {}))
    if (on && /^\d+$/.test(id)) at(Number(id)).extra.petAbility = true;
  for (const [token, spells] of Object.entries(data.questSpells ?? {})) {
    for (const [id, entries] of Object.entries(spells ?? {})) {
      if (!/^\d+$/.test(id)) continue;
      const list = luaList(entries).map((e) => ({
        races: ids(e.races),
        level: e.level,
        areas: e.areas ? ids(e.areas) : ids([e.area]),
        quests: ids(e.quests),
      }));
      if (list.length) {
        const target = at(Number(id)).extra;
        target.questTaught ??= {};
        target.questTaught[token] = list;
      }
    }
  }
  for (const [id, w] of Object.entries(data.weapons ?? {})) {
    if (!/^\d+$/.test(id)) continue;
    const trainers = Object.fromEntries(
      Object.entries(w.trainers ?? {}).map(([side, list]) => [side, luaList(list)]),
    );
    at(Number(id)).extra.weaponSkill = {
      classes: tokens(w.classes),
      level: w.level,
      cost: w.cost,
      trainers,
    };
  }
  return [...byId.values()];
}

/**
 * WhatsTraining's per-class tables as class records keyed by class id: name (the class token), extra.rankGroups (each a
 * list of spell ids a later one of which replaces the earlier), extra.trainerFactions ({ <faction>: [{ id, city }] }, the
 * reputations that discount its trainers) and, for the warlock, extra.tomes ([{ itemId, level, cost, family, taughtSpell? }]).
 */
export function classRecords(data = {}) {
  const out = [];
  const roles = data.factions?.roles ?? {};
  const factions = data.factions?.factions ?? {};
  for (const [token, classId] of Object.entries(CLASS_IDS)) {
    const extra = {};
    const groups = luaList(data.overridden?.[token])
      .map(ids)
      .filter((g) => g.length);
    if (groups.length) extra.rankGroups = groups;
    if (roles[token]) {
      extra.trainerFactions = Object.fromEntries(
        Object.entries(roles[token]).map(([side, list]) => [
          side,
          ids(list).map((id) => ({ id, city: factions[id]?.city === true })),
        ]),
      );
    }
    if (token === 'WARLOCK' && data.tomes?.byLevel) {
      const tomes = [];
      for (const [level, list] of Object.entries(data.tomes.byLevel)) {
        for (const t of luaList(list)) {
          const taught = data.tomes.taught?.[t.itemId];
          tomes.push({
            itemId: t.itemId,
            level: Number(level),
            cost: t.cost,
            family: t.family,
            ...(Number.isInteger(taught) ? { taughtSpell: taught } : {}),
          });
        }
      }
      extra.tomes = tomes.sort((a, b) => a.level - b.level || a.itemId - b.itemId);
    }
    if (Object.keys(extra).length) out.push({ id: classId, fields: { name: token, extra } });
  }
  return out;
}

/** { build, byType } for WhatsTraining under the AddOns folder; a missing addon adds nothing. */
export async function extract(addonsDir) {
  const root = join(addonsDir, 'WhatsTraining');
  if (!existsSync(join(root, 'Classes', 'Camelot'))) return { build: null, byType: {} };
  const toc = join(root, 'WhatsTraining.toc');
  const build = existsSync(toc)
    ? (/^## Version:\s*(\S+)/m.exec(readFileSync(toc, 'utf8'))?.[1] ?? null)
    : null;
  const { byClass, data } = await readWhatsTraining(
    addonsDir,
    join(repoRoot, 'data', 'spell-supersede.json'),
  );
  return { build, byType: { spell: spellRecords(byClass, data), class: classRecords(data) } };
}
