// tools/forever/stale.mjs and `node tools/forever.mjs --report`'s stale section: per type the ids never fetched, the
// failures by class (transient: next run; permanent: failureRetryDays after the failure web.mjs recorded), and the last
// full re-check. Every count below is worked by hand from the files the sandbox writes.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { formatStale, staleOf } from '../tools/forever/stale.mjs';
import { slug } from '../tools/web.mjs';

const TOOL = join(import.meta.dirname, '..', 'tools', 'forever.mjs');
const write = (path, value) => {
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, typeof value === 'string' ? value : JSON.stringify(value));
};
const row = (id, envChange) => ({
  id,
  type: 'npc',
  source: 'wowhead-list',
  fields: { name: `n${id}`, ...(envChange && { envChange }) },
  hash: `h${id}`,
});

function world(t) {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-stale-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const root = join(dir, 'forever');
  write(
    join(root, 'out', 'wowhead-list', 'npc.jsonl'),
    [row(1, 'new'), row(2, 'unchanged'), row(3, 'updated'), row(4), row(5, 'unchanged')]
      .map((r) => `${JSON.stringify(r)}\n`)
      .join(''),
  );
  write(join(root, 'out', 'wowhead-list', 'manifest.json'), { types: { npc: { failed: [] } } });
  write(join(root, 'state', 'wowhead-list.json'), {
    types: { npc: { at: '2026-12-03T00:00:00.000Z' } },
  });
  write(join(root, 'state', 'wowhead-tooltip.json'), {
    types: {
      npc: { hashes: { 1: 'a', 2: 'b' }, fullAt: '2026-12-01T00:00:00.000Z', build: '1.60.1:aaaa' },
    },
  });
  write(join(root, 'out', 'wowhead-tooltip', 'manifest.json'), {
    types: {
      npc: {
        failed: [
          { id: 3, code: 'HTTP_503' },
          { id: 4, code: 'HTTP_404' },
        ],
      },
    },
  });
  const { host, name } = slug('https://nether.wowhead.com/forever/tooltip/npc/4');
  write(join(root, 'raw', 'wowhead-tooltip', '.index', host, `${name}.json`), {
    url: 'x',
    failure: { at: '2026-12-02T00:00:00.000Z', code: 'HTTP_404', reason: 'HTTP 404' },
  });
  write(join(root, 'state', 'wowhead-page.json'), {
    types: { npc: { ids: { 1: { pageHash: 'p' } } } },
  });
  write(join(root, 'out', 'wowhead-page', 'manifest.json'), {
    types: { npc: { failed: [{ id: 4, code: 'FIRECRAWL' }] } },
  });
  const overridesDir = join(dir, 'overrides');
  write(join(overridesDir, 'checked.json'), {
    30: {
      failed: {
        u1: { at: '2026-12-01T00:00:00.000Z', reason: 'HTTP 503', code: 'HTTP_503' },
        u2: { at: '2026-12-01T00:00:00.000Z', reason: 'HTTP 404', code: 'HTTP_404' },
      },
    },
  });
  return { root, overridesDir };
}

test('stale counts never-fetched ids, failures by class with their retry time, and the last full re-check', (t) => {
  const { root, overridesDir } = world(t);
  const stale = staleOf({ root, overridesDir, limits: { failureRetryDays: 7 } });
  assert.deepEqual(stale.types.npc.tooltip, {
    listed: 5,
    neverFetched: 1,
    failed: {
      transient: { count: 1 },
      permanent: {
        count: 1,
        from: '2026-12-09T00:00:00.000Z',
        to: '2026-12-09T00:00:00.000Z',
        nextRun: 0,
      },
    },
    lastFull: '2026-12-01T00:00:00.000Z',
    build: '1.60.1:aaaa',
  });
  assert.deepEqual(stale.types.npc.page, {
    candidates: 5,
    neverFetched: 3,
    failed: { transient: { count: 0 }, permanent: { count: 1, from: null, to: null, nextRun: 1 } },
  });
  assert.deepEqual(stale.types.npc.list, {
    lastComplete: '2026-12-03T00:00:00.000Z',
    failedSlices: 0,
  });
  assert.deepEqual(stale.consensus.failed, {
    transient: { count: 1 },
    permanent: {
      count: 1,
      from: '2026-12-08T00:00:00.000Z',
      to: '2026-12-08T00:00:00.000Z',
      nextRun: 0,
    },
  });
  assert.deepEqual(formatStale(stale), [
    'stale',
    '  npc tooltip: listed=5 never-fetched=1 failed transient=1 (next run) permanent=1 (after 2026-12-09T00:00:00.000Z) last-full=2026-12-01T00:00:00.000Z build=1.60.1:aaaa',
    '  npc page: candidates=5 never-fetched=3 failed transient=0 (next run) permanent=1 (1 next run)',
    '  npc list: last-complete=2026-12-03T00:00:00.000Z failed-slices=0',
    '  consensus: failed transient=1 (next run) permanent=1 (after 2026-12-08T00:00:00.000Z)',
  ]);
});

test('node tools/forever.mjs --report prints the stale section and exits 0, with or without a store', (t) => {
  const { root } = world(t);
  const text = execFileSync(process.execPath, [TOOL, '--report', '--out', root], {
    encoding: 'utf8',
  });
  assert.match(text, /^no store manifest/m);
  assert.match(text, /^stale$/m);
  assert.match(
    text,
    /^ {2}npc tooltip: listed=5 never-fetched=1 failed transient=1 \(next run\) permanent=1 \(after 2026-12-09T00:00:00\.000Z\)/m,
  );
  const json = JSON.parse(
    execFileSync(process.execPath, [TOOL, '--report', '--json', '--out', root], {
      encoding: 'utf8',
    }),
  );
  assert.equal(json.stale.types.npc.tooltip.neverFetched, 1);
});

test('without a Wowhead list the DB2 ids are listed, and a page failure waits out the window its cache record starts', (t) => {
  const { root, overridesDir } = world(t);
  write(join(root, 'out', 'db2', 'spell.jsonl'), '{"id":7}\n{"id":8}\n');
  write(join(root, 'state', 'wowhead-tooltip.json'), { types: { spell: { hashes: { 7: 'a' } } } });
  const { host, name } = slug('https://www.wowhead.com/forever/npc=4', 'html');
  write(join(root, 'raw', 'wowhead-page', '.index', host, `${name}.json`), {
    failure: { at: '2026-12-02T00:00:00.000Z', code: 'FIRECRAWL', reason: 'HTTP 404' },
  });
  const { types } = staleOf({ root, overridesDir, limits: { failureRetryDays: 7 } });
  assert.deepEqual([types.spell.tooltip.listed, types.spell.tooltip.neverFetched], [2, 1]);
  assert.deepEqual(types.npc.page.failed.permanent, {
    count: 1,
    from: '2026-12-09T00:00:00.000Z',
    to: '2026-12-09T00:00:00.000Z',
    nextRun: 0,
  });
});
