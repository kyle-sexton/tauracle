import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { buildInventory } from '../tools/inventory.mjs';

const fixtures = join(import.meta.dirname, 'fixtures', 'inventory');
const inventory = buildInventory(join(fixtures, 'AddOns'), join(fixtures, 'WTF'));
const entry = (name) => inventory.find((e) => e.name === name);

test('one entry per addon folder', () => {
  assert.deepEqual(
    inventory.map((e) => e.name),
    ['AlphaHelper', 'BetaMap', 'GammaLib'],
  );
});

test('each toc reports its Interface values and whether 16001 is among them', () => {
  assert.deepEqual(entry('AlphaHelper').tocs, [
    { file: 'AlphaHelper.toc', interfaces: [16001], has16001: true },
  ]);
  assert.deepEqual(entry('BetaMap').tocs, [
    { file: 'BetaMap.toc', interfaces: [11507], has16001: false },
    { file: 'BetaMap_Mainline.toc', interfaces: [110200], has16001: false },
  ]);
  assert.equal(entry('BetaMap').supports16001, false);
  assert.deepEqual(entry('GammaLib').tocs, [
    { file: 'GammaLib.toc', interfaces: [11507], has16001: false },
    { file: 'GammaLib_Camelot.toc', interfaces: [11507, 16001], has16001: true },
  ]);
  assert.equal(entry('GammaLib').supports16001, true);
});

test('license names the file and the first license it names, or none found', () => {
  assert.deepEqual(entry('AlphaHelper').license, { file: 'LICENSE.txt', name: 'MIT License' });
  assert.deepEqual(entry('GammaLib').license, {
    file: 'LICENSE.md',
    name: 'GNU General Public License v3',
  });
  assert.equal(entry('BetaMap').license, 'none found');
});

test('per-character state comes from each AddOns.txt, matched without case, unlisted kept apart', () => {
  assert.deepEqual(entry('AlphaHelper').characters, {
    'TestRealm/Alicechar': 'enabled',
    'TestRealm/Bobchar': 'disabled',
  });
  assert.deepEqual(entry('BetaMap').characters, {
    'TestRealm/Alicechar': 'disabled',
    'TestRealm/Bobchar': 'not listed',
  });
  assert.deepEqual(entry('GammaLib').characters, {
    'TestRealm/Alicechar': 'not listed',
    'TestRealm/Bobchar': 'not listed',
  });
});

test('acting calls in loaded code are listed per addon; comments and strings are not calls', () => {
  assert.deepEqual(entry('AlphaHelper').actingCalls, {
    found: true,
    hits: [{ file: 'Core.lua', line: 3, match: 'AcceptQuest' }],
  });
  assert.deepEqual(entry('BetaMap').actingCalls, { found: false, hits: [] });
});

test('toc metadata, embedded libraries and the TOC-loaded file count', () => {
  const alpha = entry('AlphaHelper');
  assert.equal(alpha.title, 'Alpha Helper');
  assert.equal(alpha.notes, 'Suggests the next quest.');
  assert.equal(alpha.version, '1.2.3');
  assert.equal(alpha.author, 'Ann Example');
  assert.deepEqual(alpha.dependencies, { required: ['GammaLib'], optional: [] });
  assert.deepEqual(alpha.savedVariables, ['AlphaDB']);
  assert.deepEqual(alpha.savedVariablesPerCharacter, ['AlphaCharDB', 'AlphaCharCache']);
  assert.deepEqual(alpha.libraries, ['CallbackHandler-1.0', 'LibStub']);
  assert.equal(alpha.loadedFileCount, 2);
  const beta = entry('BetaMap');
  assert.deepEqual(beta.dependencies, { required: [], optional: ['AlphaHelper'] });
  assert.equal(beta.version, null);
  assert.deepEqual(beta.libraries, []);
  assert.equal(beta.loadedFileCount, 1);
});

test('a toc header limited to other game types gives way to the one Forever (camelot) loads', () => {
  assert.deepEqual(entry('GammaLib').savedVariables, ['GammaForeverDB', 'GammaShared']);
});

test('metadata comes from a 16001 toc before the folder-named one', () => {
  assert.equal(entry('GammaLib').version, '2.0-forever');
});

test('a toc with a leading UTF-8 BOM still reads its first header line', (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-inv-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const addons = join(dir, 'AddOns');
  const wtf = join(dir, 'WTF');
  mkdirSync(join(addons, 'BomAddon'), { recursive: true });
  mkdirSync(wtf, { recursive: true });
  writeFileSync(
    join(addons, 'BomAddon', 'BomAddon.toc'),
    '\uFEFF## Interface: 16001\n## Title: Bom Addon\n',
  );
  const [addon] = buildInventory(addons, wtf);
  assert.deepEqual(addon.tocs, [{ file: 'BomAddon.toc', interfaces: [16001], has16001: true }]);
  assert.equal(addon.title, 'Bom Addon');
});
