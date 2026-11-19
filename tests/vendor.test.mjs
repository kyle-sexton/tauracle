import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { vendorAll } from '../tools/vendor.mjs';
import { readGlobals } from '../tools/lua.mjs';

const addonsDir = join(import.meta.dirname, 'fixtures', 'vendor', 'AddOns');

function run(t) {
  const out = mkdtempSync(join(tmpdir(), 'tauracle-vendor-'));
  t.after(() => rmSync(out, { recursive: true, force: true }));
  return { out, report: vendorAll(addonsDir, out) };
}

test('QuestieDB is copied as Tauracle_QuestieDB with a manifest the game will load', (t) => {
  const { out } = run(t);
  const dir = join(out, 'Tauracle_QuestieDB');
  assert.ok(existsSync(join(dir, 'Tauracle_QuestieDB.toc')));
  assert.ok(!existsSync(join(dir, 'QuestieDB_Forever.toc')));
  assert.ok(!existsSync(join(dir, 'QuestieDB_Camelot.toc')));
  const toc = readFileSync(join(dir, 'Tauracle_QuestieDB.toc'), 'utf8');
  assert.match(toc, /^## IconTexture: Interface\\AddOns\\Tauracle_QuestieDB\\icons\\/m);
  assert.match(toc, /^## X-Quest-2-S: oQOBGT\+x$/m);
  assert.ok(existsSync(join(dir, 'src', 'config.lua')));
});

test('the QuestieDB copy publishes its own global and leaves LibQuestieDB and QuestDB to the original', (t) => {
  const { out } = run(t);
  const api = readFileSync(join(out, 'Tauracle_QuestieDB', 'src', 'api.lua'), 'utf8');
  assert.match(api, /^_G\.TauracleQuestieDB = LibQuestieDB$/m);
  assert.doesNotMatch(api, /^\s*_G\.LibQuestieDB\s*=/m);
  assert.doesNotMatch(api, /^\s*_G\[entityType\.name/m);
});

test('the copied map-pin libraries are renamed so they never share Questie\'s instance', (t) => {
  const { out } = run(t);
  const pins = readFileSync(join(out, 'Tauracle', 'Vendor', 'Libs', 'HereBeDragons', 'HereBeDragons-Pins-2.0.lua'), 'utf8');
  assert.match(pins, /"HereBeDragonsTauracle-Pins-2\.0"/);
  assert.match(pins, /LibStub\("HereBeDragonsTauracle-2\.0"\)/);
  assert.doesNotMatch(pins, /HereBeDragonsQuestie/);
});

test('the map-pin libraries are copied into Tauracle/Vendor/Libs', (t) => {
  const { out } = run(t);
  for (const file of ['LibStub/LibStub.lua', 'CallbackHandler-1.0/CallbackHandler-1.0.lua', 'HereBeDragons/HereBeDragons-2.0.lua', 'HereBeDragons/HereBeDragons-Pins-2.0.lua']) {
    assert.ok(existsSync(join(out, 'Tauracle', 'Vendor', 'Libs', file)), file);
  }
});

test('the area-to-map table is generated with overrides applied', async (t) => {
  const { out } = run(t);
  const source = readFileSync(join(out, 'Tauracle', 'Vendor', 'Zones', 'AreaToUiMap.lua'), 'utf8');
  const { ns } = await readGlobals(`ns = {}\nlocal chunk = assert(load([==[${source}]==]))\nchunk("Tauracle", ns)`, ['ns']);
  assert.deepEqual(ns.AreaToUiMap, { 0: 0, 1: 1426, 12: 1453, 141: 1438 });
});

test('the report names each source and its version', (t) => {
  const { report } = run(t);
  assert.deepEqual(report.map((r) => `${r.source}:${r.version}`), ['QuestieDB:contract-4', 'Questie-Libs:copied', 'QuestieDB-Zones:3-areas']);
});
