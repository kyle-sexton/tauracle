import { writeFileSync } from "node:fs";
import { join } from "node:path";

import { loadConfig, repoRoot } from "./config.mjs";
import { localBuild } from "./forever/build.mjs";
import { tableUrl } from "./forever/db2.mjs";
import { parseCsv } from "./forever/lib/csv.mjs";
import { printLine } from "./print.mjs";
import { fetchPage, liveOptions, rawBody } from "./web.mjs";

const SUPERSEDE_RULE =
  "a spell whose every effect is a dispel is superseded by a higher-level spell of the same skill line and class mask that dispels each of its types, itself or through a spell it triggers, and that no other spell triggers; the client's own SkillLineAbility.SupercedesSpell is 0 on every Forever row";
const DISPEL = 38;
const TABLES = {
  skillLineAbility: "SkillLineAbility",
  spellEffect: "SpellEffect",
  spellLevels: "SpellLevels",
  spellName: "SpellName",
};
const supersedePath = join(repoRoot, "data", "spell-supersede.json");

const num = (v) => (v === undefined || v === "" ? 0 : Number(v));

const isBaseRow = (r) => num(r.DifficultyID) === 0;
const sortedList = (s) => [...s].sort((x, y) => x - y).join(",");

function indexBaseEffects(spellEffect) {
  const effects = new Map();
  for (const r of spellEffect.filter(isBaseRow)) {
    const id = num(r.SpellID);
    (effects.get(id) ?? effects.set(id, []).get(id)).push(r);
  }
  return effects;
}

function buildSkillLines(skillLineAbility) {
  const lines = new Map();
  for (const r of skillLineAbility) {
    if (!num(r.ClassMask)) continue;
    const key = `${num(r.SkillLine)}:${num(r.ClassMask)}`;
    const group =
      lines.get(key) ??
      lines
        .set(key, { line: num(r.SkillLine), mask: num(r.ClassMask), spells: new Set() })
        .get(key);
    group.spells.add(num(r.Spell));
  }
  return lines;
}

function dispelTypesOf(effects, id) {
  const own = (spellId) =>
    (effects.get(spellId) ?? [])
      .filter((e) => num(e.Effect) === DISPEL)
      .map((e) => num(e.EffectMiscValue_0));
  const out = new Set(own(id));
  for (const e of effects.get(id) ?? []) {
    const trig = num(e.EffectTriggerSpell);
    if (trig) for (const t of own(trig)) out.add(t);
  }
  return out;
}

function collectLineSupersedes({ line, mask, spells }, ctx) {
  const { effects, triggered, levels, names } = ctx;
  const pureDispel = (id) =>
    (effects.get(id) ?? []).length > 0 && effects.get(id).every((e) => num(e.Effect) === DISPEL);
  const rows = [];
  for (const a of spells) {
    const typesA = dispelTypesOf(effects, a);
    if (!pureDispel(a) || typesA.size === 0 || !levels.get(a)) continue;
    for (const b of spells) {
      if (b === a || triggered.has(b) || !(levels.get(b) > levels.get(a))) continue;
      const typesB = dispelTypesOf(effects, b);
      if (![...typesA].every((t) => typesB.has(t))) continue;
      rows.push({
        spellId: a,
        name: names.get(a),
        supersededBy: b,
        byName: names.get(b),
        source: `db2 SkillLineAbility skill line ${line} class mask ${mask}; SpellEffect dispel types ${sortedList(typesA)} within ${sortedList(typesB)}; SpellLevels ${levels.get(a)} < ${levels.get(b)}`,
      });
    }
  }
  return rows;
}

export function supersedeRows({ skillLineAbility, spellEffect, spellLevels, spellName }) {
  const effects = indexBaseEffects(spellEffect);
  const triggered = new Set(
    [...effects.values()]
      .flat()
      .map((e) => num(e.EffectTriggerSpell))
      .filter(Boolean),
  );
  const levels = new Map(
    spellLevels
      .filter(isBaseRow)
      .map((r) => [num(r.SpellID), num(r.BaseLevel) || num(r.SpellLevel)]),
  );
  const names = new Map(spellName.map((r) => [num(r.ID), r.Name_lang]));
  const ctx = { effects, triggered, levels, names };
  const rows = [];
  for (const group of buildSkillLines(skillLineAbility).values())
    rows.push(...collectLineSupersedes(group, ctx));
  return rows.sort((x, y) => x.spellId - y.spellId || x.supersededBy - y.supersededBy);
}

if (import.meta.main) {
  const config = loadConfig();
  const build = localBuild({ wowRoot: config.wowRoot });
  const web = { ...liveOptions(config), raw: true, plainOnly: true, maxAgeDays: 7 };
  const tables = {};
  for (const [key, name] of Object.entries(TABLES)) {
    const page = await fetchPage(tableUrl(name, build.version), web);
    tables[key] = parseCsv(rawBody(page.text)).rows.map((r) => r.values);
    printLine(`fetch ${name} build=${build.version} via=${page.via} rows=${tables[key].length}`);
  }
  const rows = supersedeRows(tables);
  writeFileSync(
    supersedePath,
    `${JSON.stringify({ build: build.version, rule: SUPERSEDE_RULE, rows }, null, 2)}\n`,
  );
  printLine(`wrote data/spell-supersede.json rows=${rows.length}`);
}
