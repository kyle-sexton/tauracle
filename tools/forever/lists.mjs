// Every id Wowhead Forever lists, per type, with each row's listed fields and envChange (contract:
// .work/tauracle/forever-contract.md, source `wowhead-list`). Usage:
//   node tools/forever/lists.mjs [--type <t>] [--ids a-b] [--dry-run] [--max <n>] [--max-age <days>]
//                                [--config <tauracle.config.json>] [--out <data/forever>]
//
// A list page (www.wowhead.com/forever/<list>, Firecrawl raw HTML through tools/web.mjs, one credit each) shows at
// most 1,000 rows. Each type is read as a slice tree: the unfiltered page gives the shown total ("15,601 NPCs found
// (1,000 displayed)") and a sample of ids; a slice at or over the cap is split by id range at quantiles of the ids it
// listed, and each child is fetched, until every slice lists fewer than 1,000 rows. Completeness: the slices' totals
// must add up to the unfiltered page's total; a difference is recorded as missingCount (the ids themselves are
// unknown) in the manifest. A slice whose page shows other filters than asked, or rows outside its range, stops the
// type (FILTER_MISMATCH): the filter syntax no longer holds.
//
// Filter syntax (the list page's Filter.init activeFilters echoes it back):
//   ?filter=<cr>:<cr>;2:5;<lo>:<hi>   id >= lo and id < hi       (operators: 1 >, 2 >=, 3 =, 4 <=, 5 <)
//   ?filter=<cr>;2;<lo>               id >= lo
//   ?filter=<cr>;5;<hi>               id < hi (the first slice: the site drops a sent `id >= 0` from activeFilters)
// where <cr> is the list's "ID" criterion from its Filter.init: items 151, npcs 37, objects 15, quests 30, spells 14,
// item sets 2. Zones and factions have no ID criterion and list every row unfiltered (150 and 75 rows).
//
// Pages are cached for --max-age days (default 7). The slices of the last complete run are kept in
// data/forever/state/wowhead-list.json, so a refresh refetches the root and those slices only. --max caps network
// fetches (credits) per run; a run stopped by it, by a credit limit or by a kill resumes from the cache without
// spending a credit twice. --dry-run reads the cache only and writes nothing.
// tools/forever.mjs --daily reads every list page once a day (--max-age 0.5) to see what is new or changed. Takes the
// shared run lock (lib/runlock.mjs); a blocked run logs that and exits 0.
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { parseArgs } from 'node:util';
import { repoRoot } from '../config.mjs';
import { fetchPage, liveOptions, rawBody } from '../web.mjs';
import { jsonlText, listRecord, parseListPage, readJson, writeAtomic } from './lib/wowhead.mjs';
import { withRunLock } from './lib/runlock.mjs';

export const SOURCE = 'wowhead-list';
export const CAP = 1000;
/** Rows aimed for per slice when splitting: under the cap with room for a sample that misjudges a range. */
export const TARGET = 750;
const BASE = 'https://www.wowhead.com/forever';
export const TYPES = {
  item: { path: 'items', view: 'items', idCriterion: 151 },
  npc: { path: 'npcs', view: 'npcs', idCriterion: 37 },
  object: { path: 'objects', view: 'objects', idCriterion: 15 },
  quest: { path: 'quests', view: 'quests', idCriterion: 30 },
  spell: { path: 'spells', view: 'spells', idCriterion: 14 },
  zone: { path: 'zones', view: 'zones', idCriterion: null },
  faction: { path: 'factions', view: 'factions', idCriterion: null },
  itemset: { path: 'item-sets', view: 'item-sets', idCriterion: 2 },
};
/** Errors that end the whole run: a spent budget or credit limit, not a fault of one slice. */
const STOPS = new Set([
  'BUDGET',
  'FLOOR',
  'DAILY_CAP',
  'RESEARCH_BUDGET',
  'CREDIT_CHECK',
  'CACHE_MISS',
]);

const typed = (code, message) => Object.assign(new Error(message), { code });

/** The id range of the unfiltered list. */
const ROOT = Object.freeze({ lo: 0, hi: null });

/** The active filters a slice's page must show: [] for the root, else id >= lo (unless lo is 0) and id < hi (unless open). */
export function sliceFilters(criterion, r) {
  return [
    ...(r.lo > 0 ? [{ id: criterion, select: 2, value: r.lo }] : []),
    ...(r.hi === null ? [] : [{ id: criterion, select: 5, value: r.hi }]),
  ];
}

/** The list page url of a slice. */
export function sliceUrl(type, r) {
  const { path, idCriterion } = TYPES[type];
  const f = sliceFilters(idCriterion, r);
  if (!f.length) return `${BASE}/${path}`;
  return `${BASE}/${path}?filter=${f.map((x) => x.id).join(':')};${f.map((x) => x.select).join(':')};${f.map((x) => x.value).join(':')}`;
}

/**
 * Child ranges of a capped slice: cut at quantiles of the ids it listed (its sample), about TARGET rows each by the
 * slice's total. The children tile [lo, hi) exactly; the last stays open when the slice is.
 */
export function splitRange(r, rows, total) {
  const ids = rows
    .map((row) => row.id)
    .filter((id) => id >= r.lo && (r.hi === null || id < r.hi))
    .sort((a, b) => a - b);
  const k = Math.max(2, Math.ceil(total / TARGET));
  const cuts = [];
  for (let i = 1; i < k; i += 1) {
    const cut = ids[Math.floor((i * ids.length) / k)];
    if (cut > (cuts.at(-1) ?? r.lo) && (r.hi === null || cut < r.hi)) cuts.push(cut);
  }
  if (!cuts.length) {
    if (r.hi === null || r.hi - r.lo < 2)
      throw typed(
        'UNSPLITTABLE',
        `slice ${r.lo}-${r.hi ?? ''} lists ${total} rows and cannot be split`,
      );
    cuts.push(Math.floor((r.lo + r.hi) / 2));
  }
  const bounds = [r.lo, ...cuts, r.hi];
  return bounds.slice(0, -1).map((lo, i) => ({ lo, hi: bounds[i + 1] }));
}

const sameFilters = (a, b) =>
  a.length === b.length &&
  a.every((f, i) => f.id === b[i].id && f.select === b[i].select && f.value === b[i].value);

/** Fetches and checks one slice -> { lo, hi, total, truncated, rows, via }. */
async function readSlice(type, r, fetchList) {
  const { view, idCriterion } = TYPES[type];
  const url = sliceUrl(type, r);
  const { html, via } = await fetchList(url);
  const page = parseListPage(html, view);
  if (!sameFilters(page.activeFilters, sliceFilters(idCriterion, r)))
    throw typed('FILTER_MISMATCH', `${url} shows filters ${JSON.stringify(page.activeFilters)}`);
  const outside = page.rows.find((row) => row.id < r.lo || (r.hi !== null && row.id >= r.hi));
  if (outside)
    throw typed('FILTER_MISMATCH', `${url} lists id ${outside.id} outside ${r.lo}-${r.hi ?? ''}`);
  return { ...r, total: page.total, truncated: page.truncated, rows: page.rows, via, url };
}

const capped = (s) => s.truncated || s.total >= CAP;

/**
 * Reads one type's slice tree. stored: the [lo, hi] leaves of the last complete run (reused when they tile the id
 * space). ids: { lo, hi } to read one id range only. -> { expected, leaves: [{lo, hi, total, listed}], rows: Map id -> row, gap, failed, via }.
 */
export async function collectType(
  type,
  { fetchList, stored = null, ids = null, log = console.log },
) {
  const { idCriterion } = TYPES[type];
  const via = {};
  const rows = new Map();
  const failed = [];
  const leaves = [];
  const count = (s) => {
    via[s.via] = (via[s.via] ?? 0) + 1;
  };
  const top = ids ?? ROOT;
  const root = await readSlice(type, top, fetchList);
  count(root);
  const expected = root.total;
  let queue;
  if (!capped(root)) queue = [];
  else if (idCriterion === null) {
    failed.push({ id: null, slice: root.url, code: 'NO_ID_FILTER' });
    queue = [];
  } else if (
    !ids &&
    stored?.length &&
    stored[0][0] === 0 &&
    stored.at(-1)[1] === null &&
    stored.every(([lo], i) => i === 0 || lo === stored[i - 1][1])
  ) {
    queue = stored.map(([lo, hi]) => ({ lo, hi }));
  } else queue = splitRange(top, root.rows, root.total);
  const take = (s) => {
    leaves.push({ lo: s.lo, hi: s.hi, total: s.total, listed: s.rows.length });
    for (const row of s.rows) if (!rows.has(row.id)) rows.set(row.id, row);
    log(
      `progress ${type} done=${rows.size}/${expected} via=${Object.entries(via)
        .map(([k, v]) => `${k}:${v}`)
        .join(',')} failed=${failed.length} slice=${s.lo}-${s.hi ?? ''} total=${s.total}`,
    );
  };
  if (!capped(root) || idCriterion === null) take(root);
  while (queue.length) {
    const r = queue.shift();
    let s;
    try {
      s = await readSlice(type, r, fetchList);
    } catch (error) {
      if (STOPS.has(error.code) || error.code === 'FILTER_MISMATCH')
        throw Object.assign(error, { partial: { expected, leaves, rows, failed, via } });
      failed.push({ id: null, slice: sliceUrl(type, r), code: error.code ?? 'PARSE' });
      log(
        `slice-failed ${type} slice=${r.lo}-${r.hi ?? ''} code=${error.code ?? 'PARSE'} reason="${error.message}"`,
      );
      continue;
    }
    count(s);
    if (capped(s)) queue.unshift(...splitRange(r, s.rows, s.total));
    else take(s);
  }
  const sum = leaves.reduce((n, l) => n + l.total, 0);
  return {
    expected,
    leaves,
    rows,
    failed,
    via,
    sumOfSlices: sum,
    gap: Math.max(0, expected - rows.size),
    surplus: Math.max(0, rows.size - expected),
  };
}

/**
 * fetchList(url) -> { html, via } over tools/web.mjs fetchPage (raw mode). A page past maxAgeDays or not cached is a
 * network fetch; at most `max` of those run (then BUDGET). dryRun reads the cache only (CACHE_MISS).
 */
export function listFetcher(opts, { max = Infinity, dryRun = false } = {}) {
  const spent = { network: 0, firecrawl: 0 };
  const fetchList = async (url) => {
    const page = await fetchPage(url, { ...opts, raw: true, cacheOnly: true }).catch((e) =>
      e.code === 'CACHE_MISS' ? null : Promise.reject(e),
    );
    if (page) return { html: rawBody(page.text), via: page.via };
    if (dryRun) throw typed('CACHE_MISS', `${url} is not cached (dry run)`);
    if (spent.network >= max) throw typed('BUDGET', `--max ${max} network fetches spent`);
    spent.network += 1;
    const fresh = await fetchPage(url, { ...opts, raw: true });
    if (fresh.via === 'firecrawl') spent.firecrawl += 1;
    return { html: rawBody(fresh.text), via: fresh.via };
  };
  return Object.assign(fetchList, { spent });
}

/**
 * Collects each type into <outDir>/out/wowhead-list/<type>.jsonl and manifest.json, keeping each type's slices in
 * <outDir>/state/wowhead-list.json. -> { stopped: null | <code>, types: { <type>: collectType result } }.
 */
export async function runLists({
  types,
  fetchList,
  outDir,
  now = () => new Date(),
  ids = null,
  dryRun = false,
  log = console.log,
}) {
  const outPath = join(outDir, 'out', SOURCE);
  const statePath = join(outDir, 'state', `${SOURCE}.json`);
  const manifestPath = join(outPath, 'manifest.json');
  const state = readJson(statePath, { types: {} });
  const manifest = readJson(manifestPath, { source: SOURCE, build: null, ranAt: null, types: {} });
  const results = {};
  let stopped = null;
  for (const type of types) {
    let result;
    try {
      result = await collectType(type, { fetchList, stored: state.types[type]?.leaves, ids, log });
    } catch (error) {
      if (!error.partial && !STOPS.has(error.code) && error.code !== 'FILTER_MISMATCH') {
        log(
          `failed ${type} code=${error.code ?? 'PARSE'} reason="${error.message}" (the unfiltered list page could not be read)`,
        );
        continue;
      }
      stopped = error.code;
      log(
        `stopped ${type} code=${error.code} reason="${error.message}" done=${error.partial?.rows.size ?? 0}/${error.partial?.expected ?? '?'}`,
      );
      break;
    }
    results[type] = result;
    const records = [...result.rows.values()].map((row) => listRecord(type, row));
    const { text, hash } = jsonlText(records);
    log(
      `done ${type} expected=${result.expected} collected=${result.rows.size} slices=${result.leaves.length} sumOfSlices=${result.sumOfSlices} gap=${result.gap} surplus=${result.surplus} failed=${result.failed.length} credits=${fetchList.spent?.firecrawl ?? 0}`,
    );
    if (dryRun) continue;
    writeAtomic(join(outPath, `${type}.jsonl`), text);
    manifest.types[type] = {
      expected: result.expected,
      collected: result.rows.size,
      missing: [],
      missingCount: result.gap,
      failed: result.failed,
      hash,
      slices: result.leaves.length,
      sumOfSlices: result.sumOfSlices,
      surplus: result.surplus,
      ...(ids && { ids: `${ids.lo}-${ids.hi - 1}` }),
    };
    manifest.ranAt = now().toISOString();
    writeAtomic(manifestPath, `${JSON.stringify(manifest, null, 2)}\n`);
    if (!ids && !result.failed.length) {
      state.types[type] = {
        leaves: result.leaves.map((l) => [l.lo, l.hi]),
        expected: result.expected,
        at: now().toISOString(),
      };
      writeAtomic(statePath, `${JSON.stringify(state, null, 2)}\n`);
    }
  }
  return { stopped, types: results };
}

if (import.meta.main) {
  await withRunLock(async () => {
    const { values } = parseArgs({
      options: {
        type: { type: 'string' },
        ids: { type: 'string' },
        'dry-run': { type: 'boolean', default: false },
        max: { type: 'string' },
        'max-age': { type: 'string', default: '7' },
        config: { type: 'string' },
        out: { type: 'string' },
      },
    });
    const configPath = values.config ?? join(repoRoot, 'tauracle.config.json');
    const config = existsSync(configPath) ? JSON.parse(readFileSync(configPath, 'utf8')) : {};
    const outDir = values.out ?? join(repoRoot, 'data', 'forever');
    const types = values.type ? [values.type] : Object.keys(TYPES);
    for (const t of types)
      if (!TYPES[t]) throw new Error(`--type must be one of ${Object.keys(TYPES).join(', ')}`);
    const range = values.ids && /^(\d+)-(\d+)$/.exec(values.ids);
    if (values.ids && !range) throw new Error('--ids must be a-b');
    const ids = range ? { lo: Number(range[1]), hi: Number(range[2]) + 1 } : null;
    const opts = {
      ...liveOptions(config),
      rawCacheRoot: join(outDir, 'raw', SOURCE),
      budget: 'daily',
      maxAgeDays: Number(values['max-age']),
    };
    const fetchList = listFetcher(opts, {
      max: values.max === undefined ? Infinity : Number(values.max),
      dryRun: values['dry-run'],
    });
    const { stopped } = await runLists({
      types,
      fetchList,
      outDir,
      ids,
      dryRun: values['dry-run'],
    });
    console.log(
      `done ${SOURCE} types=${types.length} stopped=${stopped ?? 'no'} network=${fetchList.spent.network} credits=${fetchList.spent.firecrawl}`,
    );
    if (stopped) process.exitCode = 1;
  });
}
