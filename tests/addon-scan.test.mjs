import assert from "node:assert/strict";
import { existsSync } from "node:fs";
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
  const hit = (file, shape, name = "AcceptQuest") => ({ file, line: 1, match: name, name, shape });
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
