// Wowhead Forever tooltip collector: nether.wowhead.com/forever/tooltip/<type>/<id> for every id of item, npc, object,
// quest, spell and zone, parsed into contract records (.work/tauracle/forever-contract.md, tools/forever/lib/tooltip.mjs).
//   node tools/forever/tooltips.mjs [--type <t>[,<t>]] [--ids a-b] [--dry-run] [--max <n>] [--max-age <days>]
//                                   [--config <tauracle.config.json>] [--out <data/forever/out>] [--questie <QuestieDB folder>]
// Ids per type: <out>/wowhead-list/<type>.jsonl, else <out>/db2/<type>.jsonl, else --ids (which narrows a list too).
// Writes <out>/wowhead-tooltip/<type>.jsonl and manifest.json; the raw bodies live in tools/web.mjs's cache under
// <forever>/raw/wowhead-tooltip, the progress in <forever>/state/wowhead-tooltip.json (written every 50 ids).
// Requests: plain only, through web.mjs's per-host limiter (webLimits.hosts, nether 4 at 100 ms) and its ETag store, so a
// rerun within --max-age days (default 1) reads the cache and a later one sends If-None-Match (304 = cached copy). A
// 429/503 pauses every request (Retry-After, else exponential). A 404 is not asked again inside web.mjs's failure
// window; a transient failure (429, 5xx, network, challenge page) is asked again on the next run. A run stopped by
// --max or a kill resumes: ids up to the state's watermark are read from the cache whatever their age.
import { createHash, randomBytes } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { parseArgs } from 'node:util';
import { addonRoot, repoRoot } from '../config.mjs';
import { ParseError, areaMap } from '../consensus.mjs';
import { fetchPage, hostLimits, liveOptions, rawBody } from '../web.mjs';
import { SOURCE, TYPES, toRecord, tooltipUrl, withBackoff } from './lib/tooltip.mjs';

export const STATE_EVERY = 50;
export const PROGRESS_EVERY = 500;
const MISSING_CAP = 1000;
const HOST = 'nether.wowhead.com';
const TRANSIENT = /^(HTTP_429|HTTP_5\d\d|NETWORK|WAF)$/;
const VIA = ['cache', 'not-modified', 'plain'];

const readJson = (path, fallback) => (existsSync(path) ? JSON.parse(readFileSync(path, 'utf8')) : fallback);

function writeAtomic(path, text) {
  mkdirSync(dirname(path), { recursive: true });
  const tmp = `${path}.${process.pid}.${randomBytes(4).toString('hex')}.tmp`;
  writeFileSync(tmp, text);
  try {
    renameSync(tmp, path);
  } catch (error) {
    rmSync(tmp, { force: true });
    throw error;
  }
}

/** `a-b` (or one id) -> [a, b]. */
export function parseRange(arg) {
  const m = /^(\d+)(?:-(\d+))?$/.exec(String(arg).trim());
  if (!m) throw new Error(`--ids takes a-b, got ${arg}`);
  const [a, b] = [Number(m[1]), Number(m[2] ?? m[1])];
  if (b < a) throw new Error(`--ids ${arg}: the end is below the start`);
  return [a, b];
}

const idsOf = (path) => [...new Set(readFileSync(path, 'utf8').split('\n').filter((l) => l.trim()).map((l) => JSON.parse(l).id).filter(Number.isInteger))].sort((a, b) => a - b);

/** { ids (ascending), from: 'wowhead-list'|'db2'|'ids' } for a type, or null when nothing names its ids. */
export function inputIds({ type, outRoot, idsArg }) {
  const range = idsArg ? parseRange(idsArg) : null;
  for (const from of ['wowhead-list', 'db2']) {
    const path = join(outRoot, from, `${type}.jsonl`);
    if (existsSync(path)) {
      const ids = idsOf(path);
      return { ids: range ? ids.filter((id) => id >= range[0] && id <= range[1]) : ids, from };
    }
  }
  if (!range) return null;
  return { ids: Array.from({ length: range[1] - range[0] + 1 }, (_, i) => range[0] + i), from: 'ids' };
}

const viaLine = (via) => VIA.filter((k) => via[k]).map((k) => `${k}:${via[k]}`).join(',') || 'none';
const failureCode = (error) => (error.code === 'RECENTLY_FAILED' ? error.failure?.code ?? 'RECENTLY_FAILED' : error.code);

/**
 * Collects every tooltip of each type. deps: web (tools/web.mjs fetchPage options, `plain` and `limits` required),
 * outRoot, statePath, areas (area id -> uiMapId), ids ({ <type>: [ids] }, else inputIds), idsArg, maxAgeDays, max,
 * dryRun, clock, sleep, log, fetch (fetchPage). Resolves the manifest written.
 */
export async function runTooltips({ types = TYPES, ids, idsArg, web, outRoot, statePath, areas = new Map(), maxAgeDays = 1, max, dryRun = false, clock = Date.now, sleep, log = console.log, fetch = fetchPage }) {
  const outDir = join(outRoot, SOURCE);
  const manifestPath = join(outDir, 'manifest.json');
  const now = web.now ?? (() => new Date(clock()));
  let requests = 0;
  const counted = async (url, init) => {
    requests += 1;
    return web.plain(url, init);
  };
  const plain = withBackoff(counted, { clock, sleep, onBackoff: (b) => log(`backoff status=${b.status} attempt=${b.attempt} ms=${b.ms} retryAfter=${b.retryAfter ?? 'none'} url=${b.url}`) });
  const opts = { ...web, now, plain, plainOnly: true };
  const concurrency = Math.max(1, hostLimits(web.limits, HOST).concurrency);
  const state = readJson(statePath, { source: SOURCE, types: {} });
  const manifest = { ...readJson(manifestPath, { types: {} }), source: SOURCE, build: readJson(join(outRoot, 'db2', 'manifest.json'), {}).build ?? null, ranAt: now().toISOString() };
  const saveState = () => writeAtomic(statePath, `${JSON.stringify(state)}\n`);

  for (const type of types) {
    const input = ids?.[type] ? { ids: [...new Set(ids[type])].sort((a, b) => a - b), from: 'ids' } : inputIds({ type, outRoot, idsArg });
    if (!input) {
      log(`skipped type=${type} reason="no id list: no wowhead-list or db2 jsonl and no --ids"`);
      continue;
    }
    if (dryRun) {
      log(`plan type=${type} ids=${input.ids.length} from=${input.from}`);
      continue;
    }
    const started = clock();
    const before = requests;
    const prev = state.types[type];
    const resumeMark = prev && !prev.complete && prev.watermark != null ? prev.watermark : -Infinity;
    const st = { startedAt: resumeMark > -Infinity ? prev.startedAt : now().toISOString(), watermark: resumeMark > -Infinity ? resumeMark : null, complete: false, hashes: prev?.hashes ?? {} };
    state.types[type] = st;
    const list = max ? input.ids.filter((id) => id <= resumeMark).concat(input.ids.filter((id) => id > resumeMark).slice(0, max)) : input.ids;
    const records = new Map();
    const failed = new Map();
    const via = {};
    let changed = 0;
    let handled = 0;
    const finished = new Set();
    let mark = 0;

    const one = async (id) => {
      const url = tooltipUrl(type, id);
      const age = id <= resumeMark ? Infinity : maxAgeDays;
      let page;
      try {
        page = await fetch(url, { ...opts, maxAgeDays: age });
      } catch (error) {
        if (!error.code) throw error;
        if (error.code !== 'RECENTLY_FAILED' || !TRANSIENT.test(error.failure?.code ?? '')) return failed.set(id, failureCode(error));
        try {
          page = await fetch(url, { ...opts, maxAgeDays: age, force: true });
        } catch (retryError) {
          if (!retryError.code) throw retryError;
          return failed.set(id, failureCode(retryError));
        }
      }
      via[page.via] = (via[page.via] ?? 0) + 1;
      try {
        records.set(id, toRecord(type, id, rawBody(page.text), page.hash, { areas }));
      } catch (error) {
        if (!(error instanceof ParseError)) throw error;
        log(`parse failed type=${type} id=${id} reason="${error.message}"`);
        return failed.set(id, 'PARSE');
      }
      if (st.hashes[id] !== page.hash) changed += 1;
      st.hashes[id] = page.hash;
      return undefined;
    };

    let next = 0;
    const worker = async () => {
      while (next < list.length) {
        const id = list[next++];
        await one(id);
        finished.add(id);
        while (mark < list.length && finished.has(list[mark])) mark += 1;
        if (mark) st.watermark = list[mark - 1];
        handled += 1;
        if (handled % STATE_EVERY === 0) saveState();
        if (handled % PROGRESS_EVERY === 0) log(`progress ${type} done=${handled}/${list.length} via=${viaLine(via)} failed=${failed.size}`);
      }
    };
    await Promise.all(Array.from({ length: Math.min(concurrency, list.length) }, worker));
    st.complete = list.length === input.ids.length;
    saveState();

    const body = [...records.keys()].sort((a, b) => a - b).map((id) => `${JSON.stringify(records.get(id))}\n`).join('');
    writeAtomic(join(outDir, `${type}.jsonl`), body);
    const failedIds = [...failed.keys()].sort((a, b) => a - b);
    manifest.types[type] = {
      expected: input.ids.length,
      collected: records.size,
      missing: failedIds.slice(0, MISSING_CAP),
      missingCount: failedIds.length,
      failed: failedIds.map((id) => ({ id, code: failed.get(id) })),
      hash: createHash('sha256').update(body).digest('hex'),
      from: input.from,
      complete: st.complete,
    };
    if (!st.complete) log(`stopped type=${type} reason="--max ${max}" pending=${input.ids.length - list.length}`);
    log(`done ${type} expected=${input.ids.length} collected=${records.size} failed=${failed.size} via=${viaLine(via)} requests=${requests - before} changed=${changed} ms=${clock() - started}`);
  }
  if (!dryRun) writeAtomic(manifestPath, `${JSON.stringify(manifest, null, 2)}\n`);
  return manifest;
}

/** QuestieDB's area id -> uiMapId table from --questie, the vendored copy, or the install; empty when none is found. */
function loadAreas(cli, config, log) {
  const addons = config.wowRoot ? join(config.wowRoot, 'Interface', 'AddOns') : null;
  const dirs = [cli.questie, join(addonRoot, 'Tauracle_QuestieDB'), addons && join(addons, 'QuestieDB')].filter(Boolean);
  for (const dir of dirs) {
    const path = join(dir, 'support', 'Forever', 'Zones', 'areaIdToUiMapId.lua');
    if (existsSync(path)) return areaMap(readFileSync(path, 'utf8'));
  }
  log(`skipped spawns reason="no areaIdToUiMapId.lua in ${dirs.join(', ')}; coordinates stay under extra.coords"`);
  return new Map();
}

async function main() {
  const { values: cli } = parseArgs({
    options: {
      type: { type: 'string' }, ids: { type: 'string' }, 'dry-run': { type: 'boolean' }, max: { type: 'string' }, 'max-age': { type: 'string' },
      config: { type: 'string' }, out: { type: 'string' }, questie: { type: 'string' },
    },
  });
  const config = readJson(cli.config ?? join(repoRoot, 'tauracle.config.json'), {});
  const outRoot = cli.out ?? join(repoRoot, 'data', 'forever', 'out');
  const forever = dirname(outRoot);
  const types = cli.type ? cli.type.split(',').map((t) => t.trim()) : TYPES;
  const unknown = types.filter((t) => !TYPES.includes(t));
  if (unknown.length) throw new Error(`--type ${unknown.join(',')}: tooltips exist for ${TYPES.join(', ')}`);
  const max = cli.max === undefined ? undefined : Number(cli.max);
  if (max !== undefined && !(Number.isInteger(max) && max > 0)) throw new Error(`--max takes a positive integer, got ${cli.max}`);
  const maxAgeDays = cli['max-age'] === undefined ? 1 : Number(cli['max-age']);
  if (!(maxAgeDays >= 0)) throw new Error(`--max-age takes days, got ${cli['max-age']}`);
  const live = liveOptions(config);
  await runTooltips({
    types,
    idsArg: cli.ids,
    web: { ...live, cacheRoot: join(forever, 'raw', SOURCE), rawCacheRoot: join(forever, 'raw', SOURCE, '.raw') },
    outRoot,
    statePath: join(forever, 'state', `${SOURCE}.json`),
    areas: loadAreas(cli, config, console.log),
    maxAgeDays,
    max,
    dryRun: cli['dry-run'],
  });
}

if (import.meta.main) {
  main().catch((error) => {
    console.error(`tooltips failed: ${error.stack}`);
    process.exitCode = 1;
  });
}
