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

test('list rows handed in replace the list file', async (t) => {
  const s = setup(t);
  await s.run({ parser: 'v1', inputs: { lists: { npc: new Map([[157, row(157)]]) } } });
  assert.deepEqual(
    s.reads.map((r) => r.url),
    ['https://www.wowhead.com/forever/npc=157'],
  );
});
