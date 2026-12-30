import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { readLedger } from "../tools/parity.mjs";
import {
  compileGuideText,
  EXTRA_GUIDES,
  installedAddons,
  uncomment,
  zoneIds,
} from "../tools/route.mjs";
import { skipIf } from "./skip-if.mjs";

const addons = installedAddons();
const rxp = addons && join(addons, "RXPGuides");
const installed = rxp && existsSync(join(rxp, "Guides", "GuideList-forever.xml"));

const GUARD_KINDS = new Set([
  "isOnQuest",
  "isNotOnQuest",
  "isQuestComplete",
  "isQuestNotComplete",
  "isQuestTurnedIn",
  "isQuestAvailable",
  "maxlevel",
  "money",
  "itemcount",
  "dungeon",
  "group",
  "solo",
  "zoneskip",
  "subzoneskip",
]);
const NO_FOREVER_MAP = /^(Eversong Woods|Ghostlands|Silvermoon City)(,|$)/;
const ANY_ID = new Set(["isOnQuest", "isNotOnQuest", "isQuestTurnedIn", "isQuestAvailable"]);
const TYPOS = { Palsadin: "Paladin", Dawrf: "Dwarf", Rogues: "Rogue" };

function guideFiles() {
  const list = readFileSync(join(rxp, "Guides", "GuideList-forever.xml"), "utf8");
  const listed = [...list.matchAll(/<Script file="([^"]+)"/g)]
    .map((m) => m[1])
    .filter(
      (f) =>
        (f.startsWith("Guides/forever/") && !f.includes("/dungeon/")) ||
        f.startsWith("Guides/SurvivalGuide/"),
    );
  return [...listed, ...EXTRA_GUIDES].filter((f) => existsSync(join(rxp, ...f.split("/"))));
}

function parseFilterAndArg(rest) {
  const padded = ` ${rest}`;
  const filterAt = padded.lastIndexOf(" << ");
  const filter =
    filterAt < 0
      ? undefined
      : padded
          .slice(filterAt + 4)
          .trim()
          .replace(/\b(Palsadin|Dawrf|Rogues)\b/g, (w) => TYPOS[w]) || undefined;
  const arg = (filterAt < 0 ? rest : padded.slice(1, Math.max(filterAt, 1))).split(/\s*>>\s*/)[0];
  return { filter, arg };
}

function recordDirective(directive, rest, out) {
  const { filter, arg } = parseFilterAndArg(rest);
  if (directive === "zoneskip" && NO_FOREVER_MAP.test(arg.trim())) return;
  if (GUARD_KINDS.has(directive)) {
    const ids = arg
      .split(",")
      .map((s) => Number(s.trim()))
      .filter((n) => Number.isFinite(n) && n !== 0);
    out.guards.push({ kind: directive, filter, ...(ANY_ID.has(directive) ? { ids } : {}) });
    return;
  }
  if ((directive === "complete" || directive === "turnin") && /^\s*-\d/.test(arg)) {
    out.negative.push(-Number(arg.split(",")[0]));
  }
}

function rawConditions(chunk) {
  const out = { guards: [], negative: [], optional: [] };
  for (const raw of chunk.split(/\r?\n/).slice(1)) {
    const code = uncomment(raw.trim())[0].trim();
    const tag = /^#optional\b\s*(.*)$/.exec(code);
    if (tag) {
      out.optional.push(/<<\s*(.+)$/.exec(tag[1])?.[1].trim());
      continue;
    }
    const m = /^\.(\w+)\s*(.*)$/.exec(code);
    if (m) recordDirective(m[1], m[2], out);
  }
  return out;
}

function checkGuardKind(where, kind, raw, got, problems) {
  if (got.length !== raw.length) {
    problems.push(`${where}: ${kind} ${raw.length} lines, ${got.length} guards`);
    return;
  }
  raw.forEach((r, i) => {
    if (got[i].filter !== r.filter) {
      problems.push(
        `${where}: ${kind} filter ${JSON.stringify(r.filter)} compiled ${JSON.stringify(got[i].filter)}`,
      );
    }
    if (r.ids && JSON.stringify(got[i].questIds ?? [got[i].questId]) !== JSON.stringify(r.ids)) {
      problems.push(`${where}: ${kind} ids ${r.ids}`);
    }
  });
}

function checkCompiledStep(where, want, step, problems) {
  for (const kind of new Set(want.guards.map((g) => g.kind))) {
    checkGuardKind(
      where,
      kind,
      want.guards.filter((g) => g.kind === kind),
      step.guards.filter((g) => g.kind === kind),
      problems,
    );
  }
  for (const q of want.negative) {
    if (!step.elements.some((e) => e.questId === q && e.skipIfMissing))
      problems.push(`${where}: negative id -${q} lost`);
  }
  if (want.optional.length) {
    const unfiltered = want.optional.some((f) => !f);
    const ok = unfiltered
      ? typeof step.optional === "boolean" && step.optional
      : !step.optional &&
        JSON.stringify(step.optionalIf) ===
          JSON.stringify(want.optional.map((filter) => ({ filter })));
    if (!ok) problems.push(`${where}: #optional ${JSON.stringify(want.optional)}`);
  }
  if (step.elements.some((e) => e.questId !== undefined && !(e.questId > 0)))
    problems.push(`${where}: a quest id that is not positive`);
}

function checkGuideFile(file, zones, problems) {
  let checked = 0;
  const variant = file.startsWith("Guides/SurvivalGuide/") ? "survival" : "standard";
  const source = readFileSync(join(rxp, ...file.split("/")), "utf8");
  for (const guide of source.matchAll(/RXPGuides\.RegisterGuide\(\s*\[\[([\s\S]*?)\]\]\s*\)/g)) {
    const [, ...chunks] = guide[1].split(/^\s*step\b/m);
    for (const chunk of chunks) {
      const want = rawConditions(chunk);
      if (!want.guards.length && !want.negative.length && !want.optional.length) continue;
      const [step] = compileGuideText(`#name 1-2 Parity\nstep${chunk}`, { variant, zones }).guide
        .steps;
      if (!step) continue;
      checked += 1;
      const label =
        chunk
          .split(/\r?\n/)
          .find((l) => /^\s*\.(accept|turnin|complete)/.test(l))
          ?.trim() ?? chunk.slice(0, 60);
      checkCompiledStep(`${file}: ${label}`, want, step, problems);
    }
  }
  return checked;
}

test(
  "every RestedXP step condition compiles with its filter and quest ids",
  skipIf(installed ? false : "no installed RXPGuides"),
  () => {
    const problems = [];
    let checked = 0;
    const zones = zoneIds(
      readFileSync(
        join(rxp, "..", "QuestieDB", "support", "Forever", "Zones", "areaIdToUiMapId.lua"),
        "utf8",
      ),
    );
    for (const file of guideFiles()) checked += checkGuideFile(file, zones, problems);
    assert.ok(checked > 500, `checked ${checked} steps`);
    assert.deepEqual(problems.slice(0, 20), []);
  },
);

test("zone skips compile as guards while the waived gear condition flags an unchecked step", () => {
  const { guide, report } = compileGuideText(`#name Conditions
step
    .zoneskip 1458,1
    .subzoneskip 16624,1
    .itemStat 1
    .vendor 2`);
  assert.deepEqual(guide.steps[0].guards, [
    { kind: "zoneskip", maps: [1458], reverse: true },
    { kind: "subzoneskip", areaId: 16624, reverse: true },
  ]);
  assert.deepEqual(report.ignored, { itemStat: 1 });
  assert.equal(guide.steps[0].unchecked, true);

  const { rows } = readLedger("RXPGuides");
  const status = (directive) =>
    rows.find((row) => row.feature.split(/\W+/).includes(directive))?.status;
  assert.equal(status("itemStat"), "waived");
  assert.equal(status("zoneskip"), "ported");
  assert.equal(status("subzoneskip"), "ported");
});
