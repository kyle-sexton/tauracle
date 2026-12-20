import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cpSync, mkdtempSync, readdirSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';
import { checkSources, disableRefusal, disableSources, restoreSources } from '../tools/sources.mjs';

const REPLACED = ['Questie', 'GatherLite', 'WhatsTraining', 'Pawn', 'RXPGuides'];
const fixture = join(import.meta.dirname, 'fixtures', 'wtf');

function sandbox(t) {
  const wtf = mkdtempSync(join(tmpdir(), 'tauracle-wtf-'));
  t.after(() => rmSync(wtf, { recursive: true, force: true }));
  cpSync(fixture, wtf, { recursive: true });
  return wtf;
}

const turok = (wtf) => join(wtf, 'Account', '1', 'Realm', 'Turok-Realm');

test('check counts replaced originals still enabled, a missing entry counting as enabled', (t) => {
  const wtf = sandbox(t);
  const rows = checkSources(wtf, REPLACED);
  const byName = Object.fromEntries(rows.map((r) => [r.character, r]));
  assert.deepEqual(byName['Turok-Realm'].enabled, ['GatherLite', 'Pawn', 'Questie', 'RXPGuides']);
  assert.deepEqual(byName['Alicechar-Realm'].enabled, []);
});

test('disable turns off only the replaced originals and leaves every other line as it was', (t) => {
  const wtf = sandbox(t);
  disableSources(wtf, REPLACED, '2026-11-18T22-00-00Z');
  const text = readFileSync(join(turok(wtf), 'AddOns.txt'), 'utf8');
  assert.match(text, /^Baganator: enabled\r$/m);
  assert.match(text, /^QuestieDB: enabled\r$/m);
  assert.match(text, /^Questie: disabled\r$/m);
  assert.match(text, /^Pawn: disabled\r$/m);
  assert.deepEqual(
    checkSources(wtf, REPLACED).flatMap((r) => r.enabled),
    [],
  );
});

test('running disable twice keeps the first backup, and restore brings the original back byte for byte', (t) => {
  const wtf = sandbox(t);
  const original = readFileSync(join(turok(wtf), 'AddOns.txt'));
  disableSources(wtf, REPLACED, '2026-11-18T22-00-00Z');
  disableSources(wtf, REPLACED, '2026-11-19T08-00-00Z');
  const backups = readdirSync(turok(wtf)).filter((f) =>
    f.startsWith('AddOns.txt.tauracle-backup-'),
  );
  assert.deepEqual(backups, ['AddOns.txt.tauracle-backup-2026-11-18T22-00-00Z']);
  restoreSources(wtf);
  assert.deepEqual(readFileSync(join(turok(wtf), 'AddOns.txt')), original);
});

const tool = join(import.meta.dirname, '..', 'tools', 'sources.mjs');
const parityFixtures = join(import.meta.dirname, 'fixtures', 'parity');

test('--disable --addon Pawn against a fixture WTF folder is refused by a failing parity check and changes nothing', (t) => {
  const wtf = sandbox(t);
  const before = readFileSync(join(turok(wtf), 'AddOns.txt'));
  const parity = join(import.meta.dirname, 'fixtures', 'parity-open');
  const run = spawnSync(
    process.execPath,
    [tool, '--disable', '--addon', 'Pawn', '--wtf', wtf, '--parity', parity],
    { encoding: 'utf8' },
  );
  assert.equal(run.status, 1);
  assert.match(
    run.stderr,
    /refused: node tools\/parity\.mjs --check Pawn fails: 1 high or medium rows are still todo/,
  );
  assert.deepEqual(readFileSync(join(turok(wtf), 'AddOns.txt')), before);
  assert.deepEqual(
    readdirSync(turok(wtf)).filter((f) => f.includes('backup')),
    [],
  );
});

test('--disable without --addon is refused; addons go off one at a time', (t) => {
  const wtf = sandbox(t);
  const run = spawnSync(process.execPath, [tool, '--disable', '--wtf', wtf], { encoding: 'utf8' });
  assert.equal(run.status, 1);
  assert.match(run.stderr, /--disable needs --addon <name>/);
});

test('an addon may be turned off only when it is replaced and its ledger exists and passes', () => {
  const replaced = ['Done', 'Open', 'Backlog', 'NoLedger'];
  assert.equal(disableRefusal('Done', replaced, parityFixtures), null);
  assert.equal(
    disableRefusal('Backlog', replaced, parityFixtures),
    null,
    'a backlog ledger never blocks',
  );
  assert.match(
    disableRefusal('Open', replaced, parityFixtures),
    /parity\.mjs --check Open fails: 2 high or medium rows/,
  );
  assert.match(disableRefusal('NoLedger', replaced, parityFixtures), /has no parity ledger/);
  assert.match(
    disableRefusal('Baganator', replaced, parityFixtures),
    /not in data\/sources\.json replaced/,
  );
});

test('disabling one addon leaves the other replaced addons as they were', (t) => {
  const wtf = sandbox(t);
  disableSources(wtf, ['GatherLite'], '2026-11-19T10-00-00Z');
  const text = readFileSync(join(turok(wtf), 'AddOns.txt'), 'utf8');
  assert.match(text, /^GatherLite: disabled\r$/m);
  assert.match(text, /^Questie: enabled\r$/m);
});

test('--check lists Questie, QuestieDB and QuestieTrace as replaced, so a re-enabled one shows as a duplicate', (t) => {
  const wtf = sandbox(t);
  const { replaced } = JSON.parse(
    readFileSync(join(import.meta.dirname, '..', 'data', 'sources.json'), 'utf8'),
  );
  for (const name of ['Questie', 'QuestieDB', 'QuestieTrace'])
    assert.ok(replaced.includes(name), name);
  const run = spawnSync(process.execPath, [tool, '--check', '--wtf', wtf], { encoding: 'utf8' });
  assert.equal(run.status, 0);
  assert.match(
    run.stdout,
    /^character=Turok-Realm duplicates=\d+ enabled=.*\bQuestie,QuestieDB\b/m,
  );
});
