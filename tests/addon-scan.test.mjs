import { test } from 'node:test';
import assert from 'node:assert/strict';
import { join } from 'node:path';
import { loadedFiles, scanActingCalls, scanLua52Features } from '../tools/addon-scan.mjs';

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
  ]);
});

test('the Lua 5.1 lint finds 5.2+ features', () => {
  assert.deepEqual(names(scanLua52Features(fixtures)), [
    'BadAddon/Bad.lua:5://',
    'BadAddon/Bad.lua:6:goto',
    'BadAddon/Bad.lua:7:::label::',
  ]);
});

test('no file any Tauracle addon loads calls an acting API', () => {
  assert.deepEqual(names(scanActingCalls(addonRoot)), []);
});

test('no file any Tauracle addon loads uses a Lua 5.2+ feature', () => {
  assert.deepEqual(names(scanLua52Features(addonRoot)), []);
});
