import { existsSync } from "node:fs";
import { join } from "node:path";

import { repoRoot } from "../../config.mjs";
import { byCodeUnit } from "../../order.mjs";
import { readWhatsTraining } from "../../vendor.mjs";
import { extraRecords, luaList, tocVersion } from "./lib.mjs";

export const SOURCE = "whatstraining";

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

const lowest = (f, level) => {
  if (Number.isFinite(level) && !(f.level <= level)) f.level = level;
};

function addClassTrainerSpell(at, token, level, s) {
  if (!Number.isInteger(s?.id)) return;
  const f = at(s.id);
  lowest(f, Number(level));
  f.extra.trainerClasses = [...new Set([...(f.extra.trainerClasses ?? []), token])].sort(
    byCodeUnit,
  );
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

function addTrainerSpells(at, byClass) {
  for (const [token, levels] of Object.entries(byClass ?? {})) {
    for (const [level, list] of Object.entries(levels ?? {})) {
      for (const s of luaList(list)) addClassTrainerSpell(at, token, level, s);
    }
  }
}

function addProfessionRanks(at, ranks) {
  for (const [line, list] of Object.entries(ranks ?? {})) {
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
}

function addQuestSpells(at, questSpells) {
  for (const [token, spells] of Object.entries(questSpells ?? {})) {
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
}

function addWeaponSkills(at, weapons) {
  for (const [id, w] of Object.entries(weapons ?? {})) {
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
}

export function spellRecords(byClass, data = {}) {
  const { at, records } = extraRecords();
  addTrainerSpells(at, byClass);
  addProfessionRanks(at, data.ranks);
  for (const [id, on] of Object.entries(data.petAbilities ?? {}))
    if (on && /^\d+$/.test(id)) at(Number(id)).extra.petAbility = true;
  addQuestSpells(at, data.questSpells);
  addWeaponSkills(at, data.weapons);
  return records();
}

function trainerFactionsOf(roleEntries, factions) {
  return Object.fromEntries(
    Object.entries(roleEntries).map(([side, list]) => [
      side,
      ids(list).map((id) => {
        const city = factions[id]?.city;
        return { id, city: typeof city === "boolean" && city };
      }),
    ]),
  );
}

function warlockTomesOf(tomesData) {
  const tomes = [];
  for (const [level, list] of Object.entries(tomesData.byLevel)) {
    for (const t of luaList(list)) {
      const taught = tomesData.taught?.[t.itemId];
      tomes.push({
        itemId: t.itemId,
        level: Number(level),
        cost: t.cost,
        family: t.family,
        ...(Number.isInteger(taught) ? { taughtSpell: taught } : {}),
      });
    }
  }
  return tomes.sort((a, b) => a.level - b.level || a.itemId - b.itemId);
}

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
    if (roles[token]) extra.trainerFactions = trainerFactionsOf(roles[token], factions);
    if (token === "WARLOCK" && data.tomes?.byLevel) extra.tomes = warlockTomesOf(data.tomes);
    if (Object.keys(extra).length) out.push({ id: classId, fields: { name: token, extra } });
  }
  return out;
}

export async function extract(addonsDir) {
  const root = join(addonsDir, "WhatsTraining");
  if (!existsSync(join(root, "Classes", "Camelot"))) return { build: null, byType: {} };
  const build = tocVersion(join(root, "WhatsTraining.toc"));
  const { byClass, data } = await readWhatsTraining(
    addonsDir,
    join(repoRoot, "data", "spell-supersede.json"),
  );
  return { build, byType: { spell: spellRecords(byClass, data), class: classRecords(data) } };
}
