import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { LIMITS, fetchPage, liveOptions, webLimits } from '../tools/web.mjs';

function sandbox(t, overrides = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-web-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const calls = { plain: 0, firecrawl: 0 };
  const opts = {
    cacheRoot: join(dir, 'cache'),
    ledgerPath: join(dir, 'refresh.json'),
    now: () => new Date('2026-11-18T12:00:00Z'),
    plain: async () => {
      calls.plain += 1;
      return { status: 200, text: '<h1>Guide</h1>' };
    },
    firecrawl: async () => {
      calls.firecrawl += 1;
      return '# Page';
    },
    remainingCredits: async () => 491,
    budget: 'daily',
    limits: { dailyCap: 2, researchBudget: 3, floor: 150 },
    ...overrides,
  };
  return { dir, calls, opts };
}

test('a plain fetch is cached with its url, date and route, and a fresh entry makes no request', async (t) => {
  const { calls, opts } = sandbox(t);
  const first = await fetchPage('https://www.icy-veins.com/wow-forever/x', {
    ...opts,
    maxAgeDays: 1,
  });
  assert.equal(first.via, 'plain');
  assert.match(
    readFileSync(first.path, 'utf8'),
    /^url: https:\/\/www\.icy-veins\.com\/wow-forever\/x\nfetchedAt: 2026-11-18T12:00:00\.000Z\nvia: plain\ntextHash: [0-9a-f]{16}\n\n<h1>Guide<\/h1>$/,
  );
  const second = await fetchPage('https://www.icy-veins.com/wow-forever/x', {
    ...opts,
    maxAgeDays: 1,
  });
  assert.equal(second.via, 'cache');
  assert.equal(calls.plain, 1);
});

test('a 403 falls through to firecrawl and the credit is counted for the day', async (t) => {
  const { calls, opts } = sandbox(t, { plain: async () => ({ status: 403, text: 'Forbidden' }) });
  const page = await fetchPage('https://www.wowhead.com/forever/quest=840', opts);
  assert.equal(page.via, 'firecrawl');
  assert.equal(calls.firecrawl, 1);
  assert.equal(JSON.parse(readFileSync(opts.ledgerPath, 'utf8')).web.creditsToday, 1);
});

test('a challenge page counts as refused', async (t) => {
  const { opts } = sandbox(t, {
    plain: async () => ({ status: 200, text: '<title>Just a moment...</title>' }),
  });
  assert.equal((await fetchPage('https://www.wowhead.com/forever/npc=1', opts)).via, 'firecrawl');
});

test('an AWS WAF challenge, which Wowhead serves with a success status, counts as refused', async (t) => {
  const waf =
    "<title></title><script>window.awsWafCookieDomainList = ['wowhead.com']; window.gokuProps = {}</script>";
  const { opts } = sandbox(t, { plain: async () => ({ status: 202, text: waf }) });
  assert.equal(
    (await fetchPage('https://www.wowhead.com/forever/quest=840', opts)).via,
    'firecrawl',
  );
});

test('no firecrawl call at or below the credit floor', async (t) => {
  const { calls, opts } = sandbox(t, {
    plain: async () => ({ status: 403, text: '' }),
    remainingCredits: async () => 150,
  });
  await assert.rejects(fetchPage('https://www.wowhead.com/forever/item=1', opts), /floor/);
  assert.equal(calls.firecrawl, 0);
});

test('the daily cap is shared through the ledger, so separate runs cannot pass it together', async (t) => {
  const { calls, opts } = sandbox(t, { plain: async () => ({ status: 403, text: '' }) });
  await Promise.all(
    [1, 2].map((n) => fetchPage(`https://www.wowhead.com/forever/item=${n}`, opts)),
  );
  await assert.rejects(fetchPage('https://www.wowhead.com/forever/item=3', opts), /daily cap/);
  assert.equal(calls.firecrawl, 2);
});

test('the research budget is a total across days, separate from the daily cap', async (t) => {
  const { opts } = sandbox(t, {
    plain: async () => ({ status: 403, text: '' }),
    budget: 'research',
  });
  for (const n of [1, 2, 3]) await fetchPage(`https://www.wowhead.com/forever/item=${n}`, opts);
  await assert.rejects(
    fetchPage('https://www.wowhead.com/forever/item=4', opts),
    /research budget/,
  );
});

test('a null daily cap means no daily cap, and the floor still holds', async (t) => {
  const { calls, opts } = sandbox(t, {
    plain: async () => ({ status: 403, text: '' }),
    limits: { dailyCap: null, researchBudget: 3, floor: 150 },
  });
  for (const n of [1, 2, 3, 4, 5])
    await fetchPage(`https://www.wowhead.com/forever/item=${n}`, opts);
  assert.equal(calls.firecrawl, 5);
  await assert.rejects(
    fetchPage('https://www.wowhead.com/forever/item=6', {
      ...opts,
      remainingCredits: async () => 150,
    }),
    /floor/,
  );
});

test('webLimits lays the config webLimits over the defaults, the limits liveOptions gives fetchPage', () => {
  assert.deepEqual(webLimits({ webLimits: { dailyCap: null } }), { ...LIMITS, dailyCap: null });
  assert.deepEqual(
    liveOptions({ webLimits: { dailyCap: 1000000 } }).limits,
    webLimits({ webLimits: { dailyCap: 1000000 } }),
  );
  assert.deepEqual(webLimits(), LIMITS);
});
