// Reads web pages outside the game for research and refreshes. A plain fetch goes first; a site that refuses it
// (403, 429, a challenge page) is read through the firecrawl CLI, which spends credits. Pages are cached under
// data/web-cache/<host>/ with their url, fetch date, route and textHash (guide-text.mjs). Raw mode (`--raw`, opts.raw)
// keeps the page's HTML (firecrawl `--format rawHtml`) under data/web-cache/.raw/<host>/<name>.html instead. Usage:
//   node tools/web.mjs fetch <url> [--raw] [--max-age <days>] [--budget daily|research] [--plain-only] [--force]
// Credit limits (data/refresh.json `web`, shared by every process through a lock file): no firecrawl call at or
// below the floor of remaining credits; `daily` allows dailyCap credits a day, `research` a total researchBudget
// (null: no cap for either). tauracle.config.json `webLimits` overrides each (webLimits()), plus:
//   failureRetryDays  a url whose last fetch failed permanently is not fetched again for this many days unless
//                     opts.force
//   hosts             { <host>|'*': { concurrency, minIntervalMs } } for plain requests (createLimiter)
//
// Failure classes (failureClass): transient is HTTP 5xx, 429, a network error or timeout, a challenge page, a
// firecrawl CLI error whose text shows one of those or that never reached firecrawl (error.reached === false), and a
// failed credit-usage check; everything else (404, 410, ...) is permanent. A transient failure is retried within
// the call opts.retries times (default 2) after RETRY.delaysMs (1 s, 4 s) or the reply's Retry-After when that is
// at most RETRY.maxRetryAfterMs, and its record never blocks the next call. A plain failure in front of a firecrawl
// fallback is retried only for 5xx and network errors; refusals go straight to firecrawl. A scrape retry reserves a
// new credit only when the failed attempt reached firecrawl. A credit-usage check that still fails rejects with
// CREDIT_CHECK and records nothing. opts.sleep (ms) and opts.log (line) are injectable.
//
// Cache index: one JSON record per cached url at <root>/.index/<host>/<name>.json, <root> being the markdown or the
// raw cache root and <host>/<name> the body file's slug:
//   { url, path: '<host>/<name>', via: 'plain'|'firecrawl', hash: sha256 hex of the body, etag, lastModified,
//     fetchedAt: ISO time of the last 200 or 304, failure?: { at, code, reason, status? } }
// failure.transient is true on a transient failure the code and reason alone do not show (a CLI that never ran).
// A url that only ever failed has a record with url and failure alone. Body files and records are written to a
// temporary file and renamed into place, each record under withLock on its own path, so concurrent processes see
// either the old or the new copy. A refetch of a plain copy past maxAge sends its ETag and Last-Modified as
// If-None-Match and If-Modified-Since; a 304 updates only the record's fetchedAt (and a new ETag or Last-Modified).
//
// fetchPage resolves { via: cache|not-modified|plain|firecrawl, path, text, hash, changed } and rejects with an
// Error whose `code` callers branch on: FLOOR, DAILY_CAP, RESEARCH_BUDGET, CREDIT_CHECK (credit limits and a failed
// credit check, never recorded as a page failure), CACHE_MISS (opts.cacheOnly), RECENTLY_FAILED (err.via 'recently-failed', err.failure the record),
// FIRECRAWL, and for plain-only fetches WAF, HTTP_<status> or NETWORK.
import { createHash, randomBytes } from "node:crypto";
import {
  closeSync,
  existsSync,
  mkdirSync,
  openSync,
  readFileSync,
  renameSync,
  rmSync,
  statSync,
  writeFileSync,
} from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";

import { repoRoot } from "./config.mjs";
import { textHash } from "./guide-text.mjs";
import { byCodeUnit } from "./order.mjs";
import { printLine } from "./print.mjs";
import { runProcess } from "./process.mjs";

export const LIMITS = {
  dailyCap: 8,
  researchBudget: 200,
  floor: 150,
  failureRetryDays: 7,
  hosts: {
    "*": { concurrency: 2, minIntervalMs: 250 },
    "nether.wowhead.com": { concurrency: 4, minIntervalMs: 100 },
    "wago.tools": { concurrency: 2, minIntervalMs: 250 },
  },
};
const DAY_MS = 86400000;

const pause = (ms) => new Promise((r) => setTimeout(r, ms));

/** The limits every caller uses: tauracle.config.json `webLimits` over LIMITS, `hosts` merged per host. */
export const webLimits = (config = {}) => ({
  ...LIMITS,
  ...config.webLimits,
  hosts: { ...LIMITS.hosts, ...config.webLimits?.hosts },
});

/** { concurrency, minIntervalMs } for a host: its own entry over the '*' entry. */
export const hostLimits = (limits, host) => ({
  ...LIMITS.hosts["*"],
  ...limits?.hosts?.["*"],
  ...LIMITS.hosts[host],
  ...limits?.hosts?.[host],
});

const REFUSED =
  /<title>\s*(Just a moment|Attention Required)|cf-chl|challenge-platform|awsWafCookieDomainList|gokuProps/i;

const RETRY = { delaysMs: [1000, 4000], maxRetryAfterMs: 60000 };
const TRANSIENT_CODE = /^(HTTP_5\d\d|HTTP_429|NETWORK|WAF|CREDIT_CHECK)$/;
const TRANSIENT_TEXT =
  /\b(?:HTTP|status(?: code)?)[\s:]*(?:5\d\d|429)\b|bad gateway|service unavailable|gateway time-?out|too many requests|rate[- ]limit|timed out|timeout|ETIMEDOUT|ECONNRESET|ECONNREFUSED|ECONNABORTED|EAI_AGAIN|ENOTFOUND|ENETUNREACH|EHOSTUNREACH|EPIPE|socket hang up|fetch failed|network/i;

/** 'transient' or 'permanent' for a failure { code, reason, transient? }; see the header. */
export const failureClass = (failure) =>
  failure.transient ||
  TRANSIENT_CODE.test(failure.code ?? "") ||
  (failure.code === "FIRECRAWL" && TRANSIENT_TEXT.test(failure.reason ?? ""))
    ? "transient"
    : "permanent";

const typed = (code, message, extra = {}) =>
  Object.assign(
    new Error(message, extra.cause ? { cause: extra.cause } : undefined),
    { code },
    extra,
  );

/** Milliseconds a Retry-After value (seconds or an HTTP date) asks for, or undefined. */
export function retryAfterMs(value, now) {
  if (value == null) return undefined;
  const s = String(value).trim();
  if (/^\d+$/.test(s)) return Number(s) * 1000;
  const at = Date.parse(s);
  return Number.isNaN(at) ? undefined : Math.max(0, at - now().getTime());
}

/** The wait before retry number attempt + 1, or null when the server asks for more than RETRY.maxRetryAfterMs. */
function retryDelay(attempt, retryAfter, now) {
  const asked = retryAfterMs(retryAfter, now);
  if (asked === undefined) return RETRY.delaysMs[Math.min(attempt, RETRY.delaysMs.length - 1)];
  return asked <= RETRY.maxRetryAfterMs ? asked : null;
}

/** { host, name } of the cache file for a url, under the cache root. */
export const slug = (url, ext = "md") => {
  const u = new URL(url);
  return {
    host: u.hostname,
    name: `${(u.pathname + u.search).replace(/[^A-Za-z0-9=._-]+/g, "_").replace(/^_+|_+$/g, "") || "index"}.${ext}`,
  };
};

/** The page body of a cache file: everything after the header's blank line. */
export const rawBody = (text) => text.slice(text.indexOf("\n\n") + 2);

const sha256 = (text) => createHash("sha256").update(text).digest("hex");

function locate(url, { cacheRoot, rawCacheRoot, raw = false }) {
  const root = raw ? rawCacheRoot : cacheRoot;
  const { host, name } = slug(url, raw ? "html" : "md");
  return {
    host,
    rel: `${host}/${name}`,
    path: join(root, host, name),
    recordPath: join(root, ".index", host, `${name}.json`),
  };
}

/** The codes of a file another program holds. cpSync gives Windows' sharing violation as EPIPE and its refused access as EIO. */
const BUSY = new Set(["EPERM", "EACCES", "EBUSY", "EPIPE", "EIO"]);

/** What `action` returns, tried again for up to `ms` while another program (a peer, a virus scanner) holds its file (Windows). */
export function retryBusy(action, ms = 200) {
  for (const end = Date.now() + ms; ; ) {
    try {
      return action();
    } catch (error) {
      if (!BUSY.has(error.code) || Date.now() >= end) throw error;
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 10);
    }
  }
}

/** Writes through a temporary file renamed into place. */
export function writeAtomic(path, text) {
  mkdirSync(dirname(path), { recursive: true });
  const tmp = `${path}.${process.pid}.${randomBytes(4).toString("hex")}.tmp`;
  writeFileSync(tmp, text);
  try {
    retryBusy(() => renameSync(tmp, path));
  } catch (error) {
    rmSync(tmp, { force: true });
    throw error;
  }
}

const readRecord = (recordPath) =>
  existsSync(recordPath) ? JSON.parse(readFileSync(recordPath, "utf8")) : null;

/** The cache-index record of a url (see the header), or null; opts carries cacheRoot, rawCacheRoot and raw. */
export const cacheRecord = (url, opts) => readRecord(locate(url, opts).recordPath);

/** Replaces the url's record with change(previous record) under the record's lock. */
const updateRecord = (recordPath, change) =>
  withLock(recordPath, async () => {
    const next = change(readRecord(recordPath));
    writeAtomic(recordPath, `${JSON.stringify(next, null, 2)}\n`);
    return next;
  });

const lockQueues = new Map();

/** Runs body while holding the lock file beside the shared ledger (data/refresh.json); callers in one process queue. */
export function withLock(ledgerPath, body) {
  const before = lockQueues.get(ledgerPath) ?? Promise.resolve();
  const run = before.then(() => withFileLock(ledgerPath, body));
  const tail = run.catch(() => {});
  lockQueues.set(ledgerPath, tail);
  tail.then(() => {
    if (lockQueues.get(ledgerPath) === tail) lockQueues.delete(ledgerPath);
  });
  return run;
}

async function withFileLock(ledgerPath, body) {
  const lock = `${ledgerPath}.lock`;
  mkdirSync(dirname(ledgerPath), { recursive: true });
  for (let tries = 0; ; tries += 1) {
    try {
      closeSync(openSync(lock, "wx"));
      break;
    } catch (error) {
      if (error.code !== "EEXIST") throw error;
      if (Date.now() - statSync(lock).mtimeMs > 60000) rmSync(lock, { force: true });
      if (tries > 200) throw new Error(`could not take ${lock}`);
      await pause(25);
    }
  }
  try {
    return await body();
  } finally {
    rmSync(lock, { force: true });
  }
}

const BALANCE_MAX_AGE_MS = 60000;
const BALANCE_RECHECK_MARGIN = 1000;

/** Reserves one firecrawl credit in the shared ledger or throws with the limit that stops it. */
async function reserveCredit({ ledgerPath, now, remainingCredits, budget, limits }) {
  return withLock(ledgerPath, async () => {
    const ledger = existsSync(ledgerPath) ? JSON.parse(readFileSync(ledgerPath, "utf8")) : {};
    const day = now().toISOString().slice(0, 10);
    const web = ledger.web ?? {};
    if (web.day !== day) Object.assign(web, { day, creditsToday: 0 });
    web.researchUsed ??= 0;
    let remaining;
    const at = now().getTime();
    const fresh =
      web.balanceAt != null && at - web.balanceAt < BALANCE_MAX_AGE_MS && at >= web.balanceAt;
    if (fresh && web.remaining - limits.floor > BALANCE_RECHECK_MARGIN) remaining = web.remaining;
    else {
      try {
        remaining = await remainingCredits();
      } catch (error) {
        throw typed("CREDIT_CHECK", `firecrawl credit check failed: ${error.message}`, {
          cause: error,
        });
      }
      web.balanceAt = at;
    }
    if (remaining <= limits.floor)
      throw typed(
        "FLOOR",
        `firecrawl credits ${remaining} are at or below the floor ${limits.floor}`,
      );
    if (
      budget === "research" &&
      limits.researchBudget != null &&
      web.researchUsed >= limits.researchBudget
    )
      throw typed(
        "RESEARCH_BUDGET",
        `research budget of ${limits.researchBudget} credits is spent`,
      );
    if (budget !== "research" && limits.dailyCap != null && web.creditsToday >= limits.dailyCap)
      throw typed("DAILY_CAP", `daily cap of ${limits.dailyCap} credits is spent`);
    if (budget === "research") web.researchUsed += 1;
    else web.creditsToday += 1;
    Object.assign(web, {
      dailyCap: limits.dailyCap,
      researchBudget: limits.researchBudget,
      floor: limits.floor,
      remaining: remaining - 1,
    });
    writeAtomic(ledgerPath, `${JSON.stringify({ ...ledger, web }, null, 2)}\n`);
    return web;
  });
}

/**
 * A limiter: limit(fn) runs fn with at most `concurrency` in flight and starts spaced at least minIntervalMs apart.
 * clock and sleep are injectable for tests.
 */
export function createLimiter(
  { concurrency = 1, minIntervalMs = 0 } = {},
  { clock = Date.now, sleep = pause } = {},
) {
  let active = 0;
  let nextStart = Number.NEGATIVE_INFINITY;
  const waiting = [];
  const pump = () => {
    while (active < concurrency && waiting.length) {
      active += 1;
      waiting.shift()();
    }
  };
  return async (fn) => {
    await new Promise((resolve) => {
      waiting.push(resolve);
      pump();
    });
    try {
      const at = clock();
      const start = Math.max(at, nextStart);
      nextStart = start + minIntervalMs;
      if (start > at) await sleep(start - at);
      return await fn();
    } finally {
      active -= 1;
      pump();
    }
  };
}

/** A host -> limiter function sharing one limiter per host for every caller in this process. */
const processLimiters = new Map();
const hostLimiter = (limits) => (host) => {
  if (!processLimiters.has(host))
    processLimiters.set(host, createLimiter(hostLimits(limits, host)));
  return processLimiters.get(host);
};

/**
 * The plain request's outcome: { ok, status, text, etag, lastModified }, { notModified, ... } or
 * { failure: { code, reason, status? }, retryAfter? }.
 */
async function plainRequest(url, opts, headers) {
  const { host } = new URL(url);
  const limit = opts.limiter ? opts.limiter(host) : (fn) => fn();
  let res;
  try {
    res = await limit(() => opts.plain(url, { headers }));
  } catch (error) {
    return { failure: { code: "NETWORK", reason: error.message } };
  }
  if (res.status === 304)
    return { notModified: true, etag: res.etag, lastModified: res.lastModified };
  if (res.status < 200 || res.status >= 300)
    return {
      failure: { code: `HTTP_${res.status}`, reason: `HTTP ${res.status}`, status: res.status },
      retryAfter: res.retryAfter,
    };
  if (REFUSED.test(res.text))
    return {
      failure: { code: "WAF", reason: `challenge page (HTTP ${res.status})`, status: res.status },
    };
  if (ENTITY_NOT_FOUND.test(res.text))
    return {
      failure: {
        code: "NOT_FOUND",
        reason: `Entity not found (HTTP ${res.status})`,
        status: res.status,
      },
    };
  return { ok: true, text: res.text, etag: res.etag, lastModified: res.lastModified };
}

const PLAIN_BEFORE_FALLBACK = /^(HTTP_5\d\d|NETWORK)$/;
/** Wowhead refuses a plain request with 403 or a challenge page, so these mean the url has no page: no firecrawl. */
const NOT_FOUND = /^(HTTP_404|HTTP_410|NOT_FOUND)$/;
const ENTITY_NOT_FOUND = /^\s*\{\s*"error"\s*:\s*"Entity not found"\s*\}\s*$/;

const fresh = (at, maxAgeDays, now) =>
  maxAgeDays !== undefined && at && now() - new Date(at) <= maxAgeDays * DAY_MS;

/** Fetches a url through the cache; see the header for the limits, raw mode, the index and the result. */
export async function fetchPage(url, opts) {
  const { now, maxAgeDays, raw = false, force = false } = opts;
  const { rel, path, recordPath } = locate(url, opts);
  const record = readRecord(recordPath);
  const cachedText = existsSync(path) ? readFileSync(path, "utf8") : null;
  const headerAt = cachedText ? /^fetchedAt: (.+)$/m.exec(cachedText)?.[1] : undefined;
  const lastAt = [headerAt, record?.fetchedAt].filter(Boolean).sort(byCodeUnit).at(-1);
  const hashOf = (text) =>
    record?.hash && record.path === rel ? record.hash : sha256(rawBody(text));
  if (cachedText && fresh(lastAt, maxAgeDays, now))
    return { via: "cache", path, text: cachedText, hash: hashOf(cachedText), changed: false };
  if (opts.cacheOnly) throw typed("CACHE_MISS", "not cached (cache only reads no network)");

  const failure = record?.failure;
  const retryDays = opts.limits?.failureRetryDays ?? LIMITS.failureRetryDays;
  if (
    failure &&
    !force &&
    failureClass(failure) === "permanent" &&
    now() - new Date(failure.at) < retryDays * DAY_MS
  ) {
    const after = new Date(new Date(failure.at).getTime() + retryDays * DAY_MS).toISOString();
    throw typed(
      "RECENTLY_FAILED",
      `failed ${failure.at} (${failure.reason}); not retried before ${after}`,
      { via: "recently-failed", failure },
    );
  }
  const recordFailure = (f) =>
    updateRecord(recordPath, (prev) => ({
      ...(prev ?? { url }),
      failure: { at: now().toISOString(), ...f },
    }));
  const retries = opts.retries ?? RETRY.delaysMs.length;
  const sleep = opts.sleep ?? pause;
  const log = opts.log ?? (() => {});
  /** Waits before retry number attempt + 1 and resolves true, or resolves false when no retry is left or allowed. */
  const backoff = async (attempt, code, retryAfter) => {
    const ms = attempt < retries ? retryDelay(attempt, retryAfter, now) : null;
    if (ms === null) return false;
    log(`retry url=${url} code=${code} attempt=${attempt + 2} waitMs=${ms}`);
    await sleep(ms);
    return true;
  };

  const validators = {};
  if (cachedText && record?.via === "plain" && record.path === rel) {
    if (record.etag) validators["If-None-Match"] = record.etag;
    if (record.lastModified) validators["If-Modified-Since"] = record.lastModified;
  }
  const fallback = !opts.plainOnly && typeof opts.firecrawl === "function";
  let plain;
  for (let attempt = 0; ; attempt += 1) {
    plain = await plainRequest(url, opts, validators);
    const code = plain.failure?.code;
    const retryable =
      code &&
      failureClass(plain.failure) === "transient" &&
      (!fallback || PLAIN_BEFORE_FALLBACK.test(code));
    if (!retryable || !(await backoff(attempt, code, plain.retryAfter))) break;
  }
  if (plain.notModified && Object.keys(validators).length) {
    await updateRecord(recordPath, (prev) => {
      const { failure: _cleared, ...kept } = prev;
      return {
        ...kept,
        etag: plain.etag ?? prev.etag,
        lastModified: plain.lastModified ?? prev.lastModified,
        fetchedAt: now().toISOString(),
      };
    });
    return { via: "not-modified", path, text: cachedText, hash: record.hash, changed: false };
  }

  let via = "plain";
  let body;
  if (plain.ok) body = plain.text;
  else {
    const failed = plain.failure ?? {
      code: `HTTP_304`,
      reason: "HTTP 304 to an unconditional request",
      status: 304,
    };
    if (!fallback || NOT_FOUND.test(failed.code)) {
      await recordFailure(failed);
      throw typed(failed.code, `${url}: ${failed.reason}`);
    }
    via = "firecrawl";
    let reserved = false;
    for (let attempt = 0; ; attempt += 1) {
      for (let check = 0; !reserved; check += 1) {
        try {
          await reserveCredit(opts);
          reserved = true;
        } catch (error) {
          if (error.code !== "CREDIT_CHECK" || !(await backoff(check, error.code))) throw error;
        }
      }
      try {
        body = await opts.firecrawl(url, raw ? "rawHtml" : "markdown");
        break;
      } catch (error) {
        const reached = error.reached ?? true;
        const scrapeFailure = {
          code: "FIRECRAWL",
          reason: error.message,
          ...(reached ? {} : { transient: true }),
        };
        if (failureClass(scrapeFailure) === "transient" && (await backoff(attempt, "FIRECRAWL"))) {
          reserved = !reached;
          continue;
        }
        await recordFailure(scrapeFailure);
        throw typed("FIRECRAWL", error.message, {
          cause: error,
          ...(reached ? {} : { transient: true }),
        });
      }
    }
  }
  const fetchedAt = now().toISOString();
  const hash = sha256(body);
  const guideHash = raw ? hash.slice(0, 16) : textHash(body);
  const text = `url: ${url}\nfetchedAt: ${fetchedAt}\nvia: ${via}\ntextHash: ${guideHash}\n\n${body}`;
  let previousHash;
  await updateRecord(recordPath, (prev) => {
    previousHash = prev?.hash;
    writeAtomic(path, text);
    return {
      url,
      path: rel,
      via,
      hash,
      etag: plain.ok ? (plain.etag ?? null) : null,
      lastModified: plain.ok ? (plain.lastModified ?? null) : null,
      fetchedAt,
    };
  });
  return { via, path, text, hash, changed: previousHash !== hash };
}

const FIRECRAWL = join(homedir(), ".local", "bin", "firecrawl.ps1");

/** What the firecrawl command printed; rejects when it fails or hangs, with `reached` false when it never ran. */
async function firecrawlCli(config, ...args) {
  const r = await runProcess(
    "pwsh",
    ["-NoProfile", "-File", config.firecrawl ?? FIRECRAWL, ...args],
    { timeout: 5 * 60000 },
  );
  if (r.code)
    throw Object.assign(new Error(r.stderr || r.stdout || `firecrawl exit=${r.code}`), {
      reached: r.started,
    });
  return r.stdout;
}

export function liveOptions(config = {}) {
  const limits = webLimits(config);
  return {
    cacheRoot: join(repoRoot, "data", "web-cache"),
    rawCacheRoot: join(repoRoot, "data", "web-cache", ".raw"),
    ledgerPath: join(repoRoot, "data", "refresh.json"),
    now: () => new Date(),
    limits,
    limiter: hostLimiter(limits),
    plain: async (url, { headers = {} } = {}) => {
      const res = await fetch(url, {
        headers: {
          "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64)",
          Accept: "text/html",
          ...headers,
        },
        signal: AbortSignal.timeout(60000),
      });
      return {
        status: res.status,
        text: await res.text(),
        etag: res.headers.get("etag") ?? undefined,
        lastModified: res.headers.get("last-modified") ?? undefined,
        retryAfter: res.headers.get("retry-after") ?? undefined,
      };
    },
    firecrawl: async (url, format = "markdown") => {
      const out = join(
        repoRoot,
        "data",
        "web-cache",
        `.firecrawl-out.${process.pid}.${randomBytes(6).toString("hex")}.${format === "rawHtml" ? "html" : "md"}`,
      );
      mkdirSync(dirname(out), { recursive: true });
      const shape = format === "rawHtml" ? ["--format", "rawHtml"] : ["--only-main-content"];
      const script = config.firecrawl ?? FIRECRAWL;
      if (!existsSync(script))
        throw Object.assign(new Error(`firecrawl CLI not found at ${script}`), { reached: false });
      await firecrawlCli(config, "scrape", url, ...shape, "-o", out);
      const text = readFileSync(out, "utf8");
      rmSync(out, { force: true });
      return text;
    },
    remainingCredits: async () => {
      const stdout = await firecrawlCli(config, "credit-usage");
      const m = /Remaining Credits:\s*([\d,]+)/.exec(stdout);
      if (!m) throw new Error("firecrawl credit-usage printed no remaining credits");
      return Number(m[1].replace(/,/g, ""));
    },
  };
}

if (import.meta.main) {
  const [action, url, ...rest] = process.argv.slice(2);
  if (action !== "fetch" || !url)
    throw new Error(
      "usage: node tools/web.mjs fetch <url> [--raw] [--max-age <days>] [--budget daily|research] [--plain-only] [--force]",
    );
  const flag = (name) => {
    const i = rest.indexOf(name);
    return i >= 0 ? rest[i + 1] : undefined;
  };
  const configPath = join(repoRoot, "tauracle.config.json");
  const config = existsSync(configPath) ? JSON.parse(readFileSync(configPath, "utf8")) : {};
  const maxAge = flag("--max-age");
  try {
    const page = await fetchPage(url, {
      ...liveOptions(config),
      maxAgeDays: maxAge === undefined ? undefined : Number(maxAge),
      budget: flag("--budget") ?? "daily",
      raw: rest.includes("--raw"),
      plainOnly: rest.includes("--plain-only"),
      force: rest.includes("--force"),
    });
    printLine(
      `via=${page.via} path=${page.path} bytes=${page.text.length} hash=${page.hash} changed=${page.changed}`,
    );
  } catch (error) {
    console.error(
      `fetch failed url=${url} code=${error.code ?? "UNKNOWN"} via=${error.via ?? "none"} reason="${error.message}"`,
    );
    process.exitCode = 1;
  }
}
