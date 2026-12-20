// tools/forever.mjs: --report reads the store manifest and prints per type expected (the largest source total),
// collected, per-source counts, missing ids, single-source ids, hidden-in-client and conflicts by field; --run runs the
// collectors cheapest first, then normalize and the report, logging each step.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { formatReport, reportOf, runForever } from '../tools/forever.mjs';
import { normalize } from '../tools/forever/normalize.mjs';

const TOOL = join(import.meta.dirname, '..', 'tools', 'forever.mjs');
const rec = (source, id, fields) => ({ id, type: 'item', source, fields, hash: 'h' });

function sandbox(t) {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-forever-report-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return dir;
}

function writeSource(root, source, records, manifestType) {
  const dir = join(root, 'out', source);
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, 'item.jsonl'), `${records.map((r) => JSON.stringify(r)).join('\n')}\n`);
  writeFileSync(
    join(dir, 'manifest.json'),
    JSON.stringify({ source, types: { item: manifestType } }),
  );
}

/**
 * db2 says 7 items exist (2 hidden in the client) and has 1-3; the list says 4 and has 2-4; the tooltip has 3, failed
 * 9 (no source has it) and 2 (db2 and the list have it). By hand: collected 4 (1-4), expected max(7, 4) = 7, missing
 * max(1 named id, 7 - 4) = 3, single-source 1 (db2 only) and 4 (list only), not in the client 1 (id 4).
 */
function world(root) {
  writeSource(
    root,
    'db2',
    [rec('db2', 1, { name: 'A' }), rec('db2', 2, { name: 'B' }), rec('db2', 3, { name: 'C' })],
    { expected: 7, collected: 3, hiddenInClient: 2 },
  );
  writeSource(
    root,
    'wowhead-list',
    [
      rec('wowhead-list', 2, { name: 'B' }),
      rec('wowhead-list', 3, { name: 'Cee' }),
      rec('wowhead-list', 4, { name: 'D' }),
    ],
    { expected: 4, collected: 3 },
  );
  writeSource(root, 'wowhead-tooltip', [rec('wowhead-tooltip', 3, { name: 'C' })], {
    expected: 4,
    collected: 1,
    missing: [2, 9],
    failed: [
      { id: 9, code: 'HTTP_404' },
      { id: 2, code: 'HTTP_500' },
    ],
  });
}

test('the report counts expected, collected, missing, single-source, hidden and conflicts per type', async (t) => {
  const root = sandbox(t);
  world(root);
  await normalize({ inRoot: root, outRoot: root, log: () => {} });
  const manifest = JSON.parse(readFileSync(join(root, 'store', 'manifest.json'), 'utf8'));
  const [item] = reportOf(manifest).types;
  assert.equal(item.type, 'item');
  assert.deepEqual(
    {
      expected: item.expected,
      collected: item.collected,
      missingCount: item.missingCount,
      singleSource: item.singleSource,
      hiddenInClient: item.hiddenInClient,
      notInClient: item.notInClient,
    },
    {
      expected: 7,
      collected: 4,
      missingCount: 3,
      singleSource: 2,
      hiddenInClient: 2,
      notInClient: 1,
    },
  );
  assert.deepEqual(item.expectedBy, { db2: 7, 'wowhead-list': 4, 'wowhead-tooltip': 4 });
  assert.deepEqual(item.bySource, { db2: 3, 'wowhead-list': 3, 'wowhead-tooltip': 1 });
  assert.deepEqual(item.singleSourceBy, { db2: 1, 'wowhead-list': 1 });
  assert.deepEqual(item.missing, [
    { id: 9, reasons: ['wowhead-tooltip HTTP_404', 'wowhead-tooltip missing'] },
  ]);
  assert.deepEqual(item.conflicts, { name: 1 });
});

test('the text report lists at most 20 missing ids per type', () => {
  const missing = Array.from({ length: 25 }, (_, i) => ({
    id: i + 1,
    reasons: ['wowhead-tooltip HTTP_404'],
  }));
  const manifest = {
    types: {
      npc: {
        expected: 30,
        expectedBy: { 'wowhead-list': 30 },
        collected: 5,
        bySource: { 'wowhead-list': 5 },
        singleSource: 5,
        singleSourceBy: { 'wowhead-list': 5 },
        conflicts: {},
        hiddenInClient: null,
        notInClient: null,
        missing,
        missingCount: 25,
      },
    },
  };
  const text = formatReport(reportOf(manifest));
  assert.match(
    text,
    /^npc expected=30 collected=5 missing=25 single=5 hidden=- notInClient=- conflicts=0$/m,
  );
  assert.doesNotMatch(text, /formatting only/, 'no formatting-only line for a type without any');
  manifest.types.npc.formatOnly = { name: 2, spawns: 5 };
  assert.match(
    formatReport(reportOf(manifest)),
    /^ {2}formatting only by field \(not conflicts\): spawns=5 name=2$/m,
  );
  const ids = /missing ids \(first 20 of 25\): (.*)$/m.exec(text)[1].split(', ');
  assert.deepEqual(
    [ids.length, ids[0], ids[19]],
    [20, '1 (wowhead-tooltip HTTP_404)', '20 (wowhead-tooltip HTTP_404)'],
  );
});

test('node tools/forever.mjs --report --json prints the report and exits 0; with no store it says so and exits 0', async (t) => {
  const root = sandbox(t);
  const empty = execFileSync(process.execPath, [TOOL, '--report', '--out', root], {
    encoding: 'utf8',
  });
  assert.match(empty, /no store manifest/);
  world(root);
  await normalize({ inRoot: root, outRoot: root, log: () => {} });
  const json = JSON.parse(
    execFileSync(process.execPath, [TOOL, '--report', '--json', '--out', root], {
      encoding: 'utf8',
    }),
  );
  assert.deepEqual(
    [json.types[0].type, json.types[0].collected, json.types[0].missingCount],
    ['item', 4, 3],
  );
  const text = execFileSync(process.execPath, [TOOL, '--report', '--out', root], {
    encoding: 'utf8',
  });
  assert.match(
    text,
    /^item expected=7 collected=4 missing=3 single=2 hidden=2 notInClient=1 conflicts=1$/m,
  );
});

test('--run runs build, db2, lists, tooltips, pages, foreverdb, normalize, report in order; a failed step does not stop the rest', async (t) => {
  const root = sandbox(t);
  const ran = [];
  const logPath = join(root, '.work', 'forever-run.log');
  const code = await runForever({
    logPath,
    exec: async (step) => {
      ran.push(step);
      return step === 'lists' ? 1 : 0;
    },
    normalize: async () => {
      ran.push('normalize');
    },
    report: async () => {
      ran.push('report');
    },
    log: () => {},
  });
  assert.deepEqual(ran, [
    'build',
    'db2',
    'lists',
    'tooltips',
    'pages',
    'foreverdb',
    'normalize',
    'report',
  ]);
  assert.equal(code, 1);
  const log = readFileSync(logPath, 'utf8');
  assert.match(log, /step lists exit=1/);
  assert.match(log, /run done failed=lists/);
});
