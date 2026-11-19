import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { accountSavePath, acknowledgeDump, readDump, writeQuestData } from '../tools/snapshot.mjs';

// A finished dump in the shape Features/Quests/Dump.lua saves, as the game writes the account save file.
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

function wtfWith(source) {
  const wtf = mkdtempSync(join(tmpdir(), 'taur-wtf-'));
  const dir = join(wtf, 'Account', '12345#1', 'SavedVariables');
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, 'Tauracle.lua'), source);
  mkdirSync(join(wtf, 'Account', '12345#1', 'Moonshade', 'Turok-Earthwalker', 'SavedVariables'), { recursive: true });
  return wtf;
}

test('the account-wide save file holds the dump', async () => {
  const wtf = wtfWith(DUMP);
  const file = accountSavePath(wtf);
  assert.equal(file, join(wtf, 'Account', '12345#1', 'SavedVariables', 'Tauracle.lua'));
  const dump = await readDump(file);
  assert.equal(dump.state, 'done');
  assert.equal(accountSavePath(mkdtempSync(join(tmpdir(), 'taur-empty-'))), null);
});

test('--all writes one file per map with its quests and its NPCs, each NPC with only that map\'s points', async () => {
  const dump = await readDump(accountSavePath(wtfWith(DUMP)));
  const out = mkdtempSync(join(tmpdir(), 'taur-quests-'));
  assert.deepEqual(writeQuestData(dump, out), ['1412.json', '1413.json']);
  assert.deepEqual(readdirSync(out).sort(), ['1412.json', '1413.json']);
  const map = JSON.parse(readFileSync(join(out, '1412.json'), 'utf8'));
  assert.equal(map.uiMapId, 1412);
  assert.deepEqual(map.quests.map((q) => q.id), [10]);
  assert.deepEqual(map.npcs, [{ id: 300, name: 'Boar', maxLevel: 5, rank: 0, points: [{ uiMapId: 1412, x: 0.4, y: 0.4 }] }]);
});

test('a dump still running is refused, so no half dump becomes route data', async () => {
  const dump = await readDump(accountSavePath(wtfWith('TauracleDump = { ["schema"] = 1, ["state"] = "running" }')));
  assert.throws(() => writeQuestData(dump, mkdtempSync(join(tmpdir(), 'taur-quests-'))), /not finished/);
});

test('the acknowledgement replaces the dump in the save file, and the addon clears it at the next login', async () => {
  const file = accountSavePath(wtfWith(DUMP));
  acknowledgeDump(file);
  assert.deepEqual(await readDump(file), { schema: 1, ack: true });
});
