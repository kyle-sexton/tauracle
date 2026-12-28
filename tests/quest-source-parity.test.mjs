import assert from "node:assert/strict";
import { existsSync, mkdirSync, readdirSync, writeFileSync } from "node:fs";
import { basename, join } from "node:path";
import { test } from "node:test";

import { addonRoot, loadConfig } from "../tools/config.mjs";
import { questParity } from "../tools/data/quests-parity.mjs";
import { skipIf } from "./skip-if.mjs";
import { tempDir } from "./temp-dir.mjs";

function installedQuestieDB() {
  try {
    const dir = join(loadConfig().wowRoot, "Interface", "AddOns");
    return existsSync(join(dir, "QuestieDB")) ? dir : null;
  } catch {
    return null;
  }
}

const addonsDir = installedQuestieDB();
const zones = join(addonRoot, "Tauracle_Data", "Zones.lua");
const skip = addonsDir
  ? existsSync(zones)
    ? false
    : "no addon/Tauracle_Data/Zones.lua"
  : "no installed QuestieDB (tauracle.config.json wowRoot)";

for (const faction of ["Horde", "Alliance"]) {
  test(
    `every method answers as QuestieDB did for a sample of ${faction} quests and the NPCs and items they name`,
    skipIf(skip, 300_000),
    async () => {
      const { compared, differences, maps } = await questParity({
        addonsDir,
        faction,
        every: 7,
        zones,
      });
      assert.ok(compared > 5000, `compared ${compared}`);
      assert.deepEqual(differences.slice(0, 10), []);
      for (const [uiMapId, { a, b }] of Object.entries(maps))
        assert.equal(b, a, `quests on map ${uiMapId}`);
    },
  );
}

test("a QuestieDB that does not load leaves no temporary folder behind", async (t) => {
  const root = tempDir(t, "parity-load-");
  const temp = join(root, "temp");
  mkdirSync(temp);
  mkdirSync(join(temp, "fixture-keep"));
  for (const key of ["TMPDIR", "TEMP", "TMP"]) {
    const before = process.env[key];
    t.after(() => {
      if (before === undefined) delete process.env[key];
      else process.env[key] = before;
    });
    process.env[key] = temp;
  }
  await t.test("the failed load leaves the input fixture intact", async (child) => {
    const fixture = tempDir(child, "fixture-");
    writeFileSync(join(fixture, "Zones.lua"), "");
    await assert.rejects(
      questParity({
        addonsDir: join(fixture, "AddOns"),
        zones: join(fixture, "Zones.lua"),
      }),
      { code: "ENOENT" },
    );
    assert.deepEqual(new Set(readdirSync(temp)), new Set(["fixture-keep", basename(fixture)]));
  });
  assert.deepEqual(readdirSync(temp), ["fixture-keep"]);
});
