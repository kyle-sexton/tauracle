import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";

import { localConfig, repoRoot } from "../config.mjs";
import { printLine } from "../print.mjs";
import { fetchPage, liveOptions, rawBody, writeAtomic } from "../web.mjs";
import { withRunLock } from "./lib/runlock.mjs";
import {
  jsonlText,
  missingOf,
  pageIdentity,
  parseEntityPage,
  readJson,
  readJsonl,
} from "./lib/wowhead.mjs";

const SOURCE = "wowhead-page";
const PARSER = createHash("sha256")
  .update(readFileSync(join(dirname(fileURLToPath(import.meta.url)), "lib", "wowhead.mjs")))
  .digest("hex")
  .slice(0, 16);
export const PAGE_TYPES = ["npc", "object", "item"];
const PAGE_CONCURRENCY = 8;
const CHECKPOINT_EVERY = 50;
const PROGRESS_EVERY = 500;
const NETWORK_ENDING_CODES = new Set([
  "BUDGET",
  "FLOOR",
  "DAILY_CAP",
  "RESEARCH_BUDGET",
  "CREDIT_CHECK",
]);

const typed = (code, message) => Object.assign(new Error(message), { code });
const CACHED = new Set(["cache", "shared-cache"]);
const viaLine = (via) =>
  Object.entries(via)
    .map(([k, v]) => `${k}:${v}`)
    .join(",");

export function isPageOf(type, id, html) {
  const seen = pageIdentity(html);
  return !seen || (seen.type === type && seen.id === id);
}

export const pageUrl = (type, id) => `https://www.wowhead.com/forever/${type}=${id}`;

const envKey = (record) =>
  JSON.stringify([record.fields.envChange ?? null, record.fields.extra?.envChangeLabels ?? []]);

export function needsFetch(entry, record, tooltipHash) {
  if (!entry) return "never-fetched";
  if (entry.envKey !== envKey(record)) return "envChange";
  if (tooltipHash && entry.tooltipHash && tooltipHash !== entry.tooltipHash) return "tooltip";
  return null;
}

export function pageFetcher(
  opts,
  { sharedRawRoot, max = Number.POSITIVE_INFINITY, dryRun = false } = {},
) {
  if (!(max >= 0)) throw new Error("--max takes the number of network fetches allowed");
  const spent = { network: 0, firecrawl: 0 };
  const fromCache = async (url, rawCacheRoot) => {
    try {
      return await fetchPage(url, {
        ...opts,
        rawCacheRoot,
        raw: true,
        cacheOnly: true,
        maxAgeDays: Number.POSITIVE_INFINITY,
      });
    } catch (error) {
      if (error.code === "CACHE_MISS") return null;
      throw error;
    }
  };
  const fetchEntity = async (url, { fresh = false } = {}) => {
    if (!fresh) {
      const own = await fromCache(url, opts.rawCacheRoot);
      if (own) return { html: rawBody(own.text), via: "cache", hash: own.hash };
      const shared = sharedRawRoot && (await fromCache(url, sharedRawRoot));
      if (shared) return { html: rawBody(shared.text), via: "shared-cache", hash: shared.hash };
    }
    if (dryRun) throw typed("CACHE_MISS", `${url} is not cached (dry run)`);
    if (spent.network >= max) throw typed("BUDGET", `--max ${max} network fetches spent`);
    spent.network += 1;
    const page = await fetchPage(url, { ...opts, raw: true, maxAgeDays: -1 });
    if (page.via === "firecrawl") spent.firecrawl += 1;
    return { html: rawBody(page.text), via: page.via, hash: page.hash };
  };
  return Object.assign(fetchEntity, { spent });
}

async function fetchVerifiedPage(type, id, fetchEntity, fresh) {
  let page = await fetchEntity(pageUrl(type, id), { fresh });
  if (!isPageOf(type, id, page.html) && !fresh && CACHED.has(page.via))
    page = await fetchEntity(pageUrl(type, id), { fresh: true });
  if (!isPageOf(type, id, page.html)) {
    const other = pageIdentity(page.html);
    throw typed("MISMATCH", `the page read for ${type}=${id} is ${other.type}=${other.id}`);
  }
  return page;
}

function recordPageError(ctx, id, error) {
  const stop = NETWORK_ENDING_CODES.has(error.code);
  if (stop && !ctx.stopState.stopped) {
    ctx.stopState.stopped = error.code;
    ctx.log(
      `stopped ${ctx.type} code=${error.code} reason="${error.message}" (cached pages are still read)`,
    );
  }
  if (stop || error.code === "CACHE_MISS") {
    if (!ctx.records.has(id)) ctx.missing.push(id);
    return;
  }
  ctx.failed.push({ id, code: error.code ?? "PARSE" });
  ctx.log(`failed ${ctx.type} id=${id} code=${error.code ?? "PARSE"} reason="${error.message}"`);
}

function recordParsedPage({ ctx, record, id, reason, tooltipHash, entry, page }) {
  ctx.via[page.via] = (ctx.via[page.via] ?? 0) + 1;
  ctx.records.set(id, {
    id,
    type: ctx.type,
    source: SOURCE,
    fields: parseEntityPage(ctx.type, page.html),
    hash: page.hash,
  });
  ctx.parsed.push(id);
  if (reason) {
    ctx.seen[id] = {
      envKey: envKey(record),
      ...(tooltipHash && { tooltipHash }),
      pageHash: page.hash,
      at: ctx.now().toISOString(),
    };
  } else if (tooltipHash && !entry.tooltipHash) {
    entry.tooltipHash = tooltipHash;
  }
}

async function readPageCandidate(ctx, record) {
  const { id } = record;
  const tooltipHash = ctx.tooltipHashes.get(id);
  const entry = ctx.seen[id];
  const reason = needsFetch(entry, record, tooltipHash);
  const kept = ctx.records.get(id);
  const sameParser = (entry?.parser ?? ctx.state.parser) === ctx.parser;
  if (!reason && sameParser && kept && entry?.pageHash === kept.hash) {
    ctx.via.reused = (ctx.via.reused ?? 0) + 1;
    if (tooltipHash && !entry.tooltipHash) entry.tooltipHash = tooltipHash;
    ctx.done += 1;
    return;
  }
  try {
    const fresh = reason === "envChange" || reason === "tooltip";
    const page = await fetchVerifiedPage(ctx.type, id, ctx.fetchEntity, fresh);
    recordParsedPage({ ctx, record, id, reason, tooltipHash, entry, page });
  } catch (error) {
    recordPageError(ctx, id, error);
  }
  ctx.done += 1;
  if (ctx.done % CHECKPOINT_EVERY === 0) ctx.saveState();
  if (ctx.done % PROGRESS_EVERY === 0)
    ctx.log(
      `progress ${ctx.type} done=${ctx.done}/${ctx.candidates.length} via=${viaLine(ctx.via)} failed=${ctx.failed.length}`,
    );
}

async function runPageType(type, runCtx) {
  const {
    outDir,
    outPath,
    manifestPath,
    state,
    manifest,
    inputs,
    ids,
    fetchEntity,
    parser,
    now,
    dryRun,
    log,
    concurrency,
    saveState,
    stopState,
  } = runCtx;
  const list =
    inputs.lists?.[type] ?? readJsonl(join(outDir, "out", "wowhead-list", `${type}.jsonl`));
  if (!list.size) {
    log(
      `skip ${type} no list records in out/wowhead-list/${type}.jsonl (run tools/forever/lists.mjs first)`,
    );
    return null;
  }
  const tooltipHashes =
    inputs.tooltips?.[type] ??
    new Map(
      [...readJsonl(join(outDir, "out", "wowhead-tooltip", `${type}.jsonl`))].map(([id, r]) => [
        id,
        r.hash,
      ]),
    );
  state.types[type] ??= { ids: {} };
  const seen = state.types[type].ids;
  const records = readJsonl(join(outPath, `${type}.jsonl`));
  const candidates = [...list.values()]
    .filter((r) => !ids || (r.id >= ids.lo && r.id < ids.hi))
    .sort((a, b) => a.id - b.id);
  const ctx = {
    type,
    state,
    seen,
    records,
    tooltipHashes,
    candidates,
    fetchEntity,
    parser,
    now,
    log,
    saveState,
    stopState,
    via: {},
    failed: [],
    missing: [],
    parsed: [],
    done: 0,
  };
  let next = 0;
  const worker = async () => {
    while (next < candidates.length) await readPageCandidate(ctx, candidates[next++]);
  };
  await Promise.all(Array.from({ length: Math.max(1, concurrency) }, worker));
  const collected = candidates.filter((r) => records.has(r.id)).length;
  const credits = fetchEntity.spent?.firecrawl ?? 0;
  log(
    `done ${type} expected=${candidates.length} collected=${collected} missing=${ctx.missing.length} via=${viaLine(ctx.via)} failed=${ctx.failed.length} credits=${credits}`,
  );
  const entry = {
    expected: candidates.length,
    collected,
    via: ctx.via,
    failed: ctx.failed,
    missing: ctx.missing,
    credits,
  };
  if (dryRun) return entry;
  const { text, hash } = jsonlText(records.values());
  writeAtomic(join(outPath, `${type}.jsonl`), text);
  for (const id of ctx.parsed) seen[id].parser = parser;
  manifest.types[type] = {
    expected: candidates.length,
    collected,
    ...missingOf(ctx.missing),
    failed: ctx.failed,
    hash,
    ...(ids && { ids: `${ids.lo}-${ids.hi - 1}` }),
  };
  manifest.ranAt = now().toISOString();
  writeAtomic(manifestPath, `${JSON.stringify(manifest, null, 2)}\n`);
  saveState();
  return entry;
}

export async function runPages({
  types,
  fetchEntity,
  outDir,
  ids = null,
  inputs = {},
  parser = PARSER,
  now = () => new Date(),
  dryRun = false,
  log = printLine,
  concurrency = PAGE_CONCURRENCY,
}) {
  const outPath = join(outDir, "out", SOURCE);
  const statePath = join(outDir, "state", `${SOURCE}.json`);
  const manifestPath = join(outPath, "manifest.json");
  const state = readJson(statePath, { types: {} });
  const manifest = readJson(manifestPath, { source: SOURCE, build: null, ranAt: null, types: {} });
  const saveState = () => {
    if (!dryRun) writeAtomic(statePath, `${JSON.stringify(state, null, 2)}\n`);
  };
  const stopState = { stopped: null };
  const summary = {};
  const runCtx = {
    outDir,
    outPath,
    manifestPath,
    state,
    manifest,
    inputs,
    ids,
    fetchEntity,
    parser,
    now,
    dryRun,
    log,
    concurrency,
    saveState,
    stopState,
  };
  for (const type of types) {
    const entry = await runPageType(type, runCtx);
    if (entry) summary[type] = entry;
  }
  return { stopped: stopState.stopped, types: summary };
}

if (import.meta.main) {
  await withRunLock(async () => {
    const { values } = parseArgs({
      options: {
        type: { type: "string" },
        ids: { type: "string" },
        "dry-run": { type: "boolean", default: false },
        max: { type: "string" },
        config: { type: "string" },
        out: { type: "string" },
      },
    });
    const config = localConfig(values.config);
    const outDir = values.out ?? join(repoRoot, "data", "forever");
    const types = values.type ? [values.type] : PAGE_TYPES;
    for (const t of types)
      if (!PAGE_TYPES.includes(t))
        throw new Error(`--type must be one of ${PAGE_TYPES.join(", ")}`);
    const range = values.ids && /^(\d+)-(\d+)$/.exec(values.ids);
    if (values.ids && !range) throw new Error("--ids must be a-b");
    const ids = range ? { lo: Number(range[1]), hi: Number(range[2]) + 1 } : null;
    const live = liveOptions(config);
    const opts = { ...live, rawCacheRoot: join(outDir, "raw", SOURCE), budget: "daily" };
    const fetchEntity = pageFetcher(opts, {
      sharedRawRoot: live.rawCacheRoot,
      max: values.max === undefined ? Number.POSITIVE_INFINITY : Number(values.max),
      dryRun: values["dry-run"],
    });
    const { stopped } = await runPages({
      types,
      fetchEntity,
      outDir,
      ids,
      dryRun: values["dry-run"],
    });
    printLine(
      `done ${SOURCE} types=${types.length} stopped=${stopped ?? "no"} network=${fetchEntity.spent.network} credits=${fetchEntity.spent.firecrawl}`,
    );
  });
}
