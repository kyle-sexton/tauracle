// The daily Forever refresh as a cheap delta: `node tools/forever.mjs --daily [--full] [--no-consensus]`. STEP_TABLE
// is the pipeline, run in order in one Node process (spell-supersede and consensus run as their own tools):
//   gate daily   runs every day; each step skips unchanged work itself.
//   gate build   runs when the build step saw a new client build, or when the step has not yet succeeded on it.
//   gate weekly  runs when its last success is a week old (WEEK_MS); consensus-all covers that day's consensus.
// What a normal day (same build, nothing new on Wowhead) costs:
//   build      wago.tools build list, cached a day: 0-1 request.        db2, spell-supersede: skipped (build gate).
//   lists      the list pages (LIST_MAX_AGE_DAYS), one Firecrawl credit each: the only credits of a quiet day.
//   tooltips   0 requests: the build gate (tooltips.mjs) skips every tooltip whose list row is unchanged; new and
//              changed rows are fetched; a new build or a 7-day-old full re-check re-checks every id conditionally.
//   pages      credits only for entities new, changed (envChange or tooltip hash) or never fetched; the rest keep their
//              records unopened.
//   foreverdb  /meta and /changes-seen once a pull is complete; skipped without an API key.
//   consensus  route and game-record quests, quest tooltips kept 7 days except the ones the tooltip step fetched.
//   normalize  types whose input files keep their size and mtime are skipped unread; report: the store report plus
//              the stale section (tools/forever/stale.mjs).
// List rows and tooltip hashes are handed from step to step in memory, so no step reads another's output files.
// One line per step: `step <name> gate=.. cost=.. exit=.. requests=<n> (<host>:<n>,..) credits=<n> skipped=<n> ms=..`
// (or `skipped reason=".."`); the gates' memory is data/forever/state/daily.json.
import { execFile } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { delimiter, dirname, join } from 'node:path';
import { repoRoot, tocInterface } from '../config.mjs';
import { runAccuracy } from './accuracy.mjs';
import { buildStatus, foreverRoot, interfaceOf, PRODUCT } from './build.mjs';
import { runDb2 } from './db2.mjs';
import { collect as collectEglink } from './eglink.mjs';
import { extractAll } from './extract.mjs';
import { collect as collectForeverDb } from './foreverdb.mjs';
import { listRecord } from './lib/wowhead.mjs';
import { TYPES as LIST_TYPES, listFetcher, runLists } from './lists.mjs';
import { normalize } from './normalize.mjs';
import { PAGE_TYPES, pageFetcher, runPages } from './pages.mjs';
import { runSources, sourceReport } from './sources.mjs';
import { formatStale, staleOf } from './stale.mjs';
import { loadAreas, runTooltips } from './tooltips.mjs';
import { TYPES as TOOLTIP_TYPES } from './lib/tooltip.mjs';

export const STEP_TABLE = Object.freeze(
  [
    { name: 'build', cmd: 'node tools/forever/build.mjs', gate: 'daily', costClass: 'free' },
    { name: 'db2', cmd: 'node tools/forever/db2.mjs', gate: 'build', costClass: 'free' },
    {
      name: 'spell-supersede',
      cmd: 'node tools/spell-supersede.mjs',
      gate: 'build',
      costClass: 'free',
    },
    {
      name: 'lists',
      cmd: 'node tools/forever/lists.mjs --max-age 0.5',
      gate: 'daily',
      costClass: 'credits',
    },
    { name: 'tooltips', cmd: 'node tools/forever/tooltips.mjs', gate: 'daily', costClass: 'free' },
    { name: 'pages', cmd: 'node tools/forever/pages.mjs', gate: 'daily', costClass: 'credits' },
    {
      name: 'foreverdb',
      cmd: 'node tools/forever/foreverdb.mjs',
      gate: 'daily',
      costClass: 'quota',
    },
    { name: 'eglink', cmd: 'node tools/forever/eglink.mjs', gate: 'daily', costClass: 'free' },
    { name: 'extract', cmd: 'node tools/forever/extract.mjs', gate: 'daily', costClass: 'local' },
    { name: 'questie', cmd: 'node tools/questie.mjs', gate: 'daily', costClass: 'local' },
    {
      name: 'consensus-all',
      cmd: 'node tools/consensus.mjs --all',
      gate: 'weekly',
      costClass: 'credits',
    },
    {
      name: 'consensus',
      cmd: 'node tools/consensus.mjs',
      gate: 'daily',
      costClass: 'credits',
      coveredBy: 'consensus-all',
    },
    {
      name: 'normalize',
      cmd: 'node tools/forever/normalize.mjs',
      gate: 'daily',
      costClass: 'local',
    },
    {
      name: 'sources',
      cmd: 'node tools/forever/sources.mjs --releases',
      gate: 'daily',
      costClass: 'free',
    },
    { name: 'report', cmd: 'node tools/forever.mjs --report', gate: 'daily', costClass: 'local' },
  ].map(Object.freeze),
);

/** The source tags a step that fails leaves unread. */
const STEP_SOURCES = Object.freeze({
  db2: ['db2'],
  lists: ['wowhead-list'],
  tooltips: ['wowhead-tooltip'],
  pages: ['wowhead-page'],
  foreverdb: ['foreverdb'],
  eglink: ['eglink'],
});

const DAY_MS = 86400000;
/** A week less an hour, so a weekly step whose daily start time drifts later still runs on the seventh day. */
export const WEEK_MS = 7 * DAY_MS - 3600000;
/** List pages older than this are read again: each day's run reads them once, a same-day rerun reads the cache. */
export const LIST_MAX_AGE_DAYS = 0.5;
/** Quest tooltips consensus keeps on a gated day (the tooltip step re-reads the changed ones). */
export const CONSENSUS_TOOLTIP_DAYS = 7;

const readJson = (path, fallback) =>
  existsSync(path) ? JSON.parse(readFileSync(path, 'utf8')) : fallback;
function writeJson(path, value) {
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(`${path}.tmp`, `${JSON.stringify(value, null, 2)}\n`);
  renameSync(`${path}.tmp`, path);
}

/**
 * fetchPage options whose plain requests (per host) and Firecrawl scrapes are counted:
 * -> { web, counts: { requests: { <host>: n }, credits } }.
 */
export function meter(web) {
  const counts = { requests: {}, credits: 0 };
  const plain = async (url, init) => {
    const host = new URL(url).hostname;
    counts.requests[host] = (counts.requests[host] ?? 0) + 1;
    return web.plain(url, init);
  };
  const firecrawl =
    web.firecrawl &&
    (async (url, format) => {
      counts.credits += 1;
      return web.firecrawl(url, format);
    });
  return { web: { ...web, plain, ...(firecrawl && { firecrawl }) }, counts };
}

const snapshot = (counts) => ({ requests: { ...counts.requests }, credits: counts.credits });
function delta(before, after) {
  const requests = {};
  for (const [host, n] of Object.entries(after.requests))
    if (n - (before.requests[host] ?? 0)) requests[host] = n - (before.requests[host] ?? 0);
  return { requests, credits: after.credits - before.credits };
}

/**
 * Runs STEP_TABLE (or `table`). steps: { <name>: async (ctx) -> { code, skipped?, credits?, requests?, note?, unread? } };
 * ctx: { build, buildChanged, full, noConsensus, shared, unread, now }, unread { <source>: reason } what the steps so far
 * could not read. counts: the meter's counts. Returns { code, steps: { <name>: { ran, reason?, code, requests, credits,
 * skipped, ms } } }; code is 1 when a step failed.
 */
export async function runDaily(options) {
  const {
    steps,
    table = STEP_TABLE,
    statePath,
    counts = { requests: {}, credits: 0 },
    now = () => new Date(),
    clock = Date.now,
    log = console.log,
    full = false,
    noConsensus = false,
  } = options;
  const state = readJson(statePath, { steps: {} });
  const ctx = { build: null, buildChanged: false, full, noConsensus, shared: {}, unread: {}, now };
  const results = {};
  for (const step of table) {
    const last = state.steps[step.name];
    let reason = null;
    if (!steps[step.name]) reason = 'no implementation';
    else if (noConsensus && step.name === 'consensus') reason = 'run by the caller';
    else if (step.coveredBy && results[step.coveredBy]?.ran && results[step.coveredBy].code === 0)
      reason = `covered by ${step.coveredBy}`;
    else if (step.gate === 'build' && !full) {
      if (!ctx.build) reason = 'build unknown';
      else if (!ctx.buildChanged && last?.code === 0 && last.build === ctx.build)
        reason = `build ${ctx.build} unchanged`;
    } else if (
      step.gate === 'weekly' &&
      !full &&
      last?.code === 0 &&
      now().getTime() - Date.parse(last.at) < WEEK_MS
    )
      reason = `weekly, last ${last.at}`;
    if (reason) {
      results[step.name] = {
        ran: false,
        reason,
        code: 0,
        requests: {},
        credits: 0,
        skipped: 0,
        ms: 0,
      };
      log(`step ${step.name} gate=${step.gate} cost=${step.costClass} skipped reason="${reason}"`);
      continue;
    }
    const before = snapshot(counts);
    const started = clock();
    let out;
    try {
      out = (await steps[step.name](ctx)) ?? {};
    } catch (error) {
      out = { code: 1, note: `error code=${error.code ?? 'ERROR'} message="${error.message}"` };
      log(`step ${step.name} stack ${JSON.stringify(error.stack ?? String(error))}`);
    }
    if (out.code)
      for (const source of STEP_SOURCES[step.name] ?? [])
        ctx.unread[source] = out.note || `step ${step.name} failed`;
    Object.assign(ctx.unread, out.unread);
    const d = delta(before, snapshot(counts));
    for (const [host, n] of Object.entries(out.requests ?? {}))
      d.requests[host] = (d.requests[host] ?? 0) + n;
    const r = {
      ran: true,
      code: out.code ?? 0,
      requests: d.requests,
      credits: d.credits + (out.credits ?? 0),
      skipped: out.skipped ?? 0,
      ms: clock() - started,
    };
    results[step.name] = r;
    const total = Object.values(r.requests).reduce((a, b) => a + b, 0);
    const hosts = Object.entries(r.requests)
      .map(([h, n]) => `${h}:${n}`)
      .join(',');
    log(
      `step ${step.name} gate=${step.gate} cost=${step.costClass} exit=${r.code} requests=${total}${hosts ? ` (${hosts})` : ''} credits=${r.credits} skipped=${r.skipped} ms=${r.ms}${out.note ? ` ${out.note}` : ''}`,
    );
    state.steps[step.name] = {
      at: now().toISOString(),
      build: ctx.build,
      code: r.code,
      ms: r.ms,
      requests: total,
      credits: r.credits,
    };
    writeJson(statePath, state);
  }
  const failed = Object.entries(results)
    .filter(([, r]) => r.code !== 0)
    .map(([n]) => n);
  const total = Object.values(results).reduce(
    (a, r) => a + Object.values(r.requests).reduce((x, y) => x + y, 0),
    0,
  );
  log(
    `daily done requests=${total} credits=${Object.values(results).reduce((a, r) => a + r.credits, 0)} failed=${failed.join(',') || 'none'}`,
  );
  return { code: failed.length ? 1 : 0, steps: results };
}

/** Runs a repo tool as its own process (inheriting the run lock): { code, stdout, stderr }. */
export function spawnTool(args, { repo = repoRoot, timeout = 6 * 3600000 } = {}) {
  const env = {
    ...process.env,
    PATH: `${dirname(process.execPath)}${delimiter}${process.env.PATH ?? ''}`,
  };
  return new Promise((resolve) => {
    execFile(
      process.execPath,
      [join(repo, args[0]), ...args.slice(1)],
      { cwd: repo, env, timeout, maxBuffer: 1 << 28, windowsHide: true },
      (error, stdout, stderr) => {
        resolve({
          code: error ? (typeof error.code === 'number' ? error.code : 1) : 0,
          stdout: String(stdout ?? ''),
          stderr: String(stderr ?? ''),
        });
      },
    );
  });
}

/** consensus.mjs's credits and pages from its last progress line. */
export const consensusSpend = (stdout) => {
  const m = [...stdout.matchAll(/^progress done=\d+\/\d+ pages=(\d+) credits=(\d+)/gm)].at(-1);
  return m ? { pages: Number(m[1]), credits: Number(m[2]) } : { pages: 0, credits: 0 };
};

/**
 * The live step implementations. config: tauracle.config.json; web: (metered) fetchPage options; root: data/forever;
 * overridesDir, observedPath, questsDir: consensus and normalize inputs; types: { lists, tooltips, pages } to narrow;
 * spawn: spawnTool; log.
 */
export function dailySteps({
  config = {},
  web,
  root = foreverRoot,
  repo = repoRoot,
  overridesDir = join(repoRoot, 'data', 'overrides'),
  observedPath = join(repoRoot, 'data', 'observed', 'quests.json'),
  questsDir = join(repoRoot, 'data', 'quests'),
  types = {},
  spawn = spawnTool,
  log = console.log,
}) {
  const product = config.foreverProduct ?? PRODUCT;
  const out = join(root, 'out');
  const addonsDir = config.wowRoot ? join(config.wowRoot, 'Interface', 'AddOns') : null;
  const tail = (r) => {
    for (const l of `${r.stdout}\n${r.stderr}`.trim().split(/\r?\n/).filter(Boolean).slice(-5))
      log(`  ${l}`);
  };
  const consensus = async (ctx, extra) => {
    if (!existsSync(questsDir)) return { code: 0, note: 'skipped: no data/quests' };
    const args = ['tools/consensus.mjs', ...extra];
    const gated = ctx.shared.tooltipModes?.quest === 'gated';
    if (gated) {
      const fresh = join(root, 'state', 'consensus-tooltip-fresh.json');
      writeJson(fresh, ctx.shared.tooltipTouched?.quest ?? []);
      args.push('--tooltip-max-age', String(CONSENSUS_TOOLTIP_DAYS), '--tooltip-fresh', fresh);
    }
    const r = await spawn(args, { repo });
    tail(r);
    const spend = consensusSpend(r.stdout);
    return {
      code: r.code,
      credits: spend.credits,
      note: `pages=${spend.pages}${gated ? ` tooltips=gated fresh=${ctx.shared.tooltipTouched?.quest?.length ?? 0}` : ''}`,
    };
  };
  return {
    build: async (ctx) => {
      const statePath = join(root, 'state', 'build.json');
      try {
        const { current, changed } = await buildStatus({
          wowRoot: config.wowRoot,
          product,
          web,
          statePath,
        });
        ctx.build = `${current.version}:${current.buildKey}`;
        ctx.buildChanged = changed;
        const client = interfaceOf(current.version),
          toc = tocInterface();
        const differs =
          client === toc
            ? ''
            : ` client interface=${client} differs from "## Interface: ${toc}" in addon/Tauracle/Tauracle.toc`;
        return { code: 0, note: `build=${ctx.build} changed=${changed}${differs}` };
      } catch (error) {
        // An unreadable build keeps the last one seen, so the tooltip gate does not turn a failed check into a full re-check.
        const saved = readJson(statePath, null);
        ctx.build = saved ? `${saved.version}:${saved.buildKey}` : null;
        return {
          code: 1,
          note: `error code=${error.code ?? 'ERROR'} message="${error.message}" using=${ctx.build ?? 'none'}`,
        };
      }
    },
    db2: async () => {
      const r = await runDb2({ wowRoot: config.wowRoot, web, root, product, log });
      return { code: r.ok ? 0 : 1, note: r.skipped ? 'outputs current' : '' };
    },
    'spell-supersede': async () => {
      const r = await spawn(['tools/spell-supersede.mjs'], { repo });
      tail(r);
      return { code: r.code };
    },
    lists: async (ctx) => {
      const fetchList = listFetcher({
        ...web,
        rawCacheRoot: join(root, 'raw', 'wowhead-list'),
        budget: 'daily',
        maxAgeDays: LIST_MAX_AGE_DAYS,
      });
      const r = await runLists({
        types: types.lists ?? Object.keys(LIST_TYPES),
        fetchList,
        outDir: root,
        now: web.now,
        log,
      });
      ctx.shared.lists = Object.fromEntries(
        Object.entries(r.types).map(([type, res]) => [
          type,
          new Map([...res.rows.values()].map((row) => [row.id, listRecord(type, row)])),
        ]),
      );
      return { code: r.stopped ? 1 : 0, note: r.stopped ? `stopped=${r.stopped}` : '' };
    },
    tooltips: async (ctx) => {
      const chosen = types.tooltips ?? TOOLTIP_TYPES;
      const inputs = {};
      for (const type of chosen) {
        const list = ctx.shared.lists?.[type];
        if (list?.size)
          inputs[type] = {
            ids: [...list.keys()].sort((a, b) => a - b),
            from: 'wowhead-list',
            listHashes: new Map([...list].map(([id, r]) => [id, r.hash])),
          };
      }
      const manifest = await runTooltips({
        types: chosen,
        inputs,
        web: {
          ...web,
          cacheRoot: join(root, 'raw', 'wowhead-tooltip'),
          rawCacheRoot: join(root, 'raw', 'wowhead-tooltip', '.raw'),
        },
        outRoot: out,
        statePath: join(root, 'state', 'wowhead-tooltip.json'),
        areas: loadAreas({}, config, log),
        build: ctx.build,
        full: ctx.full,
        clock: () => web.now().getTime(),
        log,
      });
      const counts = Object.entries(manifest.counts);
      ctx.shared.tooltipHashes = Object.fromEntries(counts.map(([type, c]) => [type, c.hashes]));
      ctx.shared.tooltipTouched = Object.fromEntries(counts.map(([type, c]) => [type, c.touched]));
      ctx.shared.tooltipModes = Object.fromEntries(counts.map(([type, c]) => [type, c.mode]));
      const sum = (k) => counts.reduce((a, [, c]) => a + c[k], 0);
      return {
        code: 0,
        skipped: sum('skippedUnchanged'),
        note: `checked=${sum('checked')} new=${sum('new')} modes=${counts.map(([t, c]) => `${t}:${c.mode}`).join(',')}`,
      };
    },
    pages: async (ctx) => {
      const fetchEntity = pageFetcher(
        { ...web, rawCacheRoot: join(root, 'raw', 'wowhead-page'), budget: 'daily' },
        { sharedRawRoot: web.rawCacheRoot },
      );
      const r = await runPages({
        types: types.pages ?? PAGE_TYPES,
        fetchEntity,
        outDir: root,
        inputs: { lists: ctx.shared.lists, tooltips: ctx.shared.tooltipHashes },
        now: web.now,
        log,
      });
      const reused = Object.values(r.types).reduce((a, t) => a + (t.via.reused ?? 0), 0);
      return {
        code: r.stopped ? 1 : 0,
        skipped: reused,
        note: r.stopped ? `stopped=${r.stopped}` : '',
      };
    },
    foreverdb: async () => {
      const r = await collectForeverDb({
        config,
        transport: (url, init) => web.plain(url, init),
        root,
        now: web.now,
        log,
      });
      return {
        code: 0,
        note: r.skipped ? `skipped=${r.skipped}` : `changes=${JSON.stringify(r.changes ?? {})}`,
      };
    },
    eglink: async () => {
      const r = await collectEglink({ plain: web.plain, root, now: web.now, log });
      const failed = r.failed.map((f) => `${f.file} ${f.code}`).join(', ');
      return {
        code: failed ? 1 : 0,
        note: `build=${r.build} changed=${r.changed.length}${failed ? ` failed=${failed}` : ''}`,
      };
    },
    extract: async () => {
      if (!addonsDir || !existsSync(addonsDir))
        return { code: 0, note: 'skipped: no AddOns folder' };
      const { failed } = await extractAll({ addonsDir, out: root, log });
      return { code: Object.keys(failed).length ? 1 : 0, unread: failed };
    },
    questie: async () => {
      if (!config.wowRoot || !existsSync(join(config.wowRoot, 'Interface', 'AddOns', 'QuestieDB')))
        return { code: 0, note: 'skipped: QuestieDB not installed' };
      const r = await spawn(['tools/questie.mjs', '--out', questsDir], { repo });
      tail(r);
      return { code: r.code };
    },
    'consensus-all': (ctx) => consensus(ctx, ['--all']),
    consensus: (ctx) => consensus(ctx, []),
    normalize: async () => {
      const r = await normalize({ inRoot: root, outRoot: root, observedPath, questsDir, log });
      const all = Object.values(r.types);
      return { code: 0, skipped: all.filter((t) => t.skipped).length, note: `types=${all.length}` };
    },
    sources: async (ctx) => {
      const measured = await runAccuracy({ root, now: web.now }).then(
        () => null,
        (error) => error,
      );
      await runSources({ root, addonsDir, plain: web.plain, failed: ctx.unread, now: web.now });
      return measured ? { code: 1, note: `error accuracy="${measured.message}"` } : { code: 0 };
    },
    report: async (ctx) => {
      for (const line of sourceReport(root)) log(line);
      for (const line of formatStale(
        staleOf({ root, overridesDir, lists: ctx.shared.lists, limits: web.limits }),
      ))
        log(line);
      return { code: 0 };
    },
  };
}
