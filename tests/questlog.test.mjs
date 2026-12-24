import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { join } from "node:path";
import { test } from "node:test";

import { formatQuestLog, readQuestLog } from "../tools/questlog.mjs";

const wtfDir = join(import.meta.dirname, "fixtures", "questlog");

test("formatQuestLog prints one quest per line, lowest level first, with progress or its state", async () => {
  const log = await readQuestLog(wtfDir, "hruna");
  assert.deepEqual(formatQuestLog(log), [
    "747 The Hunt Begins [2] complete",
    "752 A Humble Task [2] no objectives",
    "750 The Hunt Continues [3] Prairie Wolf Paw 2/6, Plainstrider Talon 4/4",
    "761 Swoop Hunting [5] failed",
  ]);
});

test("readQuestLog gives the saved time and every quest with its objectives as lists", async () => {
  const log = await readQuestLog(wtfDir, "Hruna");
  assert.equal(log.at, 1764720000);
  assert.deepEqual(
    log.quests.map((q) => q.id),
    [750, 747, 761, 752],
  );
  assert.deepEqual(log.quests[0].objectives, [
    { text: "Prairie Wolf Paw", done: false, have: 2, need: 6 },
    { text: "Plainstrider Talon", done: true, have: 4, need: 4 },
  ]);
  assert.deepEqual(log.quests[2].objectives, []);
});

test("readQuestLog says to /reload when the character has saved no quest log, and names a missing save", async () => {
  await assert.rejects(
    readQuestLog(join(import.meta.dirname, "fixtures", "observed"), "Brannoc"),
    /\/reload/,
  );
  await assert.rejects(readQuestLog(wtfDir, "Nobody"), /no Tauracle save file/);
});

test("--json prints the log sorted by level for machines", () => {
  const script = join(import.meta.dirname, "..", "tools", "questlog.mjs");
  const out = execFileSync(
    process.execPath,
    [script, "--character", "Hruna", "--json", "--wtf", wtfDir],
    { encoding: "utf8" },
  );
  const parsed = JSON.parse(out);
  assert.equal(parsed.at, 1764720000);
  assert.deepEqual(
    parsed.quests.map((q) => q.id),
    [747, 752, 750, 761],
  );
  const text = execFileSync(process.execPath, [script, "--character", "Hruna", "--wtf", wtfDir], {
    encoding: "utf8",
  });
  assert.equal(text.split("\n")[0], "747 The Hunt Begins [2] complete");
});
