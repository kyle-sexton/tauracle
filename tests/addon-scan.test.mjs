import { test } from 'node:test';
import assert from 'node:assert/strict';
import { join } from 'node:path';
import { AUTOMATION_APIS, SETUP_APIS, loadedFiles, scanActingCalls, scanLua52Features, scanSetupCalls } from '../tools/addon-scan.mjs';

const fixtures = join(import.meta.dirname, 'fixtures', 'scan');
const addonRoot = join(import.meta.dirname, '..', 'addon');
const names = (hits) => hits.map((h) => `${h.file}:${h.line}:${h.match}`);

test('loadedFiles follows the TOC and the XML files it loads, and skips missing files', () => {
  const files = loadedFiles(join(fixtures, 'BadAddon')).map((f) => f.replaceAll('\\', '/'));
  assert.deepEqual(files.map((f) => f.split('/scan/')[1]), ['BadAddon/Bad.lua', 'BadAddon/Unloaded/Ignored.xml']);
});

test('the acting-call scan finds calls and references, never comments or strings', () => {
  assert.deepEqual(names(scanActingCalls(fixtures)), [
    'BadAddon/Bad.lua:3:C_Container.UseContainerItem',
    'BadAddon/Bad.lua:4:GetQuestReward',
    'BadAddon/Bad.lua:8:TakeTaxiNode',
    'BadAddon/Bad.lua:9:TargetUnit',
    'BadAddon/Bad.lua:10:RunMacro',
    'BadAddon/Bad.lua:11:CastSpell',
    'BadAddon/Bad.lua:12:LootSlot',
  ]);
});

test('the Lua 5.1 lint finds 5.2+ features', () => {
  assert.deepEqual(names(scanLua52Features(fixtures)), [
    'BadAddon/Bad.lua:5://',
    'BadAddon/Bad.lua:6:goto',
    'BadAddon/Bad.lua:7:::label::',
  ]);
});

test('acting calls appear only in Core/ClientApi.lua, and only the quest automation the player allowed', () => {
  const hits = scanActingCalls(addonRoot);
  const outside = hits.filter((h) => h.file !== 'Tauracle/Core/ClientApi.lua' || !AUTOMATION_APIS.includes(h.match));
  assert.deepEqual(names(outside), []);
  assert.ok(hits.some((h) => h.match === 'AcceptQuest'), 'ClientApi wraps AcceptQuest');
  assert.ok(!AUTOMATION_APIS.includes('TakeTaxiNode') && !AUTOMATION_APIS.includes('CastSpell'), 'only quest automation is allowed');
});

test('no file any Tauracle addon loads uses a Lua 5.2+ feature', () => {
  assert.deepEqual(names(scanLua52Features(addonRoot)), []);
});

test('the setup-call scan finds raw macro, bar and binding calls outside ClientApi, never ClientApi wrappers', () => {
  assert.deepEqual(names(scanSetupCalls(fixtures)), [
    'BadAddon/Bad.lua:13:CreateMacro',
    'BadAddon/Bad.lua:14:PlaceAction',
  ]);
  for (const name of ['CreateMacro', 'EditMacro', 'PickupMacro', 'PlaceAction', 'SetBinding', 'SetBindingMacro', 'SaveBindings', 'GetComboPoints', 'C_CVar.SetCVar']) {
    assert.ok(SETUP_APIS.includes(name), name);
  }
});

test('macro, bar, binding, CVar and combo-point calls appear only in Core/ClientApi.lua', () => {
  const outside = scanSetupCalls(addonRoot).filter((h) => h.file !== 'Tauracle/Core/ClientApi.lua');
  assert.deepEqual(names(outside), []);
  assert.ok(scanSetupCalls(addonRoot).some((h) => h.match === 'CreateMacro'), 'ClientApi wraps CreateMacro');
});
