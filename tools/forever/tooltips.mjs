import { existsSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { parseArgs } from "node:util";

import { addonRoot, localConfig, repoRoot } from "../config.mjs";
import { areaMap, ParseError } from "../consensus.mjs";
import { printLine } from "../print.mjs";
import { fetchPage, hostLimits, liveOptions, rawBody, writeAtomic } from "../web.mjs";
import { clientBuild } from "./build.mjs";
import { withRunLock } from "./lib/runlock.mjs";
import { SOURCE, TYPES, tooltipUrl, toRecord, withBackoff } from "./lib/tooltip.mjs";
import { jsonlText, missingOf, readJson, readJsonl } from "./lib/wowhead.mjs";

const STATE_EVERY = 50;
const STATE_MIN_MS = 10000;
const FULL_DAYS = 7;
const PROGRESS_EVERY = 500;
const HOST = "nether.wowhead.com";
const VIA = ["reused", "cache", "not-modified", "plain"];
const DAY_MS = 86400000;

export const tooltipCache = (forever) => ({
  cacheRoot: join(forever, "raw", SOURCE),
  rawCacheRoot: join(forever, "raw", SOURCE, ".raw"),
});

function parseRange(arg) {
  const m = /^(\d+)(?:-(\d+))?$/.exec(String(arg).trim());
  if (!m) throw new Error(`--ids takes a-b, got ${arg}`);
  const [a, b] = [Number(m[1]), Number(m[2] ?? m[1])];
  if (b < a) throw new Error(`--ids ${arg}: the end is below the start`);
  return [a, b];
}

function idsOf(path) {
  const hashes = new Map();
  for (const line of readFileSync(path, "utf8").split("\n")) {
    if (!line.trim()) continue;
    const r = JSON.parse(line);
    if (Number.isInteger(r.id) && !hashes.has(r.id)) hashes.set(r.id, r.hash);
  }
  return { ids: [...hashes.keys()].sort((a, b) => a - b), hashes };
}

export function inputIds({ type, outRoot, idsArg }) {
  const range = idsArg ? parseRange(idsArg) : null;
  for (const from of ["wowhead-list", "db2"]) {
    const path = join(outRoot, from, `${type}.jsonl`);
    if (existsSync(path)) {
      const { ids, hashes } = idsOf(path);
      const hashed = from === "wowhead-list" && [...hashes.values()].some(Boolean);
      return {
        ids: range ? ids.filter((id) => id >= range[0] && id <= range[1]) : ids,
        from,
        ...(hashed && { listHashes: hashes }),
      };
    }
  }
  if (!range) return null;
  return {
    ids: Array.from({ length: range[1] - range[0] + 1 }, (_, i) => range[0] + i),
    from: "ids",
  };
}

const viaLine = (via) =>
  VIA.filter((k) => via[k])
    .map((k) => `${k}:${via[k]}`)
    .join(",") || "none";
const failureCode = (error) =>
  error.code === "RECENTLY_FAILED" ? (error.failure?.code ?? "RECENTLY_FAILED") : error.code;

function checkMode({ prev, build, full = false, now, fullDays = FULL_DAYS }) {
  if (full || !build || !prev?.fullAt || prev.build !== build) return "full";
  return now.getTime() - Date.parse(prev.fullAt) > fullDays * DAY_MS ? "full" : "gated";
}

function resolveTooltipInput({ type, inputs, ids, outRoot, idsArg }) {
  if (inputs?.[type]) return inputs[type];
  if (ids?.[type]) return { ids: [...new Set(ids[type])].sort((a, b) => a - b), from: "ids" };
  return inputIds({ type, outRoot, idsArg });
}

function initTypeState({ state, type, idsArg, build, full, now }) {
  const prev = state.types[type];
  const last = idsArg ? (prev?.range?.ids === idsArg ? prev.range : null) : prev;
  const resumeMark =
    last && !last.complete && last.watermark != null ? last.watermark : Number.NEGATIVE_INFINITY;
  const mode = checkMode({ prev, build, full, now: now() });
  const pass = {
    startedAt: resumeMark > Number.NEGATIVE_INFINITY ? last.startedAt : now().toISOString(),
    watermark: resumeMark > Number.NEGATIVE_INFINITY ? resumeMark : null,
    complete: false,
  };
  const st = {
    ...prev,
    hashes: prev?.hashes ?? {},
    lists: prev?.lists ?? {},
    range: idsArg ? { ids: idsArg, ...pass } : undefined,
  };
  const progress = idsArg ? st.range : Object.assign(st, pass);
  state.types[type] = st;
  return { st, progress, mode, resumeMark };
}

function tryReuseTooltip(ctx, id, unchanged) {
  if (!unchanged) return false;
  ctx.tally.skippedUnchanged += 1;
  const kept = ctx.prior.get(id);
  if (!kept || kept.hash !== ctx.st.hashes[id]) return false;
  ctx.via.reused = (ctx.via.reused ?? 0) + 1;
  ctx.records.set(id, kept);
  return true;
}

async function fetchTooltipPage(ctx, id, age) {
  try {
    return await ctx.fetch(tooltipUrl(ctx.type, id), { ...ctx.opts, maxAgeDays: age });
  } catch (error) {
    if (!error.code) throw error;
    ctx.failed.set(id, failureCode(error));
    return null;
  }
}

function parseAndStoreTooltip(ctx, id, page, key) {
  try {
    ctx.records.set(
      id,
      toRecord(ctx.type, id, rawBody(page.text), page.hash, { areas: ctx.areas }),
    );
  } catch (error) {
    if (!(error instanceof ParseError)) throw error;
    ctx.log(`parse failed type=${ctx.type} id=${id} reason="${error.message}"`);
    ctx.failed.set(id, "PARSE");
    return;
  }
  if (ctx.st.hashes[id] !== page.hash) ctx.changed += 1;
  ctx.st.hashes[id] = page.hash;
  if (key) ctx.st.lists[id] = key;
  else delete ctx.st.lists[id];
}

async function processTooltipId(ctx, id) {
  const known = ctx.st.hashes[id] !== undefined;
  const key = ctx.listKey(id);
  const unchanged = known && ctx.mode === "gated" && (ctx.st.lists[id] ?? null) === key;
  if (tryReuseTooltip(ctx, id, unchanged)) return;
  if (!unchanged) {
    ctx.tally[known ? "checked" : "new"] += 1;
    ctx.touched.push(id);
  }
  const recheck = ctx.recheckAll || (known && ctx.mode === "gated");
  const age =
    unchanged || id <= ctx.resumeMark ? Number.POSITIVE_INFINITY : recheck ? -1 : ctx.maxAgeDays;
  const page = await fetchTooltipPage(ctx, id, age);
  if (!page) return;
  ctx.via[page.via] = (ctx.via[page.via] ?? 0) + 1;
  parseAndStoreTooltip(ctx, id, page, key);
}

async function runTooltipWorkers(ctx) {
  let next = 0;
  let mark = 0;
  const finished = new Set();
  const advanceWatermark = (id) => {
    finished.add(id);
    while (mark < ctx.list.length && finished.has(ctx.list[mark])) mark += 1;
    if (mark) ctx.progress.watermark = ctx.list[mark - 1];
  };
  const worker = async () => {
    while (next < ctx.list.length) {
      const id = ctx.list[next++];
      await processTooltipId(ctx, id);
      advanceWatermark(id);
      ctx.handled += 1;
      if (ctx.handled % STATE_EVERY === 0 && ctx.clock() - ctx.savedAt() >= STATE_MIN_MS)
        ctx.saveState();
      if (ctx.handled % PROGRESS_EVERY === 0)
        ctx.log(
          `progress ${ctx.type} done=${ctx.handled}/${ctx.list.length} via=${viaLine(ctx.via)} failed=${ctx.failed.size}`,
        );
    }
  };
  await Promise.all(Array.from({ length: Math.min(ctx.concurrency, ctx.list.length) }, worker));
}

function finalizeTooltipType(ctx) {
  const { type, input, list, asked, records, failed, via, progress, st, mode, tally, touched } =
    ctx;
  progress.complete = list.length === input.ids.length;
  if (progress.complete && !ctx.idsArg && mode === "full")
    Object.assign(st, { fullAt: ctx.now().toISOString(), build: ctx.build });
  ctx.saveState();
  const { text, hash } = jsonlText(records.values());
  writeAtomic(join(ctx.outDir, `${type}.jsonl`), text);
  const ran = { collected: list.filter((id) => records.has(id)).length, failed: failed.size };
  const recorded = ctx.idsArg ? ctx.manifest.types[type] : undefined;
  for (const { id, code } of recorded?.failed ?? []) if (!asked.has(id)) failed.set(id, code);
  const failedIds = [...failed.keys()].sort((a, b) => a - b);
  const whole = ctx.idsArg ? inputIds({ type, outRoot: ctx.outRoot }) : input;
  const named = new Set([...(whole ?? input).ids, ...records.keys(), ...failedIds]).size;
  ctx.manifest.types[type] = {
    expected: whole ? named : Math.max(named, recorded?.expected ?? 0),
    collected: records.size,
    ...missingOf(failedIds),
    failed: failedIds.map((id) => ({ id, code: failed.get(id) })),
    hash,
    from: whole?.from ?? recorded?.from ?? input.from,
    complete: ctx.idsArg ? (recorded?.complete ?? false) : st.complete,
  };
  if (!progress.complete)
    ctx.log(
      `stopped type=${type} reason="--max ${ctx.max}" pending=${input.ids.length - list.length}`,
    );
  const deltaRequests = ctx.requests() - ctx.before;
  ctx.log(
    `done ${type} expected=${input.ids.length} collected=${ran.collected} failed=${ran.failed} via=${viaLine(via)} requests=${deltaRequests} changed=${ctx.changed} ms=${ctx.clock() - ctx.started} mode=${mode} skipped-unchanged=${tally.skippedUnchanged} checked=${tally.checked} new=${tally.new}`,
  );
  return {
    requests: deltaRequests,
    mode,
    ...tally,
    touched: touched.sort((a, b) => a - b),
    hashes: new Map([...records].map(([id, r]) => [id, r.hash])),
  };
}

async function runTooltipType(type, runCtx) {
  const input = resolveTooltipInput({
    type,
    inputs: runCtx.inputs,
    ids: runCtx.ids,
    outRoot: runCtx.outRoot,
    idsArg: runCtx.idsArg,
  });
  if (!input) {
    runCtx.log(
      `skipped type=${type} reason="no id list: no wowhead-list or db2 jsonl and no --ids"`,
    );
    return null;
  }
  if (runCtx.dryRun) {
    runCtx.log(`plan type=${type} ids=${input.ids.length} from=${input.from}`);
    return null;
  }
  const { st, progress, mode, resumeMark } = initTypeState({
    state: runCtx.state,
    type,
    idsArg: runCtx.idsArg,
    build: runCtx.build,
    full: runCtx.full,
    now: runCtx.now,
  });
  const listHashes = input.listHashes ?? new Map();
  const prior =
    mode === "gated" || runCtx.idsArg ? readJsonl(join(runCtx.outDir, `${type}.jsonl`)) : new Map();
  const list = runCtx.max
    ? input.ids
        .filter((id) => id <= resumeMark)
        .concat(input.ids.filter((id) => id > resumeMark).slice(0, runCtx.max))
    : input.ids;
  const asked = new Set(list);
  const ctx = {
    ...runCtx,
    type,
    input,
    st,
    progress,
    mode,
    resumeMark,
    list,
    asked,
    prior,
    listKey: (id) => listHashes.get(id)?.slice(0, 16) ?? null,
    recheckAll: mode === "full" && Boolean(runCtx.build),
    tally: { skippedUnchanged: 0, checked: 0, new: 0 },
    touched: [],
    records: new Map(runCtx.idsArg ? [...prior].filter(([id]) => !asked.has(id)) : []),
    failed: new Map(),
    via: {},
    changed: 0,
    handled: 0,
    started: runCtx.clock(),
    before: runCtx.requests(),
  };
  await runTooltipWorkers(ctx);
  return finalizeTooltipType(ctx);
}

export async function runTooltips({
  types = TYPES,
  inputs,
  ids,
  idsArg,
  web,
  outRoot,
  statePath,
  areas = new Map(),
  build = null,
  full = false,
  maxAgeDays = 1,
  max,
  dryRun = false,
  clock = Date.now,
  sleep,
  log = printLine,
  fetch = fetchPage,
}) {
  const outDir = join(outRoot, SOURCE);
  const manifestPath = join(outDir, "manifest.json");
  const now = web.now ?? (() => new Date(clock()));
  let reqCount = 0;
  const counted = async (url, init) => {
    reqCount += 1;
    return web.plain(url, init);
  };
  const plain = withBackoff(counted, {
    clock,
    sleep,
    onBackoff: (b) =>
      log(
        `backoff status=${b.status} attempt=${b.attempt} ms=${b.ms} retryAfter=${b.retryAfter ?? "none"} url=${b.url}`,
      ),
  });
  const opts = { ...web, now, plain, plainOnly: true, retries: 0 };
  const concurrency = Math.max(1, hostLimits(web.limits, HOST).concurrency);
  const state = readJson(statePath, { source: SOURCE, types: {} });
  const manifest = {
    ...readJson(manifestPath, { types: {} }),
    source: SOURCE,
    build: readJson(join(outRoot, "db2", "manifest.json"), {}).build ?? null,
    ranAt: now().toISOString(),
  };
  let savedAtMs = clock();
  const saveState = () => {
    writeAtomic(statePath, `${JSON.stringify(state)}\n`);
    savedAtMs = clock();
  };
  const runCtx = {
    inputs,
    ids,
    idsArg,
    outRoot,
    outDir,
    state,
    manifest,
    opts,
    areas,
    build,
    full,
    maxAgeDays,
    max,
    dryRun,
    clock,
    now,
    log,
    fetch,
    concurrency,
    saveState,
    savedAt: () => savedAtMs,
    requests: () => reqCount,
  };
  const counts = {};
  for (const type of types) {
    const result = await runTooltipType(type, runCtx);
    if (result) counts[type] = result;
  }
  if (!dryRun) writeAtomic(manifestPath, `${JSON.stringify(manifest, null, 2)}\n`);
  return Object.defineProperty(manifest, "counts", { value: counts, enumerable: false });
}

export function loadAreas(cli, config, log) {
  const addons = config.wowRoot ? join(config.wowRoot, "Interface", "AddOns") : null;
  const dirs = [
    cli.questie,
    join(addonRoot, "Tauracle_QuestieDB"),
    addons && join(addons, "QuestieDB"),
  ].filter(Boolean);
  for (const dir of dirs) {
    const path = join(dir, "support", "Forever", "Zones", "areaIdToUiMapId.lua");
    if (existsSync(path)) return areaMap(readFileSync(path, "utf8"));
  }
  log(
    `skipped spawns reason="no areaIdToUiMapId.lua in ${dirs.join(", ")}; coordinates stay under extra.coords"`,
  );
  return new Map();
}

async function main() {
  const { values: cli } = parseArgs({
    options: {
      type: { type: "string" },
      ids: { type: "string" },
      "dry-run": { type: "boolean" },
      max: { type: "string" },
      "max-age": { type: "string" },
      full: { type: "boolean" },
      config: { type: "string" },
      out: { type: "string" },
      questie: { type: "string" },
    },
  });
  const config = localConfig(cli.config);
  const outRoot = cli.out ?? join(repoRoot, "data", "forever", "out");
  const forever = dirname(outRoot);
  const types = cli.type ? cli.type.split(",").map((t) => t.trim()) : TYPES;
  const unknown = types.filter((t) => !TYPES.includes(t));
  if (unknown.length)
    throw new Error(`--type ${unknown.join(",")}: tooltips exist for ${TYPES.join(", ")}`);
  const max = cli.max === undefined ? undefined : Number(cli.max);
  if (max !== undefined && !(Number.isInteger(max) && max > 0))
    throw new Error(`--max takes a positive integer, got ${cli.max}`);
  const maxAgeDays = cli["max-age"] === undefined ? 1 : Number(cli["max-age"]);
  if (!(maxAgeDays >= 0)) throw new Error(`--max-age takes days, got ${cli["max-age"]}`);
  const live = liveOptions(config);
  const build = await clientBuild({ config, web: live, log: printLine });
  await runTooltips({
    build,
    full: Boolean(cli.full),
    types,
    idsArg: cli.ids,
    web: { ...live, ...tooltipCache(forever) },
    outRoot,
    statePath: join(forever, "state", `${SOURCE}.json`),
    areas: loadAreas(cli, config, printLine),
    maxAgeDays,
    max,
    dryRun: cli["dry-run"],
  });
}

if (import.meta.main) {
  withRunLock(main).catch((error) => {
    console.error(`tooltips failed: ${error.stack}`);
    process.exitCode = 1;
  });
}
