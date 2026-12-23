// tools/forever/pages.mjs on a day nothing changed: a page already parsed by the same parser is kept from the last
// output without opening its cached copy; a parser change parses every cached page again (no network either way);
// list and tooltip inputs handed in by the pipeline are used instead of their files.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { runPages } from '../tools/forever/pages.mjs';

const html = readFileSync(
  join(import.meta.dirname, 'fixtures', 'forever', 'wowhead-page', 'npc-157.html'),
  'utf8',
).replace(/^--[^\n]*\n/, '');
const row = (id) => ({
  id,
  type: 'npc',
  source: 'wowhead-list',
  fields: { name: `npc ${id}`, envChange: 'updated' },
  hash: `h${id}`,
});

function setup(t) {
  const out = mkdtempSync(join(tmpdir(), 'forever-pages-reuse-'));
  t.after(() => rmSync(out, { recursive: true, force: true }));
  mkdirSync(join(out, 'out', 'wowhead-list'), { recursive: true });
  writeFileSync(
    join(out, 'out', 'wowhead-list', 'npc.jsonl'),
    [row(157), row(999)].map((r) => `${JSON.stringify(r)}\n`).join(''),
  );
  const reads = [];
  const fetchEntity = Object.assign(
    async (url, { fresh = false } = {}) => {
      reads.push({ url, fresh });
      return { html, via: reads.length > 2 ? 'cache' : 'firecrawl', hash: `p-${url}` };
    },
    { spent: { network: 0, firecrawl: 0 } },
  );
  const run = (extra = {}) =>
    runPages({
      types: ['npc'],
      fetchEntity,
      outDir: out,
      log: () => {},
      now: () => new Date('2026-12-04T04:00:00Z'),
      ...extra,
    });
  return { out, reads, run };
}

test('an unchanged day opens no cached page; a new parser re-parses each from the cache', async (t) => {
  const s = setup(t);
  await s.run({ parser: 'v1' });
  assert.equal(s.reads.length, 2);
  const before = readFileSync(join(s.out, 'out', 'wowhead-page', 'npc.jsonl'), 'utf8');
  const second = await s.run({ parser: 'v1' });
  assert.equal(s.reads.length, 2, 'no page opened');
  assert.equal(readFileSync(join(s.out, 'out', 'wowhead-page', 'npc.jsonl'), 'utf8'), before);
  assert.deepEqual(second.types.npc.via, { reused: 2 });
  await s.run({ parser: 'v2' });
  assert.deepEqual(
    s.reads.slice(2).map((r) => r.fresh),
    [false, false],
    'parsed again from the cache, never a fresh read',
  );
});

test('a parser change over part of the pages leaves the rest to be parsed on the next run', async (t) => {
  const s = setup(t);
  await s.run({ parser: 'v1' });
  await s.run({ parser: 'v2', ids: { lo: 157, hi: 158 } });
  assert.equal(s.reads.length, 3);
  await s.run({ parser: 'v2' });
  assert.deepEqual(
    s.reads.slice(3).map((r) => r.url),
    ['https://www.wowhead.com/forever/npc=999'],
  );
  await s.run({ parser: 'v2' });
  assert.equal(s.reads.length, 4);
});

test('list rows handed in replace the list file', async (t) => {
  const s = setup(t);
  await s.run({ parser: 'v1', inputs: { lists: { npc: new Map([[157, row(157)]]) } } });
  assert.deepEqual(
    s.reads.map((r) => r.url),
    ['https://www.wowhead.com/forever/npc=157'],
  );
});

test('a spent limit is logged once and its pages are missing, as an uncached one is; any other error is a failure', async (t) => {
  const s = setup(t);
  const lines = [];
  const codes = { 2: 'BUDGET', 3: 'FLOOR', 4: 'CACHE_MISS', 5: 'HTTP_500' };
  const fetchEntity = async (url) => {
    const code = codes[url.split('=').pop()];
    if (code) throw Object.assign(new Error(`no ${code}`), { code });
    return { html, via: url.endsWith('=157') ? 'cache' : 'firecrawl', hash: 'p' };
  };
  const ids = [1, 2, 3, 4, 5, 157];
  const { stopped, types } = await s.run({
    parser: 'v1',
    fetchEntity,
    concurrency: 1,
    log: (line) => lines.push(line),
    inputs: { lists: { npc: new Map(ids.map((id) => [id, row(id)])) } },
  });
  assert.equal(stopped, 'BUDGET');
  assert.deepEqual(types.npc.missing, [2, 3, 4]);
  assert.deepEqual(lines, [
    'stopped npc code=BUDGET reason="no BUDGET" (cached pages are still read)',
    'failed npc id=5 code=HTTP_500 reason="no HTTP_500"',
    'done npc expected=6 collected=2 missing=3 via=firecrawl:1,cache:1 failed=1 credits=0',
  ]);
});
