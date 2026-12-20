// tools/web.mjs failure classes: a transient failure (HTTP 5xx, 429, network error, challenge page, a firecrawl
// CLI failure whose text shows one of those, a failed credit-usage check) is retried twice within the run after
// 1 s and 4 s (or the server's Retry-After) and again on the next run; a permanent one (404, 410, any other
// firecrawl error) waits out failureRetryDays. A retry of a request that never reached firecrawl spends no credit.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { cacheRecord, failureClass, fetchPage, slug } from '../tools/web.mjs';

const TIP = 'https://nether.wowhead.com/forever/tooltip/item/4536';
const PAGE = 'https://www.wowhead.com/forever/npc=272396';
const APPLE = '{"name":"Shiny Red Apple"}';
const DAY = 86400000;
const MINUTE = 60000;
const BACKOFF = [1000, 4000];
const CHALLENGE = '<html><head><title>Just a moment...</title></head></html>';
const BAD_GATEWAY =
  'Command failed: pwsh -NoProfile -File firecrawl.ps1 scrape https://www.wowhead.com/forever/npc=272396 Error: HTTP 502: Bad Gateway';
const CREDIT_502 =
  'Command failed: pwsh -NoProfile -File firecrawl.ps1 credit-usage Error: HTTP 502: Bad Gateway';

/** A sandbox whose plain server and firecrawl CLI answer from scripts: each entry is a reply or an Error to throw. */
function sandbox(t, { plain = [], firecrawl = [], credits = [], limits = {} } = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-webretry-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  let time = Date.parse('2026-12-04T12:00:00Z');
  const calls = { plain: 0, firecrawl: 0, credits: 0 };
  const sleeps = [];
  const next = (queue, fallback) => {
    const step = queue.length ? queue.shift() : fallback;
    if (step instanceof Error) throw step;
    return step;
  };
  const opts = {
    cacheRoot: join(dir, 'cache'),
    rawCacheRoot: join(dir, 'raw'),
    ledgerPath: join(dir, 'refresh.json'),
    now: () => new Date(time),
    sleep: async (ms) => {
      sleeps.push(ms);
      time += ms;
    },
    plain: async () => {
      calls.plain += 1;
      return next(plain, { status: 200, text: APPLE });
    },
    firecrawl: async () => {
      calls.firecrawl += 1;
      return next(firecrawl, '# Page');
    },
    remainingCredits: async () => {
      calls.credits += 1;
      return next(credits, 491);
    },
    budget: 'daily',
    limits: { dailyCap: 20, researchBudget: 20, floor: 150, ...limits },
  };
  const ledger = () =>
    existsSync(opts.ledgerPath) ? JSON.parse(readFileSync(opts.ledgerPath, 'utf8')).web : {};
  return {
    opts,
    calls,
    sleeps,
    ledger,
    advance: (ms) => {
      time += ms;
    },
  };
}

const times = (n, step) =>
  Array.from({ length: n }, () => (typeof step === 'function' ? step() : step));
const cliError = (message, extra = {}) => Object.assign(new Error(message), extra);

const PLAIN = [
  { name: 'HTTP 502', reply: { status: 502, text: '' }, code: 'HTTP_502', transient: true },
  { name: 'HTTP 503', reply: { status: 503, text: '' }, code: 'HTTP_503', transient: true },
  { name: 'HTTP 504', reply: { status: 504, text: '' }, code: 'HTTP_504', transient: true },
  { name: 'HTTP 429', reply: { status: 429, text: '' }, code: 'HTTP_429', transient: true },
  {
    name: 'a network error',
    reply: () => new Error('getaddrinfo EAI_AGAIN nether.wowhead.com'),
    code: 'NETWORK',
    transient: true,
  },
  {
    name: 'a request timeout',
    reply: () => new Error('The operation was aborted due to timeout'),
    code: 'NETWORK',
    transient: true,
  },
  {
    name: 'a challenge page',
    reply: { status: 200, text: CHALLENGE },
    code: 'WAF',
    transient: true,
  },
  {
    name: 'HTTP 404',
    reply: { status: 404, text: 'Not Found' },
    code: 'HTTP_404',
    transient: false,
  },
  { name: 'HTTP 410', reply: { status: 410, text: 'Gone' }, code: 'HTTP_410', transient: false },
];

for (const row of PLAIN) {
  for (const failing of [1, 2, 3]) {
    const reads = row.transient ? failing < 3 : false;
    const outcome = reads ? `read on attempt ${failing + 1}` : 'the fetch fails';
    if (reads) {
      test(`plain-only ${row.name}, failing ${failing} time(s): ${outcome}`, async (t) => {
        const s = sandbox(t, { plain: times(failing, row.reply) });
        const run = fetchPage(TIP, { ...s.opts, plainOnly: true });
        assert.equal((await run).via, 'plain');
        assert.equal(s.calls.plain, failing + 1, 'one request per attempt');
        assert.deepEqual(
          s.sleeps,
          BACKOFF.slice(0, failing),
          'waits 1 s then 4 s between attempts',
        );
        assert.equal(cacheRecord(TIP, s.opts).failure, undefined);
      });
    } else {
      test(`plain-only ${row.name}, failing ${failing} time(s): ${outcome}`, async (t) => {
        const s = sandbox(t, { plain: times(failing, row.reply) });
        const run = fetchPage(TIP, { ...s.opts, plainOnly: true });
        await assert.rejects(run, (e) => e.code === row.code);
        const attempts = row.transient ? 3 : 1;
        assert.equal(
          s.calls.plain,
          attempts,
          row.transient
            ? 'two retries within the run'
            : 'a permanent failure is not retried within the run',
        );
        assert.deepEqual(s.sleeps, row.transient ? BACKOFF : []);
        assert.equal(cacheRecord(TIP, s.opts).failure.code, row.code);
      });
    }
  }

  test(`plain-only ${row.name} on the next run: ${row.transient ? 'asked again at once' : 'waits out the 7-day window'}`, async (t) => {
    const s = sandbox(t, { plain: times(row.transient ? 3 : 1, row.reply) });
    await assert.rejects(
      fetchPage(TIP, { ...s.opts, plainOnly: true }),
      (e) => e.code === row.code,
    );
    const before = s.calls.plain;
    s.advance(MINUTE);
    if (row.transient) {
      assert.equal((await fetchPage(TIP, { ...s.opts, plainOnly: true })).via, 'plain');
      assert.equal(s.calls.plain, before + 1);
      assert.equal(cacheRecord(TIP, s.opts).failure, undefined, 'the success clears the failure');
      return;
    }
    await assert.rejects(
      fetchPage(TIP, { ...s.opts, plainOnly: true }),
      (e) => e.code === 'RECENTLY_FAILED' && e.failure.code === row.code,
    );
    assert.equal(s.calls.plain, before, 'nothing is requested inside the window');
    s.advance(7 * DAY);
    assert.equal(
      (await fetchPage(TIP, { ...s.opts, plainOnly: true })).via,
      'plain',
      'read again after 7 days',
    );
  });
}

test('a 429 waits its Retry-After in seconds instead of the backoff', async (t) => {
  const s = sandbox(t, {
    plain: [
      { status: 429, text: '', retryAfter: '3' },
      { status: 429, text: '', retryAfter: '9' },
    ],
  });
  assert.equal((await fetchPage(TIP, { ...s.opts, plainOnly: true })).via, 'plain');
  assert.deepEqual(s.sleeps, [3000, 9000]);
});

test('a Retry-After given as an HTTP date waits until that time', async (t) => {
  const s = sandbox(t, {
    plain: [{ status: 503, text: '', retryAfter: 'Fri, 04 Dec 2026 12:00:20 GMT' }],
  });
  assert.equal((await fetchPage(TIP, { ...s.opts, plainOnly: true })).via, 'plain');
  assert.deepEqual(s.sleeps, [20000]);
});

test('a Retry-After longer than a minute is not waited out within the run; the next run asks again', async (t) => {
  const s = sandbox(t, { plain: [{ status: 429, text: '', retryAfter: '3600' }] });
  await assert.rejects(
    fetchPage(TIP, { ...s.opts, plainOnly: true }),
    (e) => e.code === 'HTTP_429',
  );
  assert.equal(s.calls.plain, 1);
  assert.deepEqual(s.sleeps, []);
  assert.equal((await fetchPage(TIP, { ...s.opts, plainOnly: true })).via, 'plain');
});

test('with firecrawl as the fallback a plain 5xx is retried first and spends no credit', async (t) => {
  const s = sandbox(t, { plain: [{ status: 502, text: '' }] });
  assert.equal((await fetchPage(PAGE, s.opts)).via, 'plain');
  assert.equal(s.calls.plain, 2);
  assert.equal(s.calls.firecrawl, 0);
  assert.equal(s.ledger().creditsToday, undefined);
});

test('with firecrawl as the fallback a plain 403 goes to firecrawl at once', async (t) => {
  const s = sandbox(t, { plain: [{ status: 403, text: '' }] });
  assert.equal((await fetchPage(PAGE, s.opts)).via, 'firecrawl');
  assert.equal(s.calls.plain, 1);
  assert.deepEqual(s.sleeps, []);
});

const FIRECRAWL = [
  {
    name: 'HTTP 502 from the CLI',
    error: () => cliError(BAD_GATEWAY),
    transient: true,
    reached: true,
  },
  {
    name: 'HTTP 429 from the CLI',
    error: () => cliError('Error: HTTP 429: Too Many Requests'),
    transient: true,
    reached: true,
  },
  {
    name: 'a scrape timeout',
    error: () => cliError('scrape timed out'),
    transient: true,
    reached: true,
  },
  {
    name: 'a connection reset',
    error: () => cliError('Error: read ECONNRESET'),
    transient: true,
    reached: true,
  },
  {
    name: 'a local CLI error before the scrape',
    error: () => cliError('spawn pwsh ENOENT', { reached: false }),
    transient: true,
    reached: false,
  },
  {
    name: 'HTTP 404 from the CLI',
    error: () => cliError('Error: HTTP 404: Not Found'),
    transient: false,
    reached: true,
  },
  {
    name: 'an unsupported url',
    error: () => cliError('Error: unsupported url'),
    transient: false,
    reached: true,
  },
];

for (const row of FIRECRAWL) {
  for (const failing of [1, 2, 3]) {
    const reads = row.transient && failing < 3;
    const attempts = row.transient ? Math.min(failing + 1, 3) : 1;
    const credits = row.reached ? attempts : 1;
    const outcome = reads ? `read on attempt ${failing + 1}` : 'the fetch fails';
    if (reads) {
      test(`firecrawl ${row.name}, failing ${failing} time(s): ${outcome}, ${credits} credit(s)`, async (t) => {
        const s = sandbox(t, {
          plain: times(3, { status: 403, text: '' }),
          firecrawl: times(failing, row.error),
        });
        assert.equal((await fetchPage(PAGE, s.opts)).via, 'firecrawl');
        assert.equal(s.calls.firecrawl, attempts);
        assert.deepEqual(s.sleeps, BACKOFF.slice(0, attempts - 1));
        assert.equal(
          s.ledger().creditsToday,
          credits,
          row.reached
            ? 'each scrape that reached firecrawl holds a credit'
            : 'a retry that never reached firecrawl spends no credit',
        );
      });
    } else {
      test(`firecrawl ${row.name}, failing ${failing} time(s): ${outcome}, ${credits} credit(s)`, async (t) => {
        const s = sandbox(t, {
          plain: times(3, { status: 403, text: '' }),
          firecrawl: times(failing, row.error),
        });
        await assert.rejects(fetchPage(PAGE, s.opts), (e) => e.code === 'FIRECRAWL');
        assert.equal(s.calls.firecrawl, attempts);
        assert.deepEqual(s.sleeps, BACKOFF.slice(0, attempts - 1));
        assert.equal(
          s.ledger().creditsToday,
          credits,
          row.reached
            ? 'each scrape that reached firecrawl holds a credit'
            : 'a retry that never reached firecrawl spends no credit',
        );
        assert.equal(cacheRecord(PAGE, s.opts).failure.code, 'FIRECRAWL');
      });
    }
  }

  test(`firecrawl ${row.name} on the next run: ${row.transient ? 'scraped again at once' : 'waits out the 7-day window'}`, async (t) => {
    const s = sandbox(t, {
      plain: times(6, { status: 403, text: '' }),
      firecrawl: times(3, row.error),
    });
    await assert.rejects(fetchPage(PAGE, s.opts), (e) => e.code === 'FIRECRAWL');
    const before = s.calls.firecrawl;
    s.advance(MINUTE);
    if (row.transient) {
      assert.equal((await fetchPage(PAGE, s.opts)).via, 'firecrawl');
      assert.equal(s.calls.firecrawl, before + 1);
      return;
    }
    await assert.rejects(fetchPage(PAGE, s.opts), (e) => e.code === 'RECENTLY_FAILED');
    assert.equal(s.calls.firecrawl, before);
  });
}

for (const failing of [1, 2, 3]) {
  const reads = failing < 3;
  test(`a credit-usage check failing ${failing} time(s): ${reads ? 'the page is scraped' : 'CREDIT_CHECK, the page is not recorded'}, no credit spent on the check`, async (t) => {
    const s = sandbox(t, {
      plain: [{ status: 403, text: '' }],
      credits: times(failing, () => new Error(CREDIT_502)),
    });
    const run = fetchPage(PAGE, s.opts);
    if (reads) {
      assert.equal((await run).via, 'firecrawl');
      assert.equal(s.calls.firecrawl, 1);
      assert.equal(s.ledger().creditsToday, 1, 'one credit, for the one scrape');
    } else {
      await assert.rejects(run, (e) => e.code === 'CREDIT_CHECK');
      assert.equal(s.calls.firecrawl, 0);
      assert.equal(s.ledger().creditsToday, undefined, 'no credit reserved');
      assert.equal(cacheRecord(PAGE, s.opts), null, 'the page is not marked failed');
    }
    assert.equal(s.calls.credits, Math.min(failing + 1, 3));
    assert.equal(s.calls.plain, 1, 'the check is retried, not the plain request');
    assert.deepEqual(s.sleeps, BACKOFF.slice(0, Math.min(failing, 2)));
  });
}

test('after a CREDIT_CHECK stop the next run scrapes the page', async (t) => {
  const s = sandbox(t, {
    plain: [
      { status: 403, text: '' },
      { status: 403, text: '' },
    ],
    credits: times(3, () => new Error(CREDIT_502)),
  });
  await assert.rejects(fetchPage(PAGE, s.opts), (e) => e.code === 'CREDIT_CHECK');
  s.advance(MINUTE);
  assert.equal((await fetchPage(PAGE, s.opts)).via, 'firecrawl');
  assert.equal(s.ledger().creditsToday, 1);
});

test('a credit limit met during a retry still stops the fetch with its own code', async (t) => {
  const s = sandbox(t, {
    plain: [{ status: 403, text: '' }],
    firecrawl: [cliError(BAD_GATEWAY)],
    limits: { dailyCap: 1 },
  });
  await assert.rejects(fetchPage(PAGE, s.opts), (e) => e.code === 'DAILY_CAP');
  assert.equal(s.calls.firecrawl, 1);
});

/** Writes a failure record as an older run left it: url and failure alone. */
function oldFailure(s, url, failure) {
  const { host, name } = slug(url);
  const path = join(s.opts.cacheRoot, '.index', host, `${name}.json`);
  mkdirSync(join(s.opts.cacheRoot, '.index', host), { recursive: true });
  writeFileSync(
    path,
    `${JSON.stringify({ url, failure: { at: '2026-12-03T12:00:00.000Z', ...failure } }, null, 2)}\n`,
  );
}

const OLD = [
  {
    name: 'a firecrawl credit-usage 502',
    failure: { code: 'FIRECRAWL', reason: CREDIT_502 },
    retried: true,
  },
  {
    name: 'a firecrawl scrape 503',
    failure: { code: 'FIRECRAWL', reason: 'Error: HTTP 503: Service Unavailable' },
    retried: true,
  },
  {
    name: 'a firecrawl 504',
    failure: { code: 'FIRECRAWL', reason: 'Error: HTTP 504: Gateway Timeout' },
    retried: true,
  },
  {
    name: 'a firecrawl 429',
    failure: { code: 'FIRECRAWL', reason: 'Error: HTTP 429: Too Many Requests' },
    retried: true,
  },
  {
    name: 'a firecrawl timeout',
    failure: { code: 'FIRECRAWL', reason: 'scrape timed out' },
    retried: true,
  },
  {
    name: 'a plain 503',
    failure: { code: 'HTTP_503', reason: 'HTTP 503', status: 503 },
    retried: true,
  },
  {
    name: 'a plain network error',
    failure: { code: 'NETWORK', reason: 'fetch failed' },
    retried: true,
  },
  {
    name: 'a firecrawl 404',
    failure: { code: 'FIRECRAWL', reason: 'Error: HTTP 404: Not Found' },
    retried: false,
  },
  {
    name: 'a plain 404',
    failure: { code: 'HTTP_404', reason: 'HTTP 404', status: 404 },
    retried: false,
  },
  {
    name: 'a firecrawl error naming a 502 id',
    failure: {
      code: 'FIRECRAWL',
      reason: 'Error: unsupported url https://www.wowhead.com/forever/item=502',
    },
    retried: false,
  },
];

for (const row of OLD) {
  test(`an older record of ${row.name} a day ago ${row.retried ? 'is retried now' : 'still waits out its window'}`, async (t) => {
    const s = sandbox(t, { plain: [{ status: 403, text: '' }] });
    oldFailure(s, PAGE, row.failure);
    assert.equal(failureClass(row.failure), row.retried ? 'transient' : 'permanent');
    if (row.retried) {
      assert.equal((await fetchPage(PAGE, s.opts)).via, 'firecrawl');
      assert.equal(cacheRecord(PAGE, s.opts).failure, undefined);
    } else {
      await assert.rejects(fetchPage(PAGE, s.opts), (e) => e.code === 'RECENTLY_FAILED');
      assert.equal(s.calls.plain, 0);
    }
  });
}

test('the Firecrawl balance is read once a minute while it is far above the floor, and before every credit near it', async (t) => {
  const pages = (n, from) =>
    Array.from({ length: n }, (_, i) => `https://www.wowhead.com/forever/npc=${from + i}`);
  const far = sandbox(t, { plain: times(4, { status: 403, text: '' }), credits: times(4, 50000) });
  for (const url of pages(3, 1)) await fetchPage(url, far.opts);
  assert.equal(far.calls.credits, 1);
  assert.equal(far.ledger().remaining, 49997);
  far.advance(MINUTE);
  await fetchPage(pages(1, 9)[0], far.opts);
  assert.equal(far.calls.credits, 2);

  const near = sandbox(t, { plain: times(3, { status: 403, text: '' }), credits: times(3, 1100) });
  for (const url of pages(3, 1)) await fetchPage(url, near.opts);
  assert.equal(near.calls.credits, 3);
});
