// Reads web pages outside the game for research and refreshes. A plain fetch goes first; a site that refuses it
// (403, 429, a challenge page) is read through the firecrawl CLI, which spends credits. Pages are cached under
// data/web-cache/<host>/ with their url, fetch date, route and textHash (guide-text.mjs). Raw mode (`--raw`, opts.raw)
// keeps the page's HTML (firecrawl `--format rawHtml`) under data/web-cache/.raw/<host>/<name>.html instead. Usage:
//   node tools/web.mjs fetch <url> [--raw] [--max-age <days>] [--budget daily|research]
// Credit limits (data/refresh.json `web`, shared by every process through a lock file): no firecrawl call at or
// below the floor of remaining credits; `daily` allows dailyCap credits a day (null: no cap), `research` a total
// researchBudget. tauracle.config.json `webLimits` overrides each (webLimits()).
import { execFile } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, openSync, closeSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { promisify } from 'node:util';
import { repoRoot } from './config.mjs';
import { textHash } from './guide-text.mjs';

const run = promisify(execFile);
export const LIMITS = { dailyCap: 8, researchBudget: 200, floor: 150 };

/** The credit limits every caller uses: tauracle.config.json `webLimits` over LIMITS; `dailyCap: null` is no daily cap. */
export const webLimits = (config = {}) => ({ ...LIMITS, ...config.webLimits });
const REFUSED = /<title>\s*(Just a moment|Attention Required)|cf-chl|challenge-platform|awsWafCookieDomainList|gokuProps/i;

/** { host, name } of the cache file for a url, under the cache root. */
export const slug = (url, ext = 'md') => {
  const u = new URL(url);
  return { host: u.hostname, name: `${(u.pathname + u.search).replace(/[^A-Za-z0-9=._-]+/g, '_').replace(/^_+|_+$/g, '') || 'index'}.${ext}` };
};

/** The page body of a cache file: everything after the header's blank line. */
export const rawBody = (text) => text.slice(text.indexOf('\n\n') + 2);

function readCache(path, maxAgeDays, now) {
  if (maxAgeDays === undefined || !existsSync(path)) return null;
  const text = readFileSync(path, 'utf8');
  const at = /^fetchedAt: (.+)$/m.exec(text)?.[1];
  if (!at || now() - new Date(at) > maxAgeDays * 86400000) return null;
  return text;
}

/** Runs body while holding the lock file beside the shared ledger (data/refresh.json). */
export async function withLock(ledgerPath, body) {
  const lock = `${ledgerPath}.lock`;
  mkdirSync(dirname(ledgerPath), { recursive: true });
  for (let tries = 0; ; tries += 1) {
    try {
      closeSync(openSync(lock, 'wx'));
      break;
    } catch (error) {
      if (error.code !== 'EEXIST') throw error;
      if (Date.now() - statSync(lock).mtimeMs > 60000) rmSync(lock, { force: true });
      if (tries > 200) throw new Error(`could not take ${lock}`);
      await new Promise((r) => setTimeout(r, 25));
    }
  }
  try {
    return await body();
  } finally {
    rmSync(lock, { force: true });
  }
}

/** Reserves one firecrawl credit in the shared ledger or throws with the limit that stops it. */
async function reserveCredit({ ledgerPath, now, remainingCredits, budget, limits }) {
  return withLock(ledgerPath, async () => {
    const ledger = existsSync(ledgerPath) ? JSON.parse(readFileSync(ledgerPath, 'utf8')) : {};
    const day = now().toISOString().slice(0, 10);
    const web = ledger.web ?? {};
    if (web.day !== day) Object.assign(web, { day, creditsToday: 0 });
    web.researchUsed ??= 0;
    const remaining = await remainingCredits();
    if (remaining <= limits.floor) throw new Error(`firecrawl credits ${remaining} are at or below the floor ${limits.floor}`);
    if (budget === 'research' && web.researchUsed >= limits.researchBudget) throw new Error(`research budget of ${limits.researchBudget} credits is spent`);
    if (budget !== 'research' && limits.dailyCap != null && web.creditsToday >= limits.dailyCap) throw new Error(`daily cap of ${limits.dailyCap} credits is spent`);
    if (budget === 'research') web.researchUsed += 1;
    else web.creditsToday += 1;
    Object.assign(web, { dailyCap: limits.dailyCap, researchBudget: limits.researchBudget, floor: limits.floor, remaining: remaining - 1 });
    writeFileSync(ledgerPath, `${JSON.stringify({ ...ledger, web }, null, 2)}\n`);
    return web;
  });
}

/** { via: cache|plain|firecrawl, path, text } for a url; see the header for the limits and raw mode. */
export async function fetchPage(url, opts) {
  const { cacheRoot, rawCacheRoot, now, maxAgeDays, raw = false } = opts;
  const { host, name } = slug(url, raw ? 'html' : 'md');
  const path = join(raw ? rawCacheRoot : cacheRoot, host, name);
  const cached = readCache(path, maxAgeDays, now);
  if (cached) return { via: 'cache', path, text: cached };
  let via = 'plain';
  let body;
  const plain = await opts.plain(url).catch(() => ({ status: 0, text: '' }));
  if (plain.status >= 200 && plain.status < 300 && !REFUSED.test(plain.text)) body = plain.text;
  else {
    await reserveCredit(opts);
    via = 'firecrawl';
    body = await opts.firecrawl(url, raw ? 'rawHtml' : 'markdown');
  }
  const hash = raw ? createHash('sha256').update(body).digest('hex').slice(0, 16) : textHash(body);
  const text = `url: ${url}\nfetchedAt: ${now().toISOString()}\nvia: ${via}\ntextHash: ${hash}\n\n${body}`;
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, text);
  return { via, path, text };
}

const FIRECRAWL = join(homedir(), '.local', 'bin', 'firecrawl.ps1');

function firecrawlArgs(config, ...args) {
  return ['-NoProfile', '-File', config.firecrawl ?? FIRECRAWL, ...args];
}

export function liveOptions(config = {}) {
  return {
    cacheRoot: join(repoRoot, 'data', 'web-cache'),
    rawCacheRoot: join(repoRoot, 'data', 'web-cache', '.raw'),
    ledgerPath: join(repoRoot, 'data', 'refresh.json'),
    now: () => new Date(),
    limits: webLimits(config),
    plain: async (url) => {
      const res = await fetch(url, { headers: { 'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)', Accept: 'text/html' } });
      return { status: res.status, text: await res.text() };
    },
    firecrawl: async (url, format = 'markdown') => {
      const out = join(repoRoot, 'data', 'web-cache', `.firecrawl-out.${format === 'rawHtml' ? 'html' : 'md'}`);
      mkdirSync(dirname(out), { recursive: true });
      const shape = format === 'rawHtml' ? ['--format', 'rawHtml'] : ['--only-main-content'];
      await run('pwsh', firecrawlArgs(config, 'scrape', url, ...shape, '-o', out), { maxBuffer: 1 << 26 });
      const text = readFileSync(out, 'utf8');
      rmSync(out, { force: true });
      return text;
    },
    remainingCredits: async () => {
      const { stdout } = await run('pwsh', firecrawlArgs(config, 'credit-usage'));
      const m = /Remaining Credits:\s*([\d,]+)/.exec(stdout);
      if (!m) throw new Error('firecrawl credit-usage printed no remaining credits');
      return Number(m[1].replace(/,/g, ''));
    },
  };
}

if (import.meta.main) {
  const [action, url, ...rest] = process.argv.slice(2);
  if (action !== 'fetch' || !url) throw new Error('usage: node tools/web.mjs fetch <url> [--raw] [--max-age <days>] [--budget daily|research]');
  const flag = (name) => { const i = rest.indexOf(name); return i >= 0 ? rest[i + 1] : undefined; };
  const configPath = join(repoRoot, 'tauracle.config.json');
  const config = existsSync(configPath) ? JSON.parse(readFileSync(configPath, 'utf8')) : {};
  const maxAge = flag('--max-age');
  const page = await fetchPage(url, { ...liveOptions(config), maxAgeDays: maxAge === undefined ? undefined : Number(maxAge), budget: flag('--budget') ?? 'daily', raw: rest.includes('--raw') });
  console.log(`via=${page.via} path=${page.path} bytes=${page.text.length}`);
}
