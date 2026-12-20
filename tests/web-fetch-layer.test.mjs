import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  statSync,
  writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import * as web from '../tools/web.mjs';

const { LIMITS, cacheRecord, createLimiter, fetchPage, hostLimits, slug, webLimits } = web;
const APPLE = '{"name":"Shiny Red Apple"}';
const APPLE_SHA256 = '109e871827e75adce0c1eac29a9153584ae24eb794f7acf82b6b93c9acc99c7c';
const APPLE_V2 = '{"name":"Shiny Red Apple","quality":1}';
const APPLE_V2_SHA256 = 'b3e7879552cd36ec913aa58cae8e82051d1bc10fea0b929666a9c52e76c1bd91';
const TIP = 'https://nether.wowhead.com/forever/tooltip/item/4536';
const ETAG = 'W/"4536:71091"';
const LAST_MODIFIED = 'Wed, 03 Dec 2026 02:34:00 GMT';
const DAY = 86400000;

/** A clock the test moves; starts 2026-12-03T12:00Z. */
function clock() {
  let t = Date.parse('2026-12-03T12:00:00Z');
  return {
    now: () => new Date(t),
    advanceDays: (d) => {
      t += d * DAY;
    },
  };
}

function sandbox(t, overrides = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-webfl-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const time = clock();
  const calls = { plain: [], firecrawl: 0 };
  let reply = { status: 200, text: APPLE, etag: ETAG, lastModified: LAST_MODIFIED };
  const opts = {
    cacheRoot: join(dir, 'cache'),
    rawCacheRoot: join(dir, 'raw'),
    ledgerPath: join(dir, 'refresh.json'),
    now: time.now,
    plain: async (url, init) => {
      calls.plain.push({ url, headers: { ...init?.headers } });
      return typeof reply === 'function' ? reply() : reply;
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
  return {
    dir,
    calls,
    opts,
    time,
    setReply: (r) => {
      reply = r;
    },
  };
}

const ledger = (opts) =>
  existsSync(opts.ledgerPath) ? JSON.parse(readFileSync(opts.ledgerPath, 'utf8')).web : {};

test('a refetch past maxAge sends the stored ETag and Last-Modified, and a 304 reuses the cached body without rewriting it', async (t) => {
  const { calls, opts, time, setReply } = sandbox(t);
  const first = await fetchPage(TIP, { ...opts, maxAgeDays: 1 });
  assert.equal(first.via, 'plain');
  assert.deepEqual(calls.plain[0].headers, {}, 'the first request has nothing to validate');
  const before = { text: readFileSync(first.path, 'utf8'), mtime: statSync(first.path).mtimeMs };

  time.advanceDays(2);
  setReply({ status: 304, text: '' });
  const second = await fetchPage(TIP, { ...opts, maxAgeDays: 1 });
  assert.equal(second.via, 'not-modified');
  assert.deepEqual(calls.plain[1].headers, {
    'If-None-Match': ETAG,
    'If-Modified-Since': LAST_MODIFIED,
  });
  assert.equal(second.text, first.text);
  assert.equal(second.path, first.path);
  assert.equal(readFileSync(first.path, 'utf8'), before.text, 'the body file is not rewritten');
  assert.equal(statSync(first.path).mtimeMs, before.mtime);
  assert.equal(second.hash, APPLE_SHA256);
  assert.equal(second.changed, false);

  time.advanceDays(0.5);
  const third = await fetchPage(TIP, { ...opts, maxAgeDays: 1 });
  assert.equal(
    third.via,
    'cache',
    'the 304 refreshed the fetch time, so half a day later the copy is fresh',
  );
  assert.equal(calls.plain.length, 2);
});

test('a 304 keeps the validators it was not sent and takes a new ETag when the server sends one', async (t) => {
  const { calls, opts, time, setReply } = sandbox(t);
  await fetchPage(TIP, { ...opts, maxAgeDays: 1 });
  time.advanceDays(2);
  setReply({ status: 304, text: '', etag: 'W/"4536:71139"' });
  await fetchPage(TIP, { ...opts, maxAgeDays: 1 });
  const record = cacheRecord(TIP, opts);
  assert.equal(record.etag, 'W/"4536:71139"');
  assert.equal(record.lastModified, LAST_MODIFIED);
  time.advanceDays(2);
  await fetchPage(TIP, { ...opts, maxAgeDays: 1 });
  assert.equal(calls.plain[2].headers['If-None-Match'], 'W/"4536:71139"');
});

test('conditional requests work for the raw cache too', async (t) => {
  const { calls, opts, time, setReply } = sandbox(t);
  setReply({ status: 200, text: '<html>apple</html>', lastModified: LAST_MODIFIED });
  const first = await fetchPage(TIP, { ...opts, raw: true, maxAgeDays: 1 });
  assert.equal(first.path, join(opts.rawCacheRoot, 'nether.wowhead.com', slug(TIP, 'html').name));
  time.advanceDays(3);
  setReply({ status: 304, text: '' });
  const again = await fetchPage(TIP, { ...opts, raw: true, maxAgeDays: 1 });
  assert.equal(again.via, 'not-modified');
  assert.deepEqual(calls.plain[1].headers, { 'If-Modified-Since': LAST_MODIFIED });
  assert.equal(again.text, first.text);
});

test('a firecrawl copy carries no validators, so its refetch is unconditional', async (t) => {
  const { calls, opts, time, setReply } = sandbox(t);
  setReply({ status: 403, text: 'Forbidden', etag: 'W/"x"' });
  await fetchPage('https://www.wowhead.com/forever/item=4536', { ...opts, maxAgeDays: 1 });
  time.advanceDays(2);
  await fetchPage('https://www.wowhead.com/forever/item=4536', { ...opts, maxAgeDays: 1 });
  assert.deepEqual(calls.plain[1].headers, {});
});

test('every result carries the sha256 of its body, and changed says whether it differs from the last copy', async (t) => {
  const { opts, time, setReply } = sandbox(t);
  const first = await fetchPage(TIP, opts);
  assert.equal(first.hash, APPLE_SHA256);
  assert.equal(first.changed, true, 'a first copy is a change');
  const same = await fetchPage(TIP, opts);
  assert.equal(same.via, 'plain');
  assert.equal(same.changed, false);
  setReply({ status: 200, text: APPLE_V2 });
  const next = await fetchPage(TIP, opts);
  assert.equal(next.hash, APPLE_V2_SHA256);
  assert.equal(next.changed, true);
  time.advanceDays(0.1);
  const cached = await fetchPage(TIP, { ...opts, maxAgeDays: 1 });
  assert.equal(cached.via, 'cache');
  assert.equal(cached.hash, APPLE_V2_SHA256);
});

test('the cache index holds one record per url: path, hash, validators, fetch time and route', async (t) => {
  const { opts } = sandbox(t);
  await fetchPage(TIP, opts);
  assert.deepEqual(cacheRecord(TIP, opts), {
    url: TIP,
    path: `nether.wowhead.com/${slug(TIP).name}`,
    via: 'plain',
    hash: APPLE_SHA256,
    etag: ETAG,
    lastModified: LAST_MODIFIED,
    fetchedAt: '2026-12-03T12:00:00.000Z',
  });
  assert.equal(cacheRecord('https://nether.wowhead.com/forever/tooltip/item/1', opts), null);
});

test('a cached page from before the index is still served, with its hash', async (t) => {
  const { calls, opts } = sandbox(t);
  const { host, name } = slug(TIP);
  mkdirSync(join(opts.cacheRoot, host), { recursive: true });
  writeFileSync(
    join(opts.cacheRoot, host, name),
    `url: ${TIP}\nfetchedAt: 2026-12-03T11:00:00.000Z\nvia: plain\ntextHash: 0000000000000000\n\n${APPLE}`,
  );
  const page = await fetchPage(TIP, { ...opts, maxAgeDays: 1 });
  assert.equal(page.via, 'cache');
  assert.equal(page.hash, APPLE_SHA256);
  assert.equal(calls.plain.length, 0);
});

test('a plain-only fetch that fails is recorded, and a retry inside the window fetches nothing', async (t) => {
  const { calls, opts, time, setReply } = sandbox(t);
  setReply({ status: 404, text: 'Not Found' });
  await assert.rejects(fetchPage(TIP, { ...opts, plainOnly: true }), (e) => e.code === 'HTTP_404');
  assert.deepEqual(cacheRecord(TIP, opts).failure, {
    at: '2026-12-03T12:00:00.000Z',
    code: 'HTTP_404',
    reason: 'HTTP 404',
    status: 404,
  });
  time.advanceDays(6);
  await assert.rejects(
    fetchPage(TIP, { ...opts, plainOnly: true }),
    (e) =>
      e.code === 'RECENTLY_FAILED' && e.via === 'recently-failed' && e.failure.code === 'HTTP_404',
  );
  assert.equal(calls.plain.length, 1);
  time.advanceDays(2);
  setReply({ status: 200, text: APPLE });
  const page = await fetchPage(TIP, { ...opts, plainOnly: true });
  assert.equal(page.via, 'plain', 'past the 7-day default window the url is read again');
  assert.equal(cacheRecord(TIP, opts).failure, undefined, 'a success clears the failure');
});

test('a permanent firecrawl failure is recorded, and the retry spends no credit', async (t) => {
  const { calls, opts } = sandbox(t, {
    plain: async () => ({ status: 403, text: '' }),
    firecrawl: async () => {
      calls.firecrawl += 1;
      throw new Error('Error: HTTP 404: Not Found');
    },
  });
  const url = 'https://www.wowhead.com/forever/item=4536';
  await assert.rejects(
    fetchPage(url, opts),
    (e) => e.code === 'FIRECRAWL' && e.message === 'Error: HTTP 404: Not Found',
  );
  assert.equal(ledger(opts).creditsToday, 1);
  await assert.rejects(fetchPage(url, opts), (e) => e.code === 'RECENTLY_FAILED');
  assert.equal(calls.firecrawl, 1);
  assert.equal(ledger(opts).creditsToday, 1);
});

for (const [name, reply, code] of [
  ['a 404', { status: 404, text: '{"error":"Entity not found"}' }, 'HTTP_404'],
  ['a 410', { status: 410, text: '' }, 'HTTP_410'],
  [
    "a 200 whose body is Wowhead's Entity not found",
    { status: 200, text: '{"error":"Entity not found"}' },
    'NOT_FOUND',
  ],
]) {
  test(`a plain reply of ${name} is not found (Wowhead refuses with 403, PLAN.md D13): no firecrawl call, no credit, recorded as permanent`, async (t) => {
    const { calls, opts, time } = sandbox(t, { plain: async () => reply });
    await assert.rejects(fetchPage(TIP, { ...opts, maxAgeDays: 1 }), (e) => e.code === code);
    assert.equal(calls.firecrawl, 0);
    assert.equal(ledger(opts).creditsToday ?? 0, 0);
    assert.equal(cacheRecord(TIP, opts).failure.code, code);
    time.advanceDays(1);
    await assert.rejects(
      fetchPage(TIP, { ...opts, maxAgeDays: 1 }),
      (e) => e.code === 'RECENTLY_FAILED',
    );
  });
}

test('a plain 403 still falls through to firecrawl', async (t) => {
  const { calls, opts } = sandbox(t, { plain: async () => ({ status: 403, text: '' }) });
  const page = await fetchPage('https://www.wowhead.com/forever/item=8', opts);
  assert.equal(page.via, 'firecrawl');
  assert.equal(calls.firecrawl, 1);
});

test('webLimits.failureRetryDays sets the window and force bypasses it', async (t) => {
  const { calls, opts, time, setReply } = sandbox(t);
  const limits = { ...opts.limits, failureRetryDays: 1 };
  setReply({ status: 404, text: '' });
  await assert.rejects(
    fetchPage(TIP, { ...opts, limits, plainOnly: true }),
    (e) => e.code === 'HTTP_404',
  );
  await assert.rejects(
    fetchPage(TIP, { ...opts, limits, plainOnly: true, force: true }),
    (e) => e.code === 'HTTP_404',
  );
  assert.equal(calls.plain.length, 2, 'force fetched inside the window');
  time.advanceDays(1.5);
  await assert.rejects(
    fetchPage(TIP, { ...opts, limits, plainOnly: true }),
    (e) => e.code === 'HTTP_404',
  );
  assert.equal(calls.plain.length, 3, 'a 1-day window is over after a day and a half');
});

test('a credit limit is not a page failure, so the page is tried again once credit is back', async (t) => {
  const { calls, opts, time } = sandbox(t, {
    plain: async () => ({ status: 403, text: '' }),
    limits: { dailyCap: 0, researchBudget: 3, floor: 150 },
  });
  const url = 'https://www.wowhead.com/forever/item=7';
  await assert.rejects(fetchPage(url, opts), (e) => e.code === 'DAILY_CAP');
  assert.equal(cacheRecord(url, opts), null);
  time.advanceDays(1);
  await fetchPage(url, { ...opts, limits: { dailyCap: 1, researchBudget: 3, floor: 150 } });
  assert.equal(calls.firecrawl, 1);
});

test('each refusal carries a code and keeps its message', async (t) => {
  const forbidden = { plain: async () => ({ status: 403, text: '' }) };
  const floor = sandbox(t, { ...forbidden, remainingCredits: async () => 150 });
  await assert.rejects(
    fetchPage('https://www.wowhead.com/forever/item=1', floor.opts),
    (e) =>
      e.code === 'FLOOR' && e.message === 'firecrawl credits 150 are at or below the floor 150',
  );
  const daily = sandbox(t, {
    ...forbidden,
    limits: { dailyCap: 0, researchBudget: 3, floor: 150 },
  });
  await assert.rejects(
    fetchPage('https://www.wowhead.com/forever/item=1', daily.opts),
    (e) => e.code === 'DAILY_CAP' && e.message === 'daily cap of 0 credits is spent',
  );
  const research = sandbox(t, {
    ...forbidden,
    budget: 'research',
    limits: { dailyCap: 2, researchBudget: 0, floor: 150 },
  });
  await assert.rejects(
    fetchPage('https://www.wowhead.com/forever/item=1', research.opts),
    (e) => e.code === 'RESEARCH_BUDGET' && e.message === 'research budget of 0 credits is spent',
  );
  for (const e of [floor, daily, research]) assert.equal(e.calls.firecrawl, 0);
});

test('plain-only failures are typed WAF, HTTP_<status> and NETWORK; a cache-only miss is CACHE_MISS', async (t) => {
  const waf = sandbox(t, {
    plain: async () => ({
      status: 202,
      text: '<script>window.awsWafCookieDomainList = [];</script>',
    }),
  });
  await assert.rejects(fetchPage(TIP, { ...waf.opts, plainOnly: true }), (e) => e.code === 'WAF');
  const http = sandbox(t, { plain: async () => ({ status: 429, text: '' }) });
  await assert.rejects(
    fetchPage(TIP, { ...http.opts, plainOnly: true }),
    (e) => e.code === 'HTTP_429',
  );
  const net = sandbox(t, {
    plain: async () => {
      throw new Error('getaddrinfo ENOTFOUND');
    },
  });
  await assert.rejects(
    fetchPage(TIP, { ...net.opts, plainOnly: true }),
    (e) => e.code === 'NETWORK' && /ENOTFOUND/.test(e.message),
  );
  const miss = sandbox(t);
  await assert.rejects(
    fetchPage(TIP, { ...miss.opts, cacheOnly: true, maxAgeDays: Infinity }),
    (e) => e.code === 'CACHE_MISS',
  );
  assert.equal(miss.calls.plain.length, 0);
  await fetchPage(TIP, miss.opts);
  assert.equal(
    (await fetchPage(TIP, { ...miss.opts, cacheOnly: true, maxAgeDays: Infinity })).via,
    'cache',
  );
});

test('with no firecrawl function a fetch is plain only', async (t) => {
  const { opts } = sandbox(t, {
    plain: async () => ({ status: 403, text: '' }),
    firecrawl: undefined,
  });
  await assert.rejects(fetchPage(TIP, opts), (e) => e.code === 'HTTP_403');
});

test('a null research budget is no cap, and the floor still holds', async (t) => {
  const { calls, opts } = sandbox(t, {
    plain: async () => ({ status: 403, text: '' }),
    budget: 'research',
    limits: { dailyCap: 0, researchBudget: null, floor: 150 },
  });
  for (const n of [1, 2, 3, 4, 5])
    await fetchPage(`https://www.wowhead.com/forever/item=${n}`, opts);
  assert.equal(calls.firecrawl, 5);
  assert.equal(ledger(opts).researchUsed, 5);
  await assert.rejects(
    fetchPage('https://www.wowhead.com/forever/item=6', {
      ...opts,
      remainingCredits: async () => 150,
    }),
    (e) => e.code === 'FLOOR',
  );
});

test('the limiter spaces request starts by minIntervalMs and holds in-flight requests to its concurrency', async () => {
  let fake = 0;
  const limiter = createLimiter(
    { concurrency: 2, minIntervalMs: 100 },
    {
      clock: () => fake,
      sleep: async (ms) => {
        fake += ms;
      },
    },
  );
  const starts = [];
  let inFlight = 0;
  let peak = 0;
  await Promise.all(
    [1, 2, 3, 4, 5].map(() =>
      limiter(async () => {
        starts.push(fake);
        inFlight += 1;
        peak = Math.max(peak, inFlight);
        await new Promise((r) => setImmediate(r));
        inFlight -= 1;
      }),
    ),
  );
  assert.deepEqual(starts, [0, 100, 200, 300, 400]);
  assert.equal(peak, 2);
});

test('the limiter passes a result through and frees its slot after an error', async () => {
  const limiter = createLimiter({ concurrency: 1, minIntervalMs: 0 });
  await assert.rejects(
    limiter(async () => {
      throw new Error('boom');
    }),
    /boom/,
  );
  assert.equal(await limiter(async () => 42), 42);
});

test('fetchPage runs plain requests through opts.limiter for the url host', async (t) => {
  const hosts = [];
  const { opts } = sandbox(t, {
    limiter: (host) => (fn) => {
      hosts.push(host);
      return fn();
    },
  });
  await fetchPage(TIP, opts);
  assert.deepEqual(hosts, ['nether.wowhead.com']);
});

test('host limits: config entries override one host, others keep their defaults, unknown hosts use the * entry', () => {
  const limits = webLimits({ webLimits: { hosts: { 'nether.wowhead.com': { concurrency: 8 } } } });
  assert.deepEqual(hostLimits(limits, 'nether.wowhead.com'), {
    concurrency: 8,
    minIntervalMs: 100,
  });
  assert.deepEqual(hostLimits(limits, 'wago.tools'), hostLimits(webLimits(), 'wago.tools'));
  assert.deepEqual(hostLimits(webLimits(), 'nether.wowhead.com'), {
    concurrency: 4,
    minIntervalMs: 100,
  });
  assert.deepEqual(hostLimits(webLimits(), 'example.org'), LIMITS.hosts['*']);
  assert.equal(webLimits().failureRetryDays, 7);
  assert.equal(webLimits({ webLimits: { researchBudget: null } }).researchBudget, null);
});

test('the existing exports stay, and a plain caller that ignores the second argument still works', async (t) => {
  for (const name of [
    'LIMITS',
    'webLimits',
    'slug',
    'rawBody',
    'withLock',
    'fetchPage',
    'liveOptions',
  ])
    assert.ok(name in web, name);
  const { opts } = sandbox(t, { plain: async () => ({ status: 200, text: APPLE }) });
  const page = await fetchPage(TIP, opts);
  assert.equal(web.rawBody(page.text), APPLE);
  assert.match(
    page.text,
    /^url: .+\nfetchedAt: 2026-12-03T12:00:00\.000Z\nvia: plain\ntextHash: [0-9a-f]{16}\n\n/,
  );
});

test('parallel fetches of one url leave one readable record', async (t) => {
  const { opts } = sandbox(t);
  await Promise.all([1, 2, 3, 4].map(() => fetchPage(TIP, opts)));
  assert.equal(cacheRecord(TIP, opts).hash, APPLE_SHA256);
});

test('withLock queues callers in one process instead of failing them on the lock file', async (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'with-lock-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const ledger = join(dir, 'refresh.json');
  let inside = 0;
  let most = 0;
  const hold = async (i) => {
    inside += 1;
    most = Math.max(most, inside);
    await new Promise((r) => setTimeout(r, 300));
    inside -= 1;
    return i;
  };
  const done = await Promise.all(
    Array.from({ length: 20 }, (_, i) => web.withLock(ledger, () => hold(i))),
  );
  assert.deepEqual(
    done,
    Array.from({ length: 20 }, (_, i) => i),
  );
  assert.equal(most, 1);
});
