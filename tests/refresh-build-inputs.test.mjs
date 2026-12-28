import assert from "node:assert/strict";
import { existsSync, mkdirSync, readFileSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { copyBuildInputs } from "../tools/refresh-run.mjs";
import { write } from "./refresh-sandbox.mjs";
import { tempDir } from "./temp-dir.mjs";

test("a repair gets the build, its data and the game folder, but no web page and no key", (t) => {
  const dir = tempDir(t, "tauracle-inputs-");
  const [from, to] = [join(dir, "main"), join(dir, "lane")];
  const given = [
    "addon/Tauracle_Data/Zones.lua",
    "data/forever/store/npc.jsonl",
    "data/quests/Horde/1.json",
    "data/live/research/druid-feral.json",
    "data/web-cache/.raw/wago.tools/UiMap.html",
  ];
  const withheld = [
    "addon/Tauracle/Generated/Plan.lua",
    "data/web-cache/www.icy-veins.com/a.md",
    "data/web-cache/.raw/www.wowhead.com/b.html",
    "data/forever/raw/wowhead-page/c.html",
    "data/refresh.json",
  ];
  for (const f of [...given, ...withheld]) write(join(from, f), "x");
  write(join(from, "tauracle.config.json"), { wowRoot: "C:/wow", foreverdb: { apiKey: "canary" } });
  mkdirSync(to);
  copyBuildInputs(to, from);
  for (const f of given) assert.ok(existsSync(join(to, f)), f);
  for (const f of withheld) assert.ok(!existsSync(join(to, f)), f);
  assert.deepEqual(JSON.parse(readFileSync(join(to, "tauracle.config.json"), "utf8")), {
    wowRoot: "C:/wow",
  });
});

test("a repair gets a copy of a linked addon folder, so its edits stay in its worktree", (t) => {
  const dir = tempDir(t, "tauracle-linked-");
  const [from, to, source] = [join(dir, "main"), join(dir, "lane"), join(dir, "source")];
  write(join(source, "Zones.lua"), "original");
  mkdirSync(join(from, "addon"), { recursive: true });
  symlinkSync(source, join(from, "addon", "Tauracle_Data"), "junction");
  mkdirSync(to);
  copyBuildInputs(to, from);
  writeFileSync(join(to, "addon", "Tauracle_Data", "Zones.lua"), "edited");
  assert.equal(readFileSync(join(source, "Zones.lua"), "utf8"), "original");
});
