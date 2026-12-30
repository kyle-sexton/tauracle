import { join } from "node:path";
import { parseArgs } from "node:util";

import { localConfig } from "../config.mjs";
import { printLine } from "../print.mjs";
import { fetchPage, liveOptions, rawBody, writeAtomic } from "../web.mjs";
import { foreverRoot } from "./build.mjs";
import { typed } from "./lib/jsonl.mjs";
import { withRunLock } from "./lib/runlock.mjs";
import { jsonlText, listRecord, parseListPage, readJson } from "./lib/wowhead.mjs";

const SOURCE = "wowhead-list";
export const CAP = 1000;
const TARGET = 750;
const BASE = "https://www.wowhead.com/forever";
export const TYPES = {
  item: { path: "items", idCriterion: 151 },
  npc: { path: "npcs", idCriterion: 37 },
  object: { path: "objects", idCriterion: 15 },
  quest: { path: "quests", idCriterion: 30 },
  spell: { path: "spells", idCriterion: 14 },
  zone: { path: "zones", idCriterion: null },
  faction: { path: "factions", idCriterion: null },
  itemset: { path: "item-sets", idCriterion: 2 },
};
const RUN_ENDING_CODES = new Set([
  "BUDGET",
  "FLOOR",
  "DAILY_CAP",
  "RESEARCH_BUDGET",
  "CREDIT_CHECK",
  "CACHE_MISS",
]);

const endsRun = (error) => RUN_ENDING_CODES.has(error.code) || error.code === "FILTER_MISMATCH";

const ROOT = Object.freeze({ lo: 0, hi: null });

function sliceFilters(criterion, r) {
  return [
    ...(r.lo > 0 ? [{ id: criterion, select: 2, value: r.lo }] : []),
    ...(r.hi === null ? [] : [{ id: criterion, select: 5, value: r.hi }]),
  ];
}

function sliceUrl(type, r) {
  const { path, idCriterion } = TYPES[type];
  const f = sliceFilters(idCriterion, r);
  if (!f.length) return `${BASE}/${path}`;
  return `${BASE}/${path}?filter=${f.map((x) => x.id).join(":")};${f.map((x) => x.select).join(":")};${f.map((x) => x.value).join(":")}`;
}

function splitRange(r, rows, total) {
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
        "UNSPLITTABLE",
        `slice ${r.lo}-${r.hi ?? ""} lists ${total} rows and cannot be split`,
      );
    cuts.push(Math.floor((r.lo + r.hi) / 2));
  }
  const bounds = [r.lo, ...cuts, r.hi];
  return bounds.slice(0, -1).map((lo, i) => ({ lo, hi: bounds[i + 1] }));
}

const sameFilters = (a, b) =>
  a.length === b.length &&
  a.every((f, i) => f.id === b[i].id && f.select === b[i].select && f.value === b[i].value);

async function readSlice(type, r, fetchList) {
  const { path, idCriterion } = TYPES[type];
  const url = sliceUrl(type, r);
  const { html, via } = await fetchList(url);
  const page = parseListPage(html, path);
  if (!sameFilters(page.activeFilters, sliceFilters(idCriterion, r)))
    throw typed("FILTER_MISMATCH", `${url} shows filters ${JSON.stringify(page.activeFilters)}`);
  const outside = page.rows.find((row) => row.id < r.lo || (r.hi !== null && row.id >= r.hi));
  if (outside)
    throw typed("FILTER_MISMATCH", `${url} lists id ${outside.id} outside ${r.lo}-${r.hi ?? ""}`);
  return { ...r, total: page.total, truncated: page.truncated, rows: page.rows, via, url };
}

const capped = (s) => s.truncated || s.total >= CAP;

function canReuseStoredLeaves(ids, stored) {
  return (
    !ids &&
    Boolean(stored?.length) &&
    stored[0][0] === 0 &&
    stored.at(-1)[1] === null &&
    stored.every(([lo], i) => i === 0 || lo === stored[i - 1][1])
  );
}

function buildInitialQueue({ root, top, idCriterion, ids, stored, failed }) {
  if (!capped(root)) return [];
  if (idCriterion === null) {
    failed.push({ id: null, slice: root.url, code: "NO_ID_FILTER" });
    return [];
  }
  if (canReuseStoredLeaves(ids, stored)) return stored.map(([lo, hi]) => ({ lo, hi }));
  return splitRange(top, root.rows, root.total);
}

export async function collectType(type, { fetchList, stored = null, ids = null, log = printLine }) {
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
  const queue = buildInitialQueue({ root, top, idCriterion, ids, stored, failed });
  const take = (s) => {
    leaves.push({ lo: s.lo, hi: s.hi, total: s.total, listed: s.rows.length });
    for (const row of s.rows) if (!rows.has(row.id)) rows.set(row.id, row);
    log(
      `progress ${type} done=${rows.size}/${expected} via=${Object.entries(via)
        .map(([k, v]) => `${k}:${v}`)
        .join(",")} failed=${failed.length} slice=${s.lo}-${s.hi ?? ""} total=${s.total}`,
    );
  };
  if (!queue.length) take(root);
  while (queue.length) {
    const r = queue.shift();
    let s;
    try {
      s = await readSlice(type, r, fetchList);
    } catch (error) {
      if (endsRun(error))
        throw Object.assign(error, { partial: { expected, leaves, rows, failed, via } });
      failed.push({ id: null, slice: sliceUrl(type, r), code: error.code ?? "PARSE" });
      log(
        `slice-failed ${type} slice=${r.lo}-${r.hi ?? ""} code=${error.code ?? "PARSE"} reason="${error.message}"`,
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

export function listFetcher(opts, { max = Number.POSITIVE_INFINITY, dryRun = false } = {}) {
  if (!(max >= 0)) throw new Error("--max takes the number of network fetches allowed");
  const spent = { network: 0, firecrawl: 0 };
  const fetchList = async (url) => {
    const page = await fetchPage(url, { ...opts, raw: true, cacheOnly: true }).catch((e) =>
      e.code === "CACHE_MISS" ? null : Promise.reject(e),
    );
    if (page) return { html: rawBody(page.text), via: page.via };
    if (dryRun) throw typed("CACHE_MISS", `${url} is not cached (dry run)`);
    if (spent.network >= max) throw typed("BUDGET", `--max ${max} network fetches spent`);
    spent.network += 1;
    const fresh = await fetchPage(url, { ...opts, raw: true });
    if (fresh.via === "firecrawl") spent.firecrawl += 1;
    return { html: rawBody(fresh.text), via: fresh.via };
  };
  return Object.assign(fetchList, { spent });
}

function persistListResult({
  type,
  result,
  text,
  hash,
  outPath,
  manifestPath,
  statePath,
  manifest,
  state,
  ids,
  now,
}) {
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

export async function runLists({
  types,
  fetchList,
  outDir,
  now = () => new Date(),
  ids = null,
  dryRun = false,
  log = printLine,
}) {
  const outPath = join(outDir, "out", SOURCE);
  const statePath = join(outDir, "state", `${SOURCE}.json`);
  const manifestPath = join(outPath, "manifest.json");
  const state = readJson(statePath, { types: {} });
  const manifest = readJson(manifestPath, { source: SOURCE, build: null, ranAt: null, types: {} });
  const results = {};
  let stopped = null;
  for (const type of types) {
    let result;
    try {
      result = await collectType(type, { fetchList, stored: state.types[type]?.leaves, ids, log });
    } catch (error) {
      if (!endsRun(error)) {
        log(
          `failed ${type} code=${error.code ?? "PARSE"} reason="${error.message}" (the unfiltered list page could not be read)`,
        );
        continue;
      }
      stopped = error.code;
      log(
        `stopped ${type} code=${error.code} reason="${error.message}" done=${error.partial?.rows.size ?? 0}/${error.partial?.expected ?? "?"}`,
      );
      break;
    }
    const records = [...result.rows.values()].map((row) => listRecord(type, row));
    results[type] = { ...result, records };
    const { text, hash } = jsonlText(records);
    log(
      `done ${type} expected=${result.expected} collected=${result.rows.size} slices=${result.leaves.length} sumOfSlices=${result.sumOfSlices} gap=${result.gap} surplus=${result.surplus} failed=${result.failed.length} credits=${fetchList.spent?.firecrawl ?? 0}`,
    );
    if (!dryRun)
      persistListResult({
        type,
        result,
        text,
        hash,
        outPath,
        manifestPath,
        statePath,
        manifest,
        state,
        ids,
        now,
      });
  }
  return { stopped, types: results };
}

if (import.meta.main) {
  await withRunLock(async () => {
    const { values } = parseArgs({
      options: {
        type: { type: "string" },
        ids: { type: "string" },
        "dry-run": { type: "boolean", default: false },
        max: { type: "string" },
        "max-age": { type: "string", default: "7" },
        config: { type: "string" },
        out: { type: "string" },
      },
    });
    const config = localConfig(values.config);
    const outDir = values.out ?? foreverRoot;
    const types = values.type ? [values.type] : Object.keys(TYPES);
    for (const t of types)
      if (!TYPES[t]) throw new Error(`--type must be one of ${Object.keys(TYPES).join(", ")}`);
    const range = values.ids && /^(\d+)-(\d+)$/.exec(values.ids);
    if (values.ids && !range) throw new Error("--ids must be a-b");
    const ids = range ? { lo: Number(range[1]), hi: Number(range[2]) + 1 } : null;
    const opts = {
      ...liveOptions(config),
      rawCacheRoot: join(outDir, "raw", SOURCE),
      budget: "daily",
      maxAgeDays: Number(values["max-age"]),
    };
    const fetchList = listFetcher(opts, {
      max: values.max === undefined ? Number.POSITIVE_INFINITY : Number(values.max),
      dryRun: values["dry-run"],
    });
    const { stopped } = await runLists({
      types,
      fetchList,
      outDir,
      ids,
      dryRun: values["dry-run"],
    });
    printLine(
      `done ${SOURCE} types=${types.length} stopped=${stopped ?? "no"} network=${fetchList.spent.network} credits=${fetchList.spent.firecrawl}`,
    );
    if (stopped) process.exitCode = 1;
  });
}
