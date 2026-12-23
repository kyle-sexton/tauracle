import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { formatBoot, formatEntry, readBoot, readJournal } from '../tools/journal.mjs';
import { writeSnapshots } from '../tools/snapshot.mjs';

const wtfDir = join(import.meta.dirname, 'fixtures', 'wtf');

test('readJournal finds a character by name and returns its entries filtered by kind', async () => {
  const entries = await readJournal(wtfDir, 'Turok', { kind: 'quest-pins' });
  assert.equal(entries.length, 1);
  assert.equal(entries[0].data.count, 12);
});

test('readJournal fails clearly when the character has no save file', async () => {
  await assert.rejects(readJournal(wtfDir, 'Nobody', {}), /no Tauracle save file for Nobody/);
});

test('readBoot fails clearly when the character has no save file', async () => {
  await assert.rejects(readBoot(wtfDir, 'Nobody'), /no Tauracle save file for Nobody/);
});

test('formatEntry prints the subject then flattened key=value pairs', async () => {
  const [entry] = await readJournal(wtfDir, 'Turok', { kind: 'source-status' });
  assert.equal(
    formatEntry(entry),
    "source-status QuestieDB detail=quest:2 name=Sharptalon's Claw status=up",
  );
  const [pins] = await readJournal(wtfDir, 'Turok', { kind: 'quest-pins' });
  assert.equal(
    formatEntry(pins),
    'quest-pins map:1438 count=12 sample.id=2 sample.level=30 uiMapId=1438',
  );
});

test("formatEntry prints each of a route preview's three steps and their variant", () => {
  const entry = {
    kind: 'route-preview',
    subject: 'level:30',
    data: {
      level: 30,
      count: 3,
      source: 'Aggregate',
      variant: 'aggregate',
      s1: '28-29 Thousand Needles#1',
      s2: '28-29 Thousand Needles#2',
      s3: '28-29 Thousand Needles#4',
    },
  };
  assert.equal(
    formatEntry(entry),
    'route-preview level:30 count=3 level=30 s1=28-29 Thousand Needles#1 s2=28-29 Thousand Needles#2 ' +
      's3=28-29 Thousand Needles#4 source=Aggregate variant=aggregate',
  );
});

test('readBoot returns the last boot trace and the boot count, and formatBoot prints one step per line', async () => {
  const boot = await readBoot(wtfDir, 'Turok');
  assert.equal(boot.boots, 3);
  assert.deepEqual(formatBoot(boot), [
    'boots=3 steps=6',
    'Core\\Boot.lua',
    'Core\\Facade.lua',
    'missing:GatherNodes',
    'skipped-event:LEARNED_SPELL_IN_TAB',
    'events-wired',
    'addon-loaded',
  ]);
});

test('formatBoot says when no boot trace was saved', () => {
  assert.deepEqual(formatBoot({ boots: 0, steps: [] }), [
    'no boot trace saved: Tauracle code never reached its first frame',
  ]);
});

test('describeSnapshot lists level, scale, equipped items by slot and bag items by name', async () => {
  const { describeSnapshot } = await import('../tools/ask.mjs');
  const lines = describeSnapshot({
    subject: 'Turok',
    data: {
      level: 22,
      class: 'DRUID',
      scale: 'Feral (Damage)',
      equipped: {
        16: '|cff1eff00|Hitem:15268:0:0|h[Twin-bladed Axe]|h|r',
        5: '|cffffffff|Hitem:85:0|h[Dirty Leather Vest]|h|r',
      },
      bags: ['|cff1eff00|Hitem:6505:0|h[Crescent Staff]|h|r'],
    },
  });
  assert.deepEqual(lines, [
    'Turok level=22 class=DRUID scale=Feral (Damage)',
    'Equipped:',
    '  Chest: Dirty Leather Vest (85)',
    '  Main hand: Twin-bladed Axe (15268)',
    'Bags:',
    '  Crescent Staff (6505)',
  ]);
});

test('writeSnapshots turns dump-quests entries into one fixture file per map', async (t) => {
  const out = mkdtempSync(join(tmpdir(), 'tauracle-snap-'));
  t.after(() => rmSync(out, { recursive: true, force: true }));
  const entries = await readJournal(wtfDir, 'Turok', { kind: 'dump-quests' });
  assert.deepEqual(writeSnapshots(entries, out), ['1438.json']);
  const rows = JSON.parse(readFileSync(join(out, '1438.json'), 'utf8'));
  assert.equal(rows[0].name, "Sharptalon's Claw");
});
