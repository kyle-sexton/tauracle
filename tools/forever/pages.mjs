import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";

import { repoRoot } from "../config.mjs";
import { printLine } from "../print.mjs";
import { fetchPage, liveOptions, rawBody } from "../web.mjs";
import { withRunLock } from "./lib/runlock.mjs";
import {
  jsonlText,
  missingOf,
  pageIdentity,
  parseEntityPage,
  readJson,
  readJsonl,
  writeAtomic,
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
  let stopped = null;
  const summary = {};
  for (const type of types) {
    const list =
      inputs.lists?.[type] ?? readJsonl(join(outDir, "out", "wowhead-list", `${type}.jsonl`));
    if (!list.size) {
      log(
        `skip ${type} no list records in out/wowhead-list/${type}.jsonl (run tools/forever/lists.mjs first)`,
      );
      continue;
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
    const via = {};
    const failed = [];
    const missing = [];
    const parsed = [];
    let done = 0;
    const readOne = async (record) => {
      const { id } = record;
      const tooltipHash = tooltipHashes.get(id);
      const entry = seen[id];
      const reason = needsFetch(entry, record, tooltipHash);
      const kept = records.get(id);
      const sameParser = (entry?.parser ?? state.parser) === parser;
      if (!reason && sameParser && kept && entry?.pageHash === kept.hash) {
        via.reused = (via.reused ?? 0) + 1;
        if (tooltipHash && !entry.tooltipHash) entry.tooltipHash = tooltipHash;
        done += 1;
        return;
      }
      try {
        const fresh = reason === "envChange" || reason === "tooltip";
        let page = await fetchEntity(pageUrl(type, id), { fresh });
        if (!isPageOf(type, id, page.html) && !fresh && CACHED.has(page.via))
          page = await fetchEntity(pageUrl(type, id), { fresh: true });
        if (!isPageOf(type, id, page.html)) {
          const other = pageIdentity(page.html);
          throw typed("MISMATCH", `the page read for ${type}=${id} is ${other.type}=${other.id}`);
        }
        via[page.via] = (via[page.via] ?? 0) + 1;
        records.set(id, {
          id,
          type,
          source: SOURCE,
          fields: parseEntityPage(type, page.html),
          hash: page.hash,
        });
        parsed.push(id);
        if (reason)
          seen[id] = {
            envKey: envKey(record),
            ...(tooltipHash && { tooltipHash }),
            pageHash: page.hash,
            at: now().toISOString(),
          };
        else if (tooltipHash && !entry.tooltipHash) entry.tooltipHash = tooltipHash;
      } catch (error) {
        const stop = NETWORK_ENDING_CODES.has(error.code);
        if (stop && !stopped) {
          stopped = error.code;
          log(
            `stopped ${type} code=${error.code} reason="${error.message}" (cached pages are still read)`,
          );
        }
        if (stop || error.code === "CACHE_MISS") {
          if (!records.has(id)) missing.push(id);
        } else {
          failed.push({ id, code: error.code ?? "PARSE" });
          log(`failed ${type} id=${id} code=${error.code ?? "PARSE"} reason="${error.message}"`);
        }
      }
      done += 1;
      if (done % CHECKPOINT_EVERY === 0) saveState();
      if (done % PROGRESS_EVERY === 0)
        log(
          `progress ${type} done=${done}/${candidates.length} via=${viaLine(via)} failed=${failed.length}`,
        );
    };
    let next = 0;
    const worker = async () => {
      while (next < candidates.length) await readOne(candidates[next++]);
    };
    await Promise.all(Array.from({ length: Math.max(1, concurrency) }, worker));
    const collected = candidates.filter((r) => records.has(r.id)).length;
    const credits = fetchEntity.spent?.firecrawl ?? 0;
    log(
      `done ${type} expected=${candidates.length} collected=${collected} missing=${missing.length} via=${viaLine(via)} failed=${failed.length} credits=${credits}`,
    );
    summary[type] = { expected: candidates.length, collected, via, failed, missing, credits };
    if (dryRun) continue;
    const { text, hash } = jsonlText(records.values());
    writeAtomic(join(outPath, `${type}.jsonl`), text);
    for (const id of parsed) seen[id].parser = parser;
    manifest.types[type] = {
      expected: candidates.length,
      collected,
      ...missingOf(missing),
      failed,
      hash,
      ...(ids && { ids: `${ids.lo}-${ids.hi - 1}` }),
    };
    manifest.ranAt = now().toISOString();
    writeAtomic(manifestPath, `${JSON.stringify(manifest, null, 2)}\n`);
    saveState();
  }
  return { stopped, types: summary };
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
    const config = readJson(values.config ?? join(repoRoot, "tauracle.config.json"), {});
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
