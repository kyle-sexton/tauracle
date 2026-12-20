import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fetchPage, liveOptions, rawBody, slug } from '../tools/web.mjs';

const HTML = '<html><script>var g_mapperData = {"130":[]};</script></html>';

function sandbox(t, overrides = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-webraw-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const calls = { firecrawl: [] };
  const opts = {
    cacheRoot: join(dir, 'cache'),
    rawCacheRoot: join(dir, 'raw'),
    ledgerPath: join(dir, 'refresh.json'),
    now: () => new Date('2026-12-04T12:00:00Z'),
    plain: async () => ({ status: 403, text: '' }),
    firecrawl: async (_url, format) => {
      calls.firecrawl.push(format);
      return format === 'rawHtml' ? HTML : '# md';
    },
    remainingCredits: async () => 491,
    budget: 'daily',
    limits: { dailyCap: 1, researchBudget: 3, floor: 150 },
    ...overrides,
  };
  return { dir, calls, opts };
}

test('raw mode asks firecrawl for rawHtml and caches the page as .html under its own root, never the markdown cache', async (t) => {
  const { calls, opts } = sandbox(t);
  const page = await fetchPage('https://www.wowhead.com/forever/object=177844', {
    ...opts,
    raw: true,
  });
  assert.equal(page.via, 'firecrawl');
  assert.deepEqual(calls.firecrawl, ['rawHtml']);
  assert.equal(page.path, join(opts.rawCacheRoot, 'www.wowhead.com', 'forever_object=177844.html'));
  assert.equal(rawBody(readFileSync(page.path, 'utf8')), HTML);
  assert.equal(
    existsSync(join(opts.cacheRoot, 'www.wowhead.com')),
    false,
    'the markdown cache stays untouched',
  );
});

test('raw mode spends from the same credit ledger and daily cap as the markdown mode', async (t) => {
  const { opts } = sandbox(t);
  await fetchPage('https://www.wowhead.com/forever/item=1', { ...opts, raw: true });
  assert.equal(JSON.parse(readFileSync(opts.ledgerPath, 'utf8')).web.creditsToday, 1);
  await assert.rejects(
    fetchPage('https://www.wowhead.com/forever/item=2', { ...opts, raw: true }),
    /daily cap of 1/,
  );
});

test('raw mode honours --max-age: a fresh raw page is served from its cache, an older one is read again', async (t) => {
  const { calls, opts } = sandbox(t, { limits: { dailyCap: null, researchBudget: 3, floor: 150 } });
  const url = 'https://www.wowhead.com/forever/npc=3337';
  await fetchPage(url, { ...opts, raw: true });
  assert.equal((await fetchPage(url, { ...opts, raw: true, maxAgeDays: 1 })).via, 'cache');
  const later = { ...opts, now: () => new Date('2026-12-06T12:00:00Z') };
  assert.equal((await fetchPage(url, { ...later, raw: true, maxAgeDays: 1 })).via, 'firecrawl');
  assert.equal(calls.firecrawl.length, 2);
});

test('the markdown mode keeps calling firecrawl with the markdown format', async (t) => {
  const { calls, opts } = sandbox(t);
  const page = await fetchPage('https://www.wowhead.com/forever/quest=840', opts);
  assert.deepEqual(calls.firecrawl, ['markdown']);
  assert.equal(
    page.path,
    join(opts.cacheRoot, 'www.wowhead.com', slug('https://www.wowhead.com/forever/quest=840').name),
  );
});

test('live options put the raw cache in its own folder beside the markdown cache', () => {
  const live = liveOptions({});
  assert.notEqual(live.rawCacheRoot, live.cacheRoot);
  assert.ok(
    !live.rawCacheRoot.startsWith(join(live.cacheRoot, 'www.')),
    'not inside a host folder of the markdown cache',
  );
});
