import assert from "node:assert/strict";
import { cpSync, existsSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { laterPhaseQuests } from "../tools/questie-phases.mjs";
import {
  questiePolicy,
  readRXPTrainerList,
  vendorFiles,
  vendorGatherLite,
  vendorLibs,
} from "../tools/vendor.mjs";
import { tempDir } from "./temp-dir.mjs";

const addonsDir = join(import.meta.dirname, "fixtures", "vendor", "AddOns");

function run(t) {
  const out = tempDir(t, "tauracle-vendor-");
  vendorFiles(addonsDir, out);
  return out;
}

function addonsCopy(t) {
  const dir = tempDir(t, "tauracle-addons-");
  cpSync(addonsDir, dir, { recursive: true });
  return dir;
}

test("QuestieDB is copied as Tauracle_QuestieDB with a manifest the game will load", (t) => {
  const out = run(t);
  const dir = join(out, "Tauracle_QuestieDB");
  assert.ok(existsSync(join(dir, "Tauracle_QuestieDB.toc")));
  assert.ok(!existsSync(join(dir, "QuestieDB_Forever.toc")));
  assert.ok(!existsSync(join(dir, "QuestieDB_Camelot.toc")));
  const toc = readFileSync(join(dir, "Tauracle_QuestieDB.toc"), "utf8");
  assert.match(toc, /^## IconTexture: Interface\\AddOns\\Tauracle_QuestieDB\\icons\\/m);
  assert.match(toc, /^## X-Quest-2-S: oQOBGT\+x$/m);
  assert.ok(existsSync(join(dir, "src", "config.lua")));
});

test("the QuestieDB copy publishes its own global and leaves LibQuestieDB and QuestDB to the original", (t) => {
  const out = run(t);
  const api = readFileSync(join(out, "Tauracle_QuestieDB", "src", "api.lua"), "utf8");
  assert.match(api, /^_G\.TauracleQuestieDB = LibQuestieDB$/m);
  assert.doesNotMatch(api, /^\s*_G\.(Get)?LibQuestieDB\s*=/m);
  assert.doesNotMatch(api, /^\s*_G\[entityType\.name/m);
});

test("the map-pin libraries are LibStub libraries renamed so they never share another addon's instance", (t) => {
  const out = run(t);
  const dir = join(out, "Tauracle", "Vendor", "Libs", "HereBeDragons");
  const core = readFileSync(join(dir, "HereBeDragons-2.0.lua"), "utf8");
  const pins = readFileSync(join(dir, "HereBeDragons-Pins-2.0.lua"), "utf8");
  assert.match(core, /"HereBeDragonsTauracle-2\.0"/);
  assert.match(pins, /"HereBeDragonsTauracle-Pins-2\.0"/);
  assert.match(pins, /LibStub\("HereBeDragonsTauracle-2\.0"\)/);
  assert.doesNotMatch(core + pins, /"HereBeDragons-/);
});

test("a map library that is not a LibStub library (Questie's QuestieLoader module) is refused", (t) => {
  const dir = addonsCopy(t);
  writeFileSync(
    join(dir, "RXPGuides", "libs", "HereBeDragons", "HereBeDragons-2.0.lua"),
    'local HereBeDragons = QuestieLoader:CreateModule("HBD")\n',
  );
  assert.throws(
    () => vendorLibs(dir, join(dir, "out")),
    /HereBeDragons-2\.0\.lua is not a LibStub library/,
  );
});

test("the map-pin libraries are copied into Tauracle/Vendor/Libs", (t) => {
  const out = run(t);
  for (const file of [
    "LibStub/LibStub.lua",
    "CallbackHandler-1.0/CallbackHandler-1.0.lua",
    "HereBeDragons/HereBeDragons-2.0.lua",
    "HereBeDragons/HereBeDragons-Pins-2.0.lua",
  ]) {
    assert.ok(existsSync(join(out, "Tauracle", "Vendor", "Libs", file)), file);
  }
});

test("AceDB, AceGUI and the mainline AceConfig are copied into Tauracle/Vendor/Libs, without the edit-box widgets", (t) => {
  const out = run(t);
  const libs = join(out, "Tauracle", "Vendor", "Libs");
  for (const file of [
    "AceDB-3.0/AceDB-3.0.lua",
    "AceGUI-3.0/AceGUI-3.0.lua",
    "AceGUI-3.0/widgets/AceGUIContainer-BlizOptionsGroup.lua",
    "AceGUI-3.0/widgets/AceGUIWidget-CheckBox.lua",
    "AceConfig-3.0/AceConfig-3.0.lua",
    "AceConfig-3.0/AceConfigDialog-3.0/AceConfigDialog-3.0.lua",
  ]) {
    assert.ok(existsSync(join(libs, file)), file);
  }
  assert.match(
    readFileSync(
      join(libs, "AceConfig-3.0", "AceConfigDialog-3.0", "AceConfigDialog-3.0.lua"),
      "utf8",
    ),
    /fixture mainline AceConfigDialog/,
  );
  assert.ok(!existsSync(join(libs, "AceGUI-3.0", "widgets", "AceGUIWidget-EditBox.lua")));
  assert.ok(!existsSync(join(libs, "mainline")));
});

test("Ace3's license travels with the Ace copies, and a missing one is refused", (t) => {
  const out = run(t);
  assert.deepEqual(
    readFileSync(join(out, "Tauracle", "Vendor", "Libs", "Ace3-LICENSE.txt")),
    readFileSync(join(addonsDir, "GatherLite", "scripts", "libraries", "Ace3-LICENSE.txt")),
  );
  const dir = addonsCopy(t);
  rmSync(join(dir, "GatherLite", "scripts", "libraries", "Ace3-LICENSE.txt"));
  assert.throws(() => vendorLibs(dir, join(dir, "out")), /Ace3-LICENSE\.txt is missing/);
});

test("of GatherLite only the icons and the MIT license are copied, never its GPL route navigation", async (t) => {
  assert.ok(existsSync(join(addonsDir, "GatherLite", "plugins", "routes", "navigation")));
  const out = tempDir(t, "tauracle-vendor-");
  await vendorGatherLite(addonsDir, out);
  assert.deepEqual(readdirSync(join(out, "Tauracle", "Vendor", "GatherLite")).toSorted(), [
    "LICENSE",
    "icons",
  ]);
});

test("an RXPGuides trainer list with another header is refused with what to update", async (t) => {
  const dir = tempDir(t, "tauracle-vendor-");
  cpSync(join(addonsDir, "RXPGuides"), dir, { recursive: true });
  const file = join(dir, "DB", "forever", "spells.lua");
  writeFileSync(
    file,
    readFileSync(file, "utf8").replace("local _, addon = ...", "local name, addon = ..."),
  );
  await assert.rejects(readRXPTrainerList(dir), /spells\.lua .*update tools\/vendor\.mjs/);
});

test("a quest of a Forever content phase after the active one, or of an event that is off, is blacklisted", async () => {
  const { blacklist } = await questiePolicy(join(addonsDir, "Questie"));
  assert.deepEqual(blacklist, {
    1374: true,
    6804: true,
    7462: true,
    9085: true,
    78124: "map",
    78132: true,
  });
});

test("the quests of the content phases after the active one are read from Questie, none where it has no phase list", async () => {
  assert.deepEqual(await laterPhaseQuests(join(addonsDir, "Questie")), [6804]);
  assert.deepEqual(await laterPhaseQuests(join(addonsDir, "QuestieDB")), []);
});
