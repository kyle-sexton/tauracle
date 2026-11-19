import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cpSync, mkdtempSync, readdirSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { checkSources, disableSources, restoreSources } from '../tools/sources.mjs';

const REPLACED = ['Questie', 'GatherLite', 'WhatsTraining', 'Pawn', 'RXPGuides'];
const fixture = join(import.meta.dirname, 'fixtures', 'wtf');

function sandbox(t) {
  const wtf = mkdtempSync(join(tmpdir(), 'tauracle-wtf-'));
  t.after(() => rmSync(wtf, { recursive: true, force: true }));
  cpSync(fixture, wtf, { recursive: true });
  return wtf;
}

const turok = (wtf) => join(wtf, 'Account', '1', 'Realm', 'Turok-Earthwalker');

test('check counts replaced originals still enabled, a missing entry counting as enabled', (t) => {
  const wtf = sandbox(t);
  const rows = checkSources(wtf, REPLACED);
  const byName = Object.fromEntries(rows.map((r) => [r.character, r]));
  assert.deepEqual(byName['Turok-Earthwalker'].enabled, ['GatherLite', 'Pawn', 'Questie', 'RXPGuides']);
  assert.deepEqual(byName['Sarkus-Moonshade'].enabled, []);
});

test('disable turns off only the replaced originals and leaves every other line as it was', (t) => {
  const wtf = sandbox(t);
  disableSources(wtf, REPLACED, '2026-11-18T22-00-00Z');
  const text = readFileSync(join(turok(wtf), 'AddOns.txt'), 'utf8');
  assert.match(text, /^Baganator: enabled\r$/m);
  assert.match(text, /^QuestieDB: enabled\r$/m);
  assert.match(text, /^Questie: disabled\r$/m);
  assert.match(text, /^Pawn: disabled\r$/m);
  assert.deepEqual(checkSources(wtf, REPLACED).flatMap((r) => r.enabled), []);
});

test('running disable twice keeps the first backup, and restore brings the original back byte for byte', (t) => {
  const wtf = sandbox(t);
  const original = readFileSync(join(turok(wtf), 'AddOns.txt'));
  disableSources(wtf, REPLACED, '2026-11-18T22-00-00Z');
  disableSources(wtf, REPLACED, '2026-11-19T08-00-00Z');
  const backups = readdirSync(turok(wtf)).filter((f) => f.startsWith('AddOns.txt.tauracle-backup-'));
  assert.deepEqual(backups, ['AddOns.txt.tauracle-backup-2026-11-18T22-00-00Z']);
  restoreSources(wtf);
  assert.deepEqual(readFileSync(join(turok(wtf), 'AddOns.txt')), original);
});
