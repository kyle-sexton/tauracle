import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { aggregate, deathEntries, formatDeath } from "../tools/deaths.mjs";

const { entries } = JSON.parse(
  readFileSync(join(import.meta.dirname, "fixtures", "deaths", "journal.json"), "utf8"),
);
const clock = (t) => `T${t}`;
const [legacy, fall, pull, group] = deathEntries(entries);

test("deathEntries keeps only death entries, oldest first", () => {
  assert.deepEqual(
    deathEntries(entries).map((e) => e.time),
    [100, 300, 400, 500],
  );
});

test("a 3-mob over-level pull reads as who hit for how much, what was pressed and the last 20 seconds", () => {
  assert.deepEqual(formatDeath(pull, clock), [
    "Death at T400, level 28, route step steelsnap-28, Thousand Needles, Darkcloud Pinnacle",
    "  DRUID feral in Cat Form, solo, health 1200, mana 900",
    "  Verdict: 3 mobs: Steelsnap (30, +2), 2 Pesterhide Snarler (29, +1); 30 s fight; Panic not used",
    "  Causes: over-level, multi-pull, add",
    "  Killing blow: Steelsnap Bite 240 (overkill 45)",
    "  Fight: 30 s from the first hit; took 995 in 8 hits; healed 300",
    "  Attackers:",
    "    Steelsnap 30 (+2): 740 in 5 hits, biggest 240 (Bite), joined at 0 s",
    "    Pesterhide Snarler 29 (+1): 165 in 2 hits, biggest 85, joined at 16 s, level from QuestieDB",
    "    Pesterhide Snarler 29 (+1): 90 in 1 hit, biggest 90, joined at 18 s, level from QuestieDB",
    "  Pressed: Panic 0, Heal 1; casts: Claw x1, Healing Touch x1, Rip x0 (1 failed)",
    "  Debuffs: Rend (Pesterhide Snarler)",
    "  Spirit healer: 140 yards",
    "  Timeline:",
    "     -20.0 s  Steelsnap hit you for 120",
    "     -13.0 s  Rend on you from Pesterhide Snarler",
    "      -8.0 s  healed 300 by Healing Touch (Turok)",
    "      -2.0 s  your Rip failed: Not enough energy",
    "       0.0 s  Steelsnap hit you with Bite for 240 (overkill 45)",
    "       0.0 s  you died",
  ]);
});

test("a fall names the falling damage as the killing blow, with no attackers", () => {
  const lines = formatDeath(fall, clock);
  assert.equal(lines[2], "  Verdict: Fell: 312 falling damage");
  assert.equal(lines[4], "  Killing blow: falling 312 (overkill 140)");
  assert.equal(
    lines.some((l) => l.startsWith("  Attackers")),
    false,
  );
});

test("a group death lists the party members with their level and state", () => {
  const lines = formatDeath(group, clock);
  assert.equal(lines[1], "  WARRIOR, party of 3, health ?, mana ?");
  assert.ok(
    lines.includes("    Ogre Brute 22 (+2) elite: 1070 in 3 hits, biggest 420, joined at 0 s"),
  );
  assert.ok(lines.includes("  Group: PRIEST 21 40%, MAGE 19 dead"));
  assert.ok(lines.includes("  Pressed: Panic 1, Heal 0; casts: Healing Potion x1"));
});

test("a death saved before the recorder says it has no retrospective", () => {
  assert.deepEqual(formatDeath(legacy, clock), [
    "Death at T100, level 9, route step none",
    "  No retrospective: this death was saved before the death recorder.",
  ]);
});

test("the aggregate counts deaths by zone and by cause pattern across deaths", () => {
  assert.deepEqual(aggregate(entries), [
    "4 deaths, 1 saved before the death recorder",
    "  By zone: Mulgore 1, The Barrens 1, Thousand Needles 1",
    "  By cause: over-level 2, add 1, elite 1, fall 1, group 1, multi-pull 1",
  ]);
});
