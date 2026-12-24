// Which class spell a later spell of the same class makes redundant, from the Forever client's own DB2 tables on
// wago.tools (SkillLineAbility, SpellEffect, SpellLevels, SpellName for the installed build). The client's
// SkillLineAbility.SupercedesSpell column is 0 on every Forever row, so the rule reads the spells' effects instead:
// spell A is superseded by spell B when both are abilities of one class skill line (same SkillLine and ClassMask), every
// effect of A is a dispel (SpellEffect Effect 38), B dispels every type A does (its own dispel effects and those of the
// spells it triggers), B is no spell another spell triggers (an effect spell such as Abolish Poison Effect is never
// learned), and B is learned at a higher level (SpellLevels BaseLevel, else SpellLevel).
//   node tools/spell-supersede.mjs   writes data/spell-supersede.json (tools/vendor.mjs folds it into the rank groups)
import { writeFileSync } from "node:fs";
import { join } from "node:path";

import { loadConfig, repoRoot } from "./config.mjs";
import { localBuild } from "./forever/build.mjs";
import { tableUrl } from "./forever/db2.mjs";
import { parseCsv } from "./forever/lib/csv.mjs";
import { printLine } from "./print.mjs";
import { fetchPage, liveOptions, rawBody } from "./web.mjs";

const DISPEL = 38;
const TABLES = {
  skillLineAbility: "SkillLineAbility",
  spellEffect: "SpellEffect",
  spellLevels: "SpellLevels",
  spellName: "SpellName",
};
const supersedePath = join(repoRoot, "data", "spell-supersede.json");

const num = (v) => (v === undefined || v === "" ? 0 : Number(v));

/**
 * [{ spellId, name, supersededBy, byName, source }] sorted by spellId then supersededBy, from the four tables' rows
 * (objects keyed by column name; DifficultyID 0 rows only where the table has one).
 */
export function supersedeRows({ skillLineAbility, spellEffect, spellLevels, spellName }) {
  const base = (r) => num(r.DifficultyID) === 0;
  const effects = new Map();
  for (const r of spellEffect.filter(base)) {
    const id = num(r.SpellID);
    (effects.get(id) ?? effects.set(id, []).get(id)).push(r);
  }
  const ownDispels = (id) =>
    (effects.get(id) ?? [])
      .filter((e) => num(e.Effect) === DISPEL)
      .map((e) => num(e.EffectMiscValue_0));
  const dispels = (id) => {
    const out = new Set(ownDispels(id));
    for (const e of effects.get(id) ?? [])
      if (num(e.EffectTriggerSpell))
        for (const t of ownDispels(num(e.EffectTriggerSpell))) out.add(t);
    return out;
  };
  const triggered = new Set(
    [...effects.values()]
      .flat()
      .map((e) => num(e.EffectTriggerSpell))
      .filter(Boolean),
  );
  const pureDispel = (id) =>
    (effects.get(id) ?? []).length > 0 && effects.get(id).every((e) => num(e.Effect) === DISPEL);
  const levels = new Map(
    spellLevels.filter(base).map((r) => [num(r.SpellID), num(r.BaseLevel) || num(r.SpellLevel)]),
  );
  const names = new Map(spellName.map((r) => [num(r.ID), r.Name_lang]));
  const lines = new Map();
  for (const r of skillLineAbility) {
    if (!num(r.ClassMask)) continue;
    const key = `${num(r.SkillLine)}:${num(r.ClassMask)}`;
    (
      lines.get(key) ??
      lines.set(key, { line: num(r.SkillLine), mask: num(r.ClassMask), spells: new Set() }).get(key)
    ).spells.add(num(r.Spell));
  }
  const rows = [];
  for (const { line, mask, spells } of lines.values()) {
    for (const a of spells) {
      const typesA = dispels(a);
      if (!pureDispel(a) || typesA.size === 0 || !levels.get(a)) continue;
      for (const b of spells) {
        const typesB = dispels(b);
        if (
          b === a ||
          triggered.has(b) ||
          !(levels.get(b) > levels.get(a)) ||
          ![...typesA].every((t) => typesB.has(t))
        )
          continue;
        const list = (s) => [...s].sort((x, y) => x - y).join(",");
        rows.push({
          spellId: a,
          name: names.get(a),
          supersededBy: b,
          byName: names.get(b),
          source: `db2 SkillLineAbility skill line ${line} class mask ${mask}; SpellEffect dispel types ${list(typesA)} within ${list(typesB)}; SpellLevels ${levels.get(a)} < ${levels.get(b)}`,
        });
      }
    }
  }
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
    `${JSON.stringify({ build: build.version, rule: "tools/spell-supersede.mjs header", rows }, null, 2)}\n`,
  );
  printLine(`wrote data/spell-supersede.json rows=${rows.length}`);
}
