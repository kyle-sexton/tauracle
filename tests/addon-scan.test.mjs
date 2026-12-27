import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import {
  ACTING_APIS,
  AUTOMATION,
  CLIENT_API_DIR,
  forbiddenActingCalls,
  loadedFiles,
  SETUP_APIS,
  scanActingCalls,
  scanLua52Features,
  scanSetupCalls,
} from "../tools/addon-scan.mjs";
import { tempDir } from "./temp-dir.mjs";

const fixtures = join(import.meta.dirname, "fixtures", "scan");
const addonRoot = join(import.meta.dirname, "..", "addon");
const names = (hits) => hits.map((h) => `${h.file}:${h.line}:${h.match}`);

test("loadedFiles follows the TOC and the XML files it loads, and skips missing files", () => {
  const files = loadedFiles(join(fixtures, "BadAddon")).map((f) => f.replaceAll("\\", "/"));
  assert.deepEqual(
    files.map((f) => f.split("/scan/")[1]),
    ["BadAddon/Bad.lua", "BadAddon/Unloaded/Ignored.xml"],
  );
});

test("the acting-call scan finds calls, references, _G reads, quoted names and calls through another table, never comments or prose strings", () => {
  assert.deepEqual(names(scanActingCalls(fixtures)), [
    "BadAddon/Bad.lua:4:C_Container.UseContainerItem",
    "BadAddon/Bad.lua:5:GetQuestReward",
    "BadAddon/Bad.lua:9:TakeTaxiNode",
    "BadAddon/Bad.lua:10:TargetUnit",
    "BadAddon/Bad.lua:11:RunMacro",
    "BadAddon/Bad.lua:12:CastSpell",
    "BadAddon/Bad.lua:13:LootSlot",
    "BadAddon/Bad.lua:17:_G.CastSpellByName",
    'BadAddon/Bad.lua:18:"TakeTaxiNode"',
    'BadAddon/Bad.lua:19:"AcceptQuest"',
    'BadAddon/Bad.lua:20:"SelectOption"',
    "BadAddon/Bad.lua:21:_G.RunMacroText",
    "BadAddon/Bad.lua:22:c.UseContainerItem",
    "BadAddon/Bad.lua:23:f.UseContainerItem",
    "BadAddon/Bad.lua:24:g.CastSpellByName",
    "BadAddon/Bad.lua:24:g.TargetUnit",
    "BadAddon/Bad.lua:25:api.AbandonQuest",
    "BadAddon/Bad.lua:26:.GetQuestReward",
  ]);
});

test("the Lua 5.1 lint finds 5.2+ features", () => {
  assert.deepEqual(names(scanLua52Features(fixtures)), [
    "BadAddon/Bad.lua:6://",
    "BadAddon/Bad.lua:7:goto",
    "BadAddon/Bad.lua:8:::label::",
  ]);
});

test("each allowed automation call is an acting call mapped to a ClientApi file that exists", () => {
  assert.ok(Object.keys(AUTOMATION).length > 0);
  for (const [call, file] of Object.entries(AUTOMATION)) {
    assert.ok(ACTING_APIS.includes(call), `${call} is listed in apis`);
    assert.ok(file.startsWith(CLIENT_API_DIR), `${call} maps into ${CLIENT_API_DIR}`);
    assert.ok(existsSync(join(addonRoot, file)), `${file} exists`);
  }
  for (const call of ["C_GossipInfo.SelectOptionByIndex", "C_MerchantFrame.SellAllJunkItems"])
    assert.ok(ACTING_APIS.includes(call), call);
});

test("an allowed call is forbidden outside its file, and any _G, quoted or member shape is forbidden even inside it", () => {
  const own = AUTOMATION.AcceptQuest;
  const hit = (file, shape, name = "AcceptQuest") => ({
    file,
    line: 1,
    match: name,
    name,
    shape,
  });
  assert.deepEqual(forbiddenActingCalls([hit(own, "call")]), []);
  for (const bad of [
    hit("Tauracle/Core/ClientApi/Quests.lua", "call"),
    hit("Tauracle/Features/Automation/Service.lua", "call"),
    hit(own, "_G"),
    hit(own, "quoted"),
    hit(own, "member"),
    hit(own, "call", "C_Container.UseContainerItem"),
  ]) {
    assert.deepEqual(forbiddenActingCalls([bad]), [bad]);
  }
});

test("in a scanned addon, only the mapped calls from their own ClientApi file pass; an unmapped call there and a mapped call elsewhere fail", () => {
  const root = join(import.meta.dirname, "fixtures", "scan-mapped");
  const hits = scanActingCalls(root);
  assert.deepEqual(names(hits), [
    "Tauracle/Core/ClientApi/Automation.lua:4:TakeTaxiNode",
    "Tauracle/Core/ClientApi/Automation.lua:5:C_MerchantFrame.SellAllJunkItems",
    "Tauracle/Core/ClientApi/Automation.lua:6:C_Container.UseContainerItem",
    "Tauracle/Core/ClientApi/Quests.lua:4:TakeTaxiNode",
    "Tauracle/Core/ClientApi/Quests.lua:5:C_GossipInfo.SelectOption",
  ]);
  assert.deepEqual(names(forbiddenActingCalls(hits)), [
    "Tauracle/Core/ClientApi/Automation.lua:6:C_Container.UseContainerItem",
    "Tauracle/Core/ClientApi/Quests.lua:4:TakeTaxiNode",
    "Tauracle/Core/ClientApi/Quests.lua:5:C_GossipInfo.SelectOption",
  ]);
});

test("the route automations T18 approved map to the automation ClientApi file, and no item-use call is approved", () => {
  for (const call of [
    "TakeTaxiNode",
    "ConfirmBinder",
    "C_GossipInfo.SelectOption",
    "C_GossipInfo.SelectOptionByIndex",
    "C_MerchantFrame.SellAllJunkItems",
  ]) {
    assert.equal(AUTOMATION[call], "Tauracle/Core/ClientApi/Automation.lua", call);
  }
  for (const call of [
    "UseContainerItem",
    "C_Container.UseContainerItem",
    "UseItemByName",
    "UseAction",
  ])
    assert.equal(AUTOMATION[call], undefined, call);
});

test("no file any Tauracle addon loads makes an acting call AC10 forbids", () => {
  const hits = scanActingCalls(addonRoot);
  assert.deepEqual(names(forbiddenActingCalls(hits)), []);
  assert.ok(
    hits.some((h) => h.match === "AcceptQuest" && h.file === AUTOMATION.AcceptQuest),
    "ClientApi wraps AcceptQuest",
  );
});

test("no file any Tauracle addon loads uses a Lua 5.2+ feature", () => {
  assert.deepEqual(names(scanLua52Features(addonRoot)), []);
});

test("the setup-call scan finds raw macro, bar and binding calls outside ClientApi, never ClientApi wrappers", () => {
  assert.deepEqual(names(scanSetupCalls(fixtures)), [
    "BadAddon/Bad.lua:14:CreateMacro",
    "BadAddon/Bad.lua:15:PlaceAction",
  ]);
  for (const name of [
    "CreateMacro",
    "EditMacro",
    "PickupMacro",
    "PlaceAction",
    "SetBinding",
    "SetBindingMacro",
    "SaveBindings",
    "GetComboPoints",
    "C_CVar.SetCVar",
  ]) {
    assert.ok(SETUP_APIS.includes(name), name);
  }
});

test("macro, bar, binding, CVar and combo-point calls appear only in the ClientApi files", () => {
  const outside = scanSetupCalls(addonRoot).filter((h) => !h.file.startsWith(CLIENT_API_DIR));
  assert.deepEqual(names(outside), []);
  assert.ok(
    scanSetupCalls(addonRoot).some((h) => h.match === "CreateMacro"),
    "ClientApi wraps CreateMacro",
  );
});

function checkBoundaries(root) {
  const script = join(import.meta.dirname, "..", "tools", "addon-scan.mjs");
  return spawnSync(process.execPath, [script, root], { encoding: "utf8" });
}

function scanExample(t, lines) {
  const root = tempDir(t, "tauracle-boundaries-");
  const addon = join(root, "Tauracle");
  const files = {
    "Core/ClientApi/Base.lua": 'function api.Level() return UnitLevel("player") end',
    "Sources/Example/Adapter.lua":
      'ns.SourceAdapters.Example = { data = api.Global("TauracleData") }',
    "Features/Example/Service.lua": lines.join("\n"),
  };
  for (const [path, source] of Object.entries(files)) {
    mkdirSync(join(addon, path, ".."), { recursive: true });
    writeFileSync(join(addon, path), source);
  }
  writeFileSync(join(addon, "Tauracle.toc"), Object.keys(files).join("\n"));
  writeFileSync(join(addon, "Ignored.lua"), "UnitName('player')");
  return checkBoundaries(root);
}

test("the boundary scan allows wrappers, source ports, member names and Lua prose", (t) => {
  const result = scanExample(t, [
    "local api = ns.ClientApi",
    "local level = api.Level()",
    "local name = ns.ClientApi.PlayerName()",
    'local answer = ns.Sources:Ask("QuestSource", "Quest", id)',
    'local answers = ns.Sources:Answers("QuestSource", "Quest", id)',
    'local point = map:GetPlayerMapPosition("player")',
    "local row = store.GetItemInfo(id)",
    "local stamp = { time = api.Now(), date = api.Day() }",
    "local time = ns.ClientApi.Now(); local clock = function() return time end",
    "local function format(date) return date end",
    "do local UnitName = api.PlayerName; local value = UnitName() end",
    "if ns.Sources.byId[id] then ns.Sources:Probe(id) end",
    "local text = list['UnitName']",
    'local text = "UnitName() and ns.SourceAdapters"',
    "--[=[ UnitLevel()\n C_Map.GetBestMapForUnit() ]=]",
    'local note = [[_G["GetTime"]()]]',
  ]);
  assert.equal(result.status, 0, result.stderr);
});

test("raw game reads name the ClientApi fix at the loaded file and line", (t) => {
  const result = scanExample(t, [
    "-- a comment",
    'local name = UnitName("player")',
    "local map = C_Map . GetBestMapForUnit('player')",
    "local now = _G.GetTime()",
    'local level = _G["UnitLevel"]("player")',
    "local item = C_Item['GetItemInfo'](id)",
    "local health = UnitHealth",
    "local quests = C_QuestLog",
    'local text = "name " .. UnitName("target")',
    "do local UnitName = api.PlayerName; local value = UnitName() end",
    "local player = UnitName('player')",
    "local time = time()",
    "local count = quests.GetNumQuestLogEntries()",
  ]);
  assert.equal(result.status, 1);
  for (const [index, name] of [
    "UnitName",
    "C_Map",
    "GetTime",
    "UnitLevel",
    "C_Item",
    "UnitHealth",
    "C_QuestLog",
    "UnitName",
    null,
    "UnitName",
    "time",
  ].entries()) {
    const line = result.stderr
      .split("\n")
      .find((s) => s.includes(`Features/Example/Service.lua:${index + 2}:`));
    if (name === null) assert.equal(line, undefined);
    else assert.ok(line?.includes(name) && line.includes("Core/ClientApi/"), result.stderr);
  }
});

test("features must ask the port instead of reading the adapter or its backing data", (t) => {
  const result = scanExample(t, [
    "local adapter = ns.SourceAdapters.Example",
    'local source = ns.Sources.byId["Example"].provides.QuestSource',
    "local quests = TauracleData.quests",
    'local db = api.Global("TauracleQuestieDB")',
    'local adapters = ns["SourceAdapters"]',
    "local db = ns.SettingsAdapters.AceDB",
    `local data = api.Global(${" ".repeat(90)}"TauracleData")`,
  ]);
  assert.equal(result.status, 1);
  assert.match(result.stderr, /Service.lua:6: .*ns.Settings:Get/);
  for (const n of [1, 2, 3, 4, 5, 7]) {
    const line = result.stderr
      .split("\n")
      .find((s) => s.includes(`Features/Example/Service.lua:${n}:`));
    assert.ok(line?.includes("ns.Sources:Ask"), result.stderr);
  }
});

test("all loaded addon files respect the ClientApi and source port boundaries", () => {
  const result = checkBoundaries(addonRoot);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /checked [1-9]\d* Lua files/i);
});
