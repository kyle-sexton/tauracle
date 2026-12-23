import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { readCharacterState } from '../tools/character-state.mjs';
import { recordedDone } from './route-walk/run.mjs';

async function stateFrom(character) {
  const wtf = mkdtempSync(join(tmpdir(), 'tauracle-state-'));
  try {
    const saves = join(wtf, 'Account', 'ACCOUNT', 'Realm', 'Testchar', 'SavedVariables');
    mkdirSync(saves, { recursive: true });
    writeFileSync(
      join(saves, 'Tauracle.lua'),
      `TauracleCharacter = ${character}\nTauracleJournal = { entries = { { kind = "quest-xp", subject = "861" } } }\n`,
    );
    writeFileSync(
      join(saves, 'RXPGuides.lua'),
      'RXPCTrackingData = { profiles = { Default = { levels = { [12] = { quests = { Barrens = { [870] = {} } } } } } } }\n',
    );
    return await readCharacterState(wtf, 'Testchar');
  } finally {
    rmSync(wtf, { recursive: true, force: true });
  }
}

test('the finished quests the game listed replace the ones other records show', async () => {
  const state = await stateFrom('{ questsDone = { at = 5, ids = { 747, 861, 5151 } } }');
  assert.deepEqual(state.turnedIn.client, [747, 861, 5151]);
  assert.deepEqual(recordedDone(state), [747, 861, 5151]);
});

test('abandoned and red quests come as numbers in ascending order, and are empty when the save has none', async () => {
  const state = await stateFrom(
    '{ route = { abandoned = { [900] = true, [87] = true, [1000] = true }, red = { [12] = 1, [5] = 1 } } }',
  );
  assert.deepEqual(
    [state.abandoned, state.red],
    [
      [87, 900, 1000],
      [5, 12],
    ],
  );
  const none = await stateFrom('{}');
  assert.deepEqual([none.abandoned, none.red], [[], []]);
});

test('a character with no save file is named with the folder looked in and what to do', async () => {
  await assert.rejects(readCharacterState('no-such-wtf', 'Nobody'), {
    message:
      'no Tauracle save file for Nobody under no-such-wtf: log in with Tauracle enabled, then /reload',
  });
});

test('a save from before the game list falls back to the tracking and the Journal', async () => {
  const state = await stateFrom('{}');
  assert.equal(state.turnedIn.client, null);
  assert.deepEqual(recordedDone(state), [861, 870]);
});
