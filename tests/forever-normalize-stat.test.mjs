// tools/forever/normalize.mjs fast skip: a type whose input files (each source's JSONL and manifest, and for quests
// the game record and QuestieDB dumps) keep the size and modification time recorded at its last merge is skipped
// without reading them; a touched file is hashed again, and a merge follows only when its content changed.

import assert from "node:assert/strict";
import {
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  statSync,
  utimesSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";

import { normalize } from "../tools/forever/normalize.mjs";

function world(t) {
  const root = mkdtempSync(join(tmpdir(), "tauracle-normalize-stat-"));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const dir = join(root, "out", "wowhead-list");
  mkdirSync(dir, { recursive: true });
  const file = join(dir, "npc.jsonl");
  writeFileSync(
    file,
    `${JSON.stringify({ id: 3, type: "npc", source: "wowhead-list", fields: { name: "Flesh Eater" }, hash: "a" })}\n`,
  );
  writeFileSync(
    join(dir, "manifest.json"),
    JSON.stringify({ source: "wowhead-list", types: { npc: { expected: 1 } } }),
  );
  return { root, file };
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
  writeFileSync(
    file,
    `${JSON.stringify({ id: 3, type: "npc", source: "wowhead-list", fields: { name: "Flesh Eaterr" }, hash: "b" })}\n`,
  );
  const changed = await normalize({ inRoot: root, log: () => {} });
  assert.equal(changed.types.npc.skipped, false);
  assert.equal(
    JSON.parse(readFileSync(join(root, "store", "npc.jsonl"), "utf8")).fields.name,
    "Flesh Eaterr",
  );
});
