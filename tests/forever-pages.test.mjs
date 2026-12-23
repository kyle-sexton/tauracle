// tools/forever/pages.mjs: which entity pages it reads, and that it never pays twice for a page. Pages go through the
// real tools/web.mjs fetchPage over temp dirs; plain requests are refused (as www.wowhead.com does) and firecrawl
// serves the trimmed real pages in tests/fixtures/forever/wowhead-page. Loot values are the fixture's, worked by hand
// in forever-wowhead-parse.test.mjs.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync, writeFileSync, mkdirSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { listFetcher } from '../tools/forever/lists.mjs';
import { isPageOf, needsFetch, pageFetcher, runPages } from '../tools/forever/pages.mjs';

const dir = join(import.meta.dirname, 'fixtures', 'forever', 'wowhead-page');
const page = (name) => readFileSync(join(dir, name), 'utf8').replace(/^--[^\n]*\n/, '');
const PAGES = {
  'npc=157': page('npc-157.html'),
  'npc=999': page('npc-157.html'),
  'object=119': page('object-119.html'),
};

const listRow = (type, id, envChange, labels = []) => ({
  id,
  type,
  source: 'wowhead-list',
  fields: {
    name: `${type} ${id}`,
    envChange,
    ...(labels.length && { extra: { envChangeLabels: labels } }),
  },
  hash: 'h',
});

test('every listed entity is read once, again only when envChange or the tooltip changes', () => {
  const updated = listRow('npc', 1, 'updated', ['vendor_changed']);
  assert.equal(needsFetch(undefined, listRow('npc', 1, 'unchanged'), undefined), 'never-fetched');
  assert.equal(needsFetch(undefined, updated, undefined), 'never-fetched');
  assert.equal(needsFetch(undefined, listRow('npc', 1, 'new'), undefined), 'never-fetched');
  assert.equal(needsFetch(undefined, listRow('npc', 1, 'unconfirmed'), undefined), 'never-fetched');
  const entry = { envKey: '["updated",["vendor_changed"]]', tooltipHash: 'aaa', pageHash: 'p' };
  assert.equal(needsFetch(entry, updated, 'aaa'), null);
  assert.equal(
    needsFetch(entry, listRow('npc', 1, 'updated', ['vendor_changed', 'loot_changed']), 'aaa'),
    'envChange',
  );
  assert.equal(needsFetch(entry, listRow('npc', 1, 'new'), 'aaa'), 'envChange');
  assert.equal(needsFetch(entry, updated, 'bbb'), 'tooltip');
  assert.equal(
    needsFetch({ ...entry, tooltipHash: undefined }, updated, 'bbb'),
    null,
    'a tooltip first seen after the fetch is no change',
  );
});

function setup(t) {
  const root = mkdtempSync(join(tmpdir(), 'forever-pages-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const out = join(root, 'forever');
  const calls = [];
  const opts = {
    cacheRoot: join(root, 'md'),
    rawCacheRoot: join(out, 'raw', 'wowhead-page'),
    ledgerPath: join(root, 'refresh.json'),
    now: () => new Date('2026-12-04T04:00:00Z'),
    limits: { dailyCap: null, researchBudget: null, floor: 0, failureRetryDays: 7, hosts: {} },
    plain: async () => ({ status: 403, text: 'Forbidden' }),
    firecrawl: async (url) => {
      calls.push(url.replace('https://www.wowhead.com/forever/', ''));
      return PAGES[url.split('/').pop()];
    },
    remainingCredits: async () => 1e6,
  };
  const writeList = (type, rows) => {
    mkdirSync(join(out, 'out', 'wowhead-list'), { recursive: true });
    writeFileSync(
      join(out, 'out', 'wowhead-list', `${type}.jsonl`),
      rows.map((r) => `${JSON.stringify(r)}\n`).join(''),
    );
  };
  const run = (max, extra = {}) =>
    runPages({
      types: ['npc', 'object'],
      fetchEntity: pageFetcher(opts, { sharedRawRoot: join(root, 'shared'), max }),
      outDir: out,
      now: opts.now,
      log: () => {},
      ...extra,
    });
  return { root, out, calls, opts, writeList, run };
}

test('a --max that is no number is refused by both paid readers instead of lifting the cap', () => {
  for (const fetcher of [pageFetcher, listFetcher])
    for (const max of [Number('ten'), -1]) assert.throws(() => fetcher({}, { max }), /--max/);
});

test('--max bounds the pages read; a rerun reads only what is left, and a third run reads nothing', async (t) => {
  const s = setup(t);
  s.writeList('npc', [
    listRow('npc', 157, 'updated', ['loot_changed']),
    listRow('npc', 999, 'unchanged'),
  ]);
  s.writeList('object', [listRow('object', 119, 'new')]);

  const first = await s.run(2);
  assert.deepEqual([...s.calls].sort(), ['npc=157', 'npc=999']);
  assert.equal(first.stopped, 'BUDGET');
  let manifest = JSON.parse(
    readFileSync(join(s.out, 'out', 'wowhead-page', 'manifest.json'), 'utf8'),
  );
  assert.deepEqual(
    [manifest.types.npc.expected, manifest.types.npc.collected, manifest.types.npc.missingCount],
    [2, 2, 0],
  );
  assert.deepEqual(
    [
      manifest.types.object.expected,
      manifest.types.object.collected,
      manifest.types.object.missing,
    ],
    [1, 0, [119]],
  );

  await s.run(5);
  assert.deepEqual([...s.calls].sort(), ['npc=157', 'npc=999', 'object=119']);
  const npc = readFileSync(join(s.out, 'out', 'wowhead-page', 'npc.jsonl'), 'utf8');
  await s.run(5);
  assert.equal(s.calls.length, 3, 'nothing changed: no page is read again');
  assert.equal(readFileSync(join(s.out, 'out', 'wowhead-page', 'npc.jsonl'), 'utf8'), npc);

  const records = npc
    .trim()
    .split('\n')
    .map((l) => JSON.parse(l));
  assert.deepEqual(
    records.map((r) => r.id),
    [157, 999],
  );
  assert.equal(records[0].source, 'wowhead-page');
  assert.deepEqual(records[0].fields.loot[0], { itemId: 723, chance: 32.3907 });
  assert.match(records[0].hash, /^[0-9a-f]{64}$/);
  manifest = JSON.parse(readFileSync(join(s.out, 'out', 'wowhead-page', 'manifest.json'), 'utf8'));
  assert.deepEqual([manifest.types.object.collected, manifest.types.object.missingCount], [1, 0]);
});

test('a changed envChange or tooltip hash reads that one page again', async (t) => {
  const s = setup(t);
  s.writeList('npc', [
    listRow('npc', 157, 'updated', ['loot_changed']),
    listRow('npc', 999, 'new'),
  ]);
  s.writeList('object', []);
  await s.run(5);
  assert.equal(s.calls.length, 2);

  s.writeList('npc', [
    listRow('npc', 157, 'updated', ['loot_changed', 'vendor_changed']),
    listRow('npc', 999, 'new'),
  ]);
  await s.run(5);
  assert.deepEqual(s.calls.slice(2), ['npc=157']);

  mkdirSync(join(s.out, 'out', 'wowhead-tooltip'), { recursive: true });
  writeFileSync(
    join(s.out, 'out', 'wowhead-tooltip', 'npc.jsonl'),
    `${JSON.stringify({ id: 999, type: 'npc', source: 'wowhead-tooltip', fields: {}, hash: 't1' })}\n`,
  );
  await s.run(5);
  assert.equal(
    s.calls.length,
    3,
    'a tooltip hash first seen is recorded, not a reason to read the page',
  );
  writeFileSync(
    join(s.out, 'out', 'wowhead-tooltip', 'npc.jsonl'),
    `${JSON.stringify({ id: 999, type: 'npc', source: 'wowhead-tooltip', fields: {}, hash: 't2' })}\n`,
  );
  await s.run(5);
  assert.deepEqual(s.calls.slice(3), ['npc=999']);
});

test('a run killed before it saved its state resumes from the page cache without spending a credit again', async (t) => {
  const s = setup(t);
  s.writeList('npc', [listRow('npc', 157, 'updated'), listRow('npc', 999, 'new')]);
  s.writeList('object', [listRow('object', 119, 'new')]);
  await s.run(2);
  rmSync(join(s.out, 'state'), { recursive: true, force: true });
  rmSync(join(s.out, 'out', 'wowhead-page'), { recursive: true, force: true });
  await s.run(5);
  assert.deepEqual([...s.calls].sort(), ['npc=157', 'npc=999', 'object=119']);
  const records = readFileSync(join(s.out, 'out', 'wowhead-page', 'npc.jsonl'), 'utf8')
    .trim()
    .split('\n');
  assert.equal(records.length, 2);
});

test('a page another tool already cached (data/web-cache/.raw) is read from there, not bought again', async (t) => {
  const s = setup(t);
  const { fetchPage } = await import('../tools/web.mjs');
  await fetchPage('https://www.wowhead.com/forever/object=119', {
    ...s.opts,
    rawCacheRoot: join(s.root, 'shared'),
    raw: true,
  });
  s.calls.length = 0;
  s.writeList('npc', []);
  s.writeList('object', [listRow('object', 119, 'new')]);
  await s.run(5);
  assert.deepEqual(s.calls, []);
  const [record] = readFileSync(join(s.out, 'out', 'wowhead-page', 'object.jsonl'), 'utf8')
    .trim()
    .split('\n')
    .map((l) => JSON.parse(l));
  assert.deepEqual(record.fields.contains, [{ itemId: 1349, chance: 100 }]);
});

const canonical = (type, id) =>
  `<html><head><link rel="canonical" href="https://www.wowhead.com/forever/${type}=${id}/name"></head><body></body></html>`;

test('a page is taken as the entity its canonical link names', () => {
  assert.equal(isPageOf('npc', 29, canonical('npc', 29)), true);
  assert.equal(isPageOf('npc', 29, canonical('npc', 290)), false);
  assert.equal(isPageOf('npc', 29, canonical('item', 29)), false);
  assert.equal(isPageOf('npc', 29, '<html></html>'), true);
});

test('a cached page of another entity is read again fresh; a fresh one of another entity is a MISMATCH failure, never recorded', async (t) => {
  const s = setup(t);
  s.writeList('npc', [listRow('npc', 29, 'unchanged'), listRow('npc', 31, 'unchanged')]);
  const reads = [];
  const fetchEntity = async (url, { fresh = false } = {}) => {
    const id = Number(url.split('=').pop());
    reads.push(`${id}:${fresh ? 'fresh' : 'any'}`);
    if (id === 29)
      return fresh
        ? { html: canonical('npc', 29), via: 'firecrawl', hash: 'a' }
        : { html: canonical('npc', 31), via: 'cache', hash: 'x' };
    return { html: canonical('npc', 38), via: 'firecrawl', hash: 'b' };
  };
  const result = await runPages({
    types: ['npc'],
    fetchEntity,
    outDir: s.out,
    now: s.opts.now,
    log: () => {},
    concurrency: 1,
  });
  assert.deepEqual(reads, ['29:any', '29:fresh', '31:any']);
  assert.deepEqual(result.types.npc.failed, [{ id: 31, code: 'MISMATCH' }]);
  const records = readFileSync(join(s.out, 'out', 'wowhead-page', 'npc.jsonl'), 'utf8')
    .trim()
    .split('\n')
    .map((l) => JSON.parse(l));
  assert.deepEqual(
    records.map((r) => [r.id, r.hash]),
    [[29, 'a']],
  );
});
