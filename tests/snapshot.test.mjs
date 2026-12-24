import assert from "node:assert/strict";
import { mkdirSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { readGlobals } from "../tools/lua.mjs";
import { SOURCE_FILES, TAURACLE_FILES } from "../tools/questie.mjs";
import {
  accountSavePath,
  acknowledgeDump,
  copyDumpInputs,
  readDump,
  writeQuestData,
} from "../tools/snapshot.mjs";
import { tempDir } from "./temp-dir.mjs";

const DUMP = String.raw`
TauracleDump = {
  ["schema"] = 1, ["state"] = "done", ["rows"] = 3,
  ["quests"] = {
    [10] = { ["id"] = 10, ["name"] = "Kill boars", ["starts"] = { { ["uiMapId"] = 1412, ["x"] = 0.5, ["y"] = 0.5 } }, ["objectives"] = {} },
    [11] = { ["id"] = 11, ["name"] = "Elsewhere", ["starts"] = { { ["uiMapId"] = 1413, ["x"] = 0.1, ["y"] = 0.1 } }, ["objectives"] = {} },
  },
  ["npcs"] = {
    [300] = { ["id"] = 300, ["name"] = "Boar", ["maxLevel"] = 5, ["rank"] = 0,
      ["points"] = { { ["uiMapId"] = 1412, ["x"] = 0.4, ["y"] = 0.4 }, { ["uiMapId"] = 1413, ["x"] = 0.9, ["y"] = 0.9 } } },
  },
  ["maps"] = {
    [1412] = { ["quests"] = { 10 }, ["npcs"] = { 300 } },
    [1413] = { ["quests"] = { 11 }, ["npcs"] = { 300 } },
  },
}
`;

function wtfWith(t, source) {
  const wtf = tempDir(t, "taur-wtf-");
  const dir = join(wtf, "Account", "12345#1", "SavedVariables");
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, "Tauracle.lua"), source);
  mkdirSync(join(wtf, "Account", "12345#1", "Realm", "Turok-Realm", "SavedVariables"), {
    recursive: true,
  });
  return wtf;
}

test("the account-wide save file holds the dump", async (t) => {
  const wtf = wtfWith(t, DUMP);
  const file = accountSavePath(wtf);
  assert.equal(file, join(wtf, "Account", "12345#1", "SavedVariables", "Tauracle.lua"));
  const dump = await readDump(file);
  assert.equal(dump.state, "done");
  assert.equal(accountSavePath(tempDir(t, "taur-empty-")), null);
});

test("--all writes one file per map with its quests and its NPCs, each NPC with only that map's points", async (t) => {
  const dump = await readDump(accountSavePath(wtfWith(t, DUMP)));
  const out = tempDir(t, "taur-quests-");
  assert.deepEqual(writeQuestData(dump, out), ["1412.json", "1413.json"]);
  assert.deepEqual(readdirSync(out).sort(), ["1412.json", "1413.json"]);
  const map = JSON.parse(readFileSync(join(out, "1412.json"), "utf8"));
  assert.equal(map.uiMapId, 1412);
  assert.deepEqual(
    map.quests.map((q) => q.id),
    [10],
  );
  assert.deepEqual(map.npcs, [
    { id: 300, name: "Boar", maxLevel: 5, rank: 0, points: [{ uiMapId: 1412, x: 0.4, y: 0.4 }] },
  ]);
});

test("a dump still running is refused, so no half dump becomes route data", async (t) => {
  const dump = await readDump(
    accountSavePath(wtfWith(t, 'TauracleDump = { ["schema"] = 1, ["state"] = "running" }')),
  );
  const out = tempDir(t, "taur-quests-");
  assert.throws(() => writeQuestData(dump, out), /not finished/);
});

test("the acknowledgement replaces the dump in the save file, and the addon clears it at the next login", async (t) => {
  const file = accountSavePath(wtfWith(t, DUMP));
  acknowledgeDump(file);
  assert.deepEqual(await readDump(file), { schema: 1, ack: true });
});

test("the acknowledgement keeps the account settings saved beside the dump, as the game writes them", async (t) => {
  const save = [
    "",
    "TauracleDump = {",
    '["quests"] = {',
    "[10] = {",
    '["id"] = 10,',
    "},",
    "},",
    "}",
    "TauracleAccountSettings = {",
    '["goal"] = "fast",',
    "}",
    "",
  ].join("\r\n");
  const file = accountSavePath(wtfWith(t, save));
  acknowledgeDump(file);
  const saved = await readGlobals(readFileSync(file, "utf8"), [
    "TauracleDump",
    "TauracleAccountSettings",
  ]);
  assert.deepEqual(saved, {
    TauracleDump: { schema: 1, ack: true },
    TauracleAccountSettings: { goal: "fast" },
  });
});

test("--all keeps beside the dump every adapter file the headless loader runs, as the game loaded it, and the QuestieDB version", (t) => {
  const addons = tempDir(t, "taur-addons-");
  const adapterFiles = [...TAURACLE_FILES, ...SOURCE_FILES];
  for (const file of adapterFiles) {
    mkdirSync(join(addons, "Tauracle", file, ".."), { recursive: true });
    writeFileSync(join(addons, "Tauracle", file), `-- ${file} as loaded`);
  }
  const pinned = tempDir(t, "taur-ref-");
  copyDumpInputs(pinned, addons, "1.1.10");
  for (const file of adapterFiles)
    assert.equal(readFileSync(join(pinned, "Tauracle", file), "utf8"), `-- ${file} as loaded`);
  assert.equal(readFileSync(join(pinned, "questiedb.txt"), "utf8"), "1.1.10\n");

  const unversioned = tempDir(t, "taur-ref-");
  copyDumpInputs(unversioned, addons);
  assert.ok(
    !readdirSync(unversioned).includes("questiedb.txt"),
    "no version file when the install version is unknown",
  );
});
