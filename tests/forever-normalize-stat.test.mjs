import assert from "node:assert/strict";
import { statSync, utimesSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { normalize } from "../tools/forever/normalize.mjs";
import { putSource, readLines, writeLines } from "./jsonl-files.mjs";
import { tempDir } from "./temp-dir.mjs";

const npc = (name, hash) => ({
  id: 3,
  type: "npc",
  source: "wowhead-list",
  fields: { name },
  hash,
});

function world(t) {
  const root = tempDir(t, "tauracle-normalize-stat-");
  putSource(root, "wowhead-list", "npc", [npc("Flesh Eater", "a")], { expected: 1 });
  return { root, file: join(root, "out", "wowhead-list", "npc.jsonl") };
}

test("unchanged size and mtime: skipped without reading the input; same-size new content with the old mtime stays unread", async (t) => {
  const { root, file } = world(t);
  const whole = new Date("2026-12-01T00:00:00Z");
  utimesSync(file, whole, whole);
  await normalize({ inRoot: root, log: () => {} });
  const { size } = statSync(file);
  const garbage = `${"x".repeat(size - 1)}\n`;
  writeFileSync(file, garbage);
  utimesSync(file, whole, whole);
  const lines = [];
  const r = await normalize({ inRoot: root, log: (l) => lines.push(l) });
  assert.equal(r.types.npc.skipped, true, "the unreadable line was never parsed");
  assert.ok(lines.includes("skip npc inputs unchanged"), lines.join("\n"));
});

test("a touched file with the same content is hashed and skipped; changed content is merged", async (t) => {
  const { root, file } = world(t);
  await normalize({ inRoot: root, log: () => {} });
  const later = new Date(Date.now() + 60000);
  utimesSync(file, later, later);
  const lines = [];
  const touched = await normalize({ inRoot: root, log: (l) => lines.push(l) });
  assert.equal(touched.types.npc.skipped, true);
  assert.ok(lines.includes("skip npc inputs unchanged (same content)"), lines.join("\n"));
  writeLines(file, [npc("Flesh Eaterr", "b")]);
  const changed = await normalize({ inRoot: root, log: () => {} });
  assert.equal(changed.types.npc.skipped, false);
  assert.equal(readLines(join(root, "store", "npc.jsonl"))[0].fields.name, "Flesh Eaterr");
});
