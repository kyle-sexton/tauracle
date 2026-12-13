// The committed overrides and the consensus CLI's --dry-run.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { SOURCES as CONSENSUS_SOURCES, routeIds, stableJson } from '../tools/consensus.mjs';

const root = join(import.meta.dirname, '..');
const overridesPath = join(root, 'data', 'overrides', 'quests.json');
const SOURCES = new Set(Object.keys(CONSENSUS_SOURCES));

test('every override in data/overrides/quests.json cites a source: a known source, a page, url or file, a date, the other values', () => {
  const overrides = JSON.parse(readFileSync(overridesPath, 'utf8'));
  const fields = Object.entries(overrides).flatMap(([quest, f]) => Object.entries(f).map(([field, o]) => ({ quest, field, o })));
  assert.ok(fields.length > 0, 'the quest 30 overrides are committed');
  for (const { quest, field, o } of fields) {
    const at = `quest ${quest} ${field}`;
    assert.ok(SOURCES.has(o.source) && o.source !== 'questie', `${at}: source ${o.source}`);
    const cites = [/^(quest|item|npc|object)=\d+$/.test(o.page ?? ''), /^https:\/\/api\.foreverdb\.net\/\S+$/.test(o.url ?? ''), typeof o.file === 'string' && o.file.length > 0];
    assert.equal(cites.filter(Boolean).length, 1, `${at}: one page, url or file`);
    assert.match(o.checkedAt ?? '', /^\d{4}-\d{2}-\d{2}T/, `${at}: checkedAt`);
    assert.equal(typeof o.others, 'object', `${at}: others`);
    assert.notEqual(o.value, undefined, `${at}: value`);
  }
});

test('a client patch that moved a map does not stop the consensus: the route\'s quest ids need no map frame', () => {
  const compile = (addons, maps, { frames } = {}) => {
    if (frames !== null) throw new Error('map 1412 is typed as 2479.167 in tools/route.mjs and the client has 2480');
    return { guides: [{ steps: [{ elements: [{ kind: 'accept', questId: 752 }, { kind: 'turnin', questId: -30 }] }] }] };
  };
  assert.deepEqual(routeIds('AddOns', [], {}, compile), [30, 752]);
});

test('the committed overrides are in the deterministic form the tool writes', () => {
  const text = readFileSync(overridesPath, 'utf8');
  assert.equal(text, stableJson(JSON.parse(text)));
});

test('quest 30 has no objectives override, and both pendant halves carry their Wowhead item sources', () => {
  const q = JSON.parse(readFileSync(overridesPath, 'utf8'))[30];
  assert.equal(q.objectives, undefined, 'the game log in data/observed/quests.json lists only the Pendant of the Sea Lion, as QuestieDB does, and the game outranks Wowhead');
  for (const [item, objects] of [[15882, [177790, 177844]], [15883, [177792, 177794]]]) {
    const o = q[`itemSource:${item}`];
    assert.equal(o.source, 'wowhead', `itemSource:${item}`);
    assert.deepEqual(o.value.map((x) => x.id), objects, `itemSource:${item}: the Strange Lockboxes on its Wowhead item page`);
  }
});

/**
 * Runs the CLI for quest 30 over the fixture QuestieDB in a temp folder; returns { out, outDir }. Every input path is in
 * that folder (an empty page cache, no ForeverDB output unless `extra` names one), so a machine's git-ignored
 * data/web-cache and data/forever never reach it.
 */
function runCli(t, extra) {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-consensus-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const fixtures = join(root, 'tests', 'fixtures', 'consensus');
  const questie = join(dir, 'QuestieDB');
  mkdirSync(join(questie, 'support', 'Forever', 'Zones'), { recursive: true });
  writeFileSync(join(questie, 'QuestieDB.toc'), '## Version: 1.1.10\n');
  writeFileSync(join(questie, 'support', 'Forever', 'Zones', 'areaIdToUiMapId.lua'), readFileSync(join(fixtures, 'questie-zones.lua'), 'utf8'));
  mkdirSync(join(dir, 'quests'));
  writeFileSync(join(dir, 'quests', '1450.json'), JSON.stringify({ uiMapId: 1450, quests: JSON.parse(readFileSync(join(fixtures, 'questie-quests.json'), 'utf8')).quests }));
  writeFileSync(join(dir, 'config.json'), '{}');
  const outDir = join(dir, 'overrides');
  const out = execFileSync(process.execPath, [join(root, 'tools', 'consensus.mjs'), '--quest', '30',
    '--config', join(dir, 'config.json'), '--questie', questie, '--data', join(dir, 'quests'), '--observed', join(dir, 'none.json'), '--out', outDir,
    '--web-cache', join(dir, 'web-cache'), '--foreverdb', join(dir, 'no-foreverdb'), ...extra],
  { encoding: 'utf8', timeout: 120000 });
  return { out, outDir };
}

test('ForeverDB comes from the collector\'s output (--foreverdb), skipped with one line when there is none', (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-consensus-fdb-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const rec = (type, id, fields) => JSON.stringify({ id, type, source: 'foreverdb', fields, hash: 'h' });
  writeFileSync(join(dir, 'quest.jsonl'), `${rec('quest', 30, { seenInForever: true, starts: [{ kind: 'npc', id: 11799 }] })}\n`);
  writeFileSync(join(dir, 'npc.jsonl'), `${rec('npc', 11799, { spawns: [{ uiMapId: 1450, x: 36.52, y: 40.1 }] })}\n`);
  const read = runCli(t, ['--dry-run', '--foreverdb', dir]);
  assert.match(read.out, /^quest=30 page=none sources=questie,foreverdb /m);
  assert.doesNotMatch(read.out, /skipped source=foreverdb/);
  const none = runCli(t, ['--dry-run', '--foreverdb', join(dir, 'missing')]);
  assert.match(none.out, /^skipped source=foreverdb reason="no ForeverDB quests from tools\/forever\/foreverdb.mjs"$/m);
  assert.match(none.out, /^quest=30 page=none sources=questie /m);
});

test('--dry-run writes nothing; the same run without it writes quests.json and checked.json', (t) => {
  const dry = runCli(t, ['--dry-run']);
  assert.match(dry.out, /^dry-run: wrote nothing$/m);
  assert.match(dry.out, /^done quests=1 /m);
  assert.equal(existsSync(dry.outDir), false);
  const wet = runCli(t, ['--cache-only']);
  assert.match(wet.out, /^wrote /m);
  assert.ok(existsSync(join(wet.outDir, 'quests.json')) && existsSync(join(wet.outDir, 'checked.json')));
});
