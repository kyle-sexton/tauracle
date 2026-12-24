// The daily refresh job's deterministic part; tools/refresh-run.mjs drives it, run daily by the Windows scheduled task
// tauracle-refresh (register: pwsh -NoProfile -File tools/schedule-refresh.ps1 -Register [-At '5:00 AM']).
// Usage: node tools/refresh.mjs --check      prints due=<sources,route,research | none> stale=<hours since lastRun | never>
//        node tools/refresh.mjs --record     writes the RefreshRecord to data/refresh.json (after a refresh succeeded)
//        node tools/refresh.mjs --research [--dry-run]   re-reads the due specs' sources through web.mjs
//        node tools/refresh.mjs --promote    moves newer data/live/research/ files into data/research/
// --check, --record and --research take --addons <AddOns dir>, --ledger <refresh.json> and --specs <specs.json>.
// Due: sources when an installed source's TOC version differs from the recorded one; route when the RXPGuides
// version or guide hash differs; research when a spec's asOf is over 24 hours old and it was not attempted today.
// It writes only git-ignored files (data/refresh.json); --promote writes data/research/ for an attended commit.
import { copyFileSync, existsSync, readdirSync, readFileSync, renameSync, rmSync } from "node:fs";
import { basename, join } from "node:path";
import { parseArgs } from "node:util";

import { loadConfig, localConfig, repoRoot } from "./config.mjs";
import { textHash } from "./guide-text.mjs";
import { pickResearch } from "./plan.mjs";
import { printLine } from "./print.mjs";
import { guideHash } from "./route.mjs";
import { installedVersions } from "./vendor.mjs";
import {
  LIMITS,
  liveOptions,
  retryBusy,
  slug,
  fetchPage as webFetch,
  webLimits,
  withLock,
  writeAtomic,
} from "./web.mjs";

const DAY = 86400000;

/** The ledger, {} when there is none; one that does not parse (a power cut) is set aside as <path>.unreadable. One that
 *  cannot be read throws and stays where it is: it holds the pending pages and the credit count. */
export function readLedger(path) {
  if (!existsSync(path)) return {};
  const text = retryBusy(() => readFileSync(path, "utf8"));
  try {
    return JSON.parse(text);
  } catch {
    renameSync(path, `${path}.unreadable`);
    return {};
  }
}

/** Merges `change` (an object, or a function of the ledger returning one) into the ledger; undefined drops a key. */
export const updateLedger = (ctx, change) =>
  withLock(ctx.ledgerPath, async () => {
    const ledger = readLedger(ctx.ledgerPath);
    const next = { ...ledger, ...(typeof change === "function" ? change(ledger) : change) };
    writeAtomic(ctx.ledgerPath, `${JSON.stringify(next, null, 2)}\n`);
    return next;
  });

const today = (now) => now().toISOString().slice(0, 10);
const specKey = (s) => `${s.classId}:${s.specId}`;
const specs = (ctx) => JSON.parse(readFileSync(ctx.specsPath, "utf8")).specs;

/** Each spec's effective research (the newer of tracked and live) and its recorded state. */
function specStates(ctx, ledger) {
  const recorded = new Map((ledger.specs ?? []).map((s) => [specKey(s), s]));
  return specs(ctx).map((s) => {
    const picked = pickResearch(s, ctx);
    const was = recorded.get(specKey(s));
    const old = ctx.now() - Date.parse(picked.research.asOf) > DAY;
    return {
      spec: s,
      picked,
      lastAttempt: was?.lastAttempt ?? null,
      due: old && was?.lastAttempt !== today(ctx.now),
    };
  });
}

/** { due: [sources, route, research], stale (hours or null), lines } from the installed addons, research and record. */
export function checkDue(ctx) {
  const ledger = readLedger(ctx.ledgerPath);
  const lines = [];
  const recorded = new Map((ledger.sources ?? []).map((s) => [s.id, s.version]));
  for (const s of installedVersions(ctx.addonsDir)) {
    if (recorded.get(s.id) !== s.version)
      lines.push(`source=${s.id} recorded=${recorded.get(s.id) ?? "none"} installed=${s.version}`);
  }
  const sourcesDue = lines.length > 0;
  const rxp = guideHash(join(ctx.addonsDir, "RXPGuides"));
  const routeDue = ledger.rxp?.version !== rxp.version || ledger.rxp?.hash !== rxp.hash;
  if (routeDue)
    lines.push(
      `route recorded=${ledger.rxp?.version ?? "none"}/${ledger.rxp?.hash ?? "none"} installed=${rxp.version}/${rxp.hash}`,
    );
  const research = specStates(ctx, ledger).filter((s) => s.due);
  for (const s of research)
    lines.push(
      `research=${basename(s.spec.research)} asOf=${s.picked.research.asOf} from=${s.picked.from}`,
    );
  const due = [
    sourcesDue && "sources",
    routeDue && "route",
    research.length > 0 && "research",
  ].filter(Boolean);
  const stale = ledger.lastRun
    ? Math.floor((ctx.now() - Date.parse(ledger.lastRun)) / 3600000)
    : null;
  return { due, stale, lines };
}

/** Output lines of --check: the due= stale= line first, then one line per reason. */
export function formatCheck({ due, stale, lines }) {
  return [`due=${due.length ? due.join(",") : "none"} stale=${stale ?? "never"}`, ...lines];
}

/** Writes lastRun, the installed source versions, the guide hash and each spec's asOf; a spec still over a day
 *  old gets today's lastAttempt, so its research is tried once a day. Keeps the credit ledger (`web`).
 *  `installed: false` keeps the recorded sources and guide hash, so sources and route stay due (the game ran). */
export async function record(ctx, { installed = true } = {}) {
  return updateLedger(ctx, (ledger) => {
    const states = specStates(ctx, ledger).map((s) => ({
      classId: s.spec.classId,
      specId: s.spec.specId,
      asOf: s.picked.research.asOf,
      lastAttempt: s.due ? today(ctx.now) : s.lastAttempt,
    }));
    const was = new Map((ledger.sources ?? []).map((s) => [s.id, s.version]));
    const seen = installed
      ? {
          sources: installedVersions(ctx.addonsDir).map((s) => ({
            ...s,
            changed: was.get(s.id) !== s.version,
          })),
          rxp: guideHash(join(ctx.addonsDir, "RXPGuides")),
        }
      : {};
    return { lastRun: ctx.now().toISOString(), ...seen, specs: states };
  });
}

/** Moves each live research file whose asOf is newer than or equal to the tracked one into data/research/, and drops
 *  one identical to it, so a promoted copy never shadows a later tracked edit; returns the tracked paths written. */
export function promote(ctx) {
  const out = [];
  for (const s of specs(ctx)) {
    const live = join(ctx.liveDir, basename(s.research));
    const tracked = join(ctx.repo, s.research);
    if (!existsSync(live)) continue;
    const [a, b] = [readFileSync(live, "utf8"), readFileSync(tracked, "utf8")];
    if (a !== b) {
      if (Date.parse(JSON.parse(a).asOf) < Date.parse(JSON.parse(b).asOf)) continue;
      copyFileSync(live, tracked);
      out.push(s.research);
    }
    rmSync(live);
  }
  return out;
}

function cacheEntry(ctx, url) {
  const { host, name } = slug(url);
  const path = join(ctx.cacheRoot, host, name);
  if (!existsSync(path)) return null;
  const text = readFileSync(path, "utf8");
  const split = text.indexOf("\n\n");
  const head = split < 0 ? text : text.slice(0, split);
  const body = split < 0 ? "" : text.slice(split + 2);
  const field = (name) => new RegExp(`^${name}: (.+)$`, "m").exec(head)?.[1];
  const recorded = field("textHash");
  return {
    via: field("via"),
    fetchedAt: field("fetchedAt") ?? "",
    body,
    get textHash() {
      return recorded ?? textHash(body);
    },
  };
}

/** True when the host has cached pages and every one came through firecrawl. */
function firecrawlHost(ctx, host, memo) {
  if (!memo.has(host)) {
    const dir = join(ctx.cacheRoot, host);
    const pages = existsSync(dir) ? readdirSync(dir).filter((f) => f.endsWith(".md")) : [];
    const viaOf = (f) => /^via: (.+)$/m.exec(readFileSync(join(dir, f), "utf8"))?.[1];
    memo.set(host, pages.length > 0 && pages.every((f) => viaOf(f) === "firecrawl"));
  }
  return memo.get(host);
}

/** The due specs' source URLs: plain ones (all, re-read daily) and firecrawl-only ones (cached via firecrawl, or
 *  uncached on a host only firecrawl has read), never-fetched and then oldest fetch first,
 *  cut to the credits left today under ctx.limits (the limits fetchPage uses; dailyCap null is no cap);
 *  `deferred` counts the firecrawl pages left for a later day. */
export function researchTargets(ctx) {
  const ledger = readLedger(ctx.ledgerPath);
  const byUrl = new Map();
  for (const s of specStates(ctx, ledger).filter((x) => x.due)) {
    const file =
      s.picked.from === "live"
        ? `data/live/research/${basename(s.spec.research)}`
        : s.spec.research;
    for (const src of s.picked.research.sources) {
      if (!/^https:\/\//.test(src.url)) continue;
      const t = byUrl.get(src.url) ?? { url: src.url, files: [], cache: cacheEntry(ctx, src.url) };
      if (!t.files.includes(file)) t.files.push(file);
      byUrl.set(src.url, t);
    }
  }
  const memo = new Map();
  const viaFirecrawl = (t) =>
    t.cache ? t.cache.via === "firecrawl" : firecrawlHost(ctx, slug(t.url).host, memo);
  const all = [...byUrl.values()];
  const plain = all.filter((t) => !viaFirecrawl(t));
  const firecrawl = all
    .filter(viaFirecrawl)
    .sort((a, b) => (a.cache?.fetchedAt ?? "").localeCompare(b.cache?.fetchedAt ?? ""));
  const web = ledger.web ?? {};
  const cap = (ctx.limits ?? LIMITS).dailyCap;
  const left =
    cap == null
      ? Number.POSITIVE_INFINITY
      : Math.max(0, cap - (web.day === today(ctx.now) ? (web.creditsToday ?? 0) : 0));
  return {
    plain,
    rotation: firecrawl.slice(0, left),
    deferred: Math.max(0, firecrawl.length - left),
  };
}

/** The fetchPage error codes that say no further credit will be given today. */
const NO_CREDIT = new Set(["FLOOR", "DAILY_CAP", "RESEARCH_BUDGET", "CREDIT_CHECK"]);

/** Fetches the targets (web.mjs, at most half a day old so every nightly run reads them, daily budget) and reports per page { url, files, via, changed, error };
 *  changed means the page's guide text (guide-text.mjs textHash) differs, not its markup, ads or timestamps.
 *  A page that fails leaves the others to be read; only a refused credit stops the rotation. A dry run lists the targets without fetching. */
export async function refreshResearch(
  ctx,
  { fetchPage = webFetch, fetchOptions = {}, dryRun = false, targets = researchTargets(ctx) } = {},
) {
  const { plain, rotation } = targets;
  const results = [];
  for (const [kind, list] of [
    ["plain", plain],
    ["firecrawl", rotation],
  ]) {
    for (const t of list) {
      if (dryRun) {
        results.push({ url: t.url, files: t.files, via: `planned-${kind}`, changed: null });
        continue;
      }
      try {
        const page = await fetchPage(t.url, { ...fetchOptions, maxAgeDays: 0.5, budget: "daily" });
        results.push({
          url: t.url,
          files: t.files,
          via: page.via,
          changed: cacheEntry(ctx, t.url)?.textHash !== t.cache?.textHash,
        });
      } catch (error) {
        results.push({
          url: t.url,
          files: t.files,
          via: "error",
          changed: null,
          error: error.message,
        });
        if (NO_CREDIT.has(error.code)) break;
      }
    }
  }
  return results;
}

/** The live context; --addons, --ledger and --specs point --check, --record and --research at fixtures. */
export function liveContext(flags = {}) {
  return {
    limits: webLimits(localConfig()),
    get addonsDir() {
      return flags.addons ?? join(loadConfig().wowRoot, "Interface", "AddOns");
    },
    ledgerPath: flags.ledger ?? join(repoRoot, "data", "refresh.json"),
    specsPath: flags.specs ?? join(repoRoot, "data", "specs.json"),
    repo: repoRoot,
    liveDir: join(repoRoot, "data", "live", "research"),
    cacheRoot: join(repoRoot, "data", "web-cache"),
    now: () => new Date(),
  };
}

if (import.meta.main) {
  const { values: v } = parseArgs({
    options: {
      check: { type: "boolean" },
      record: { type: "boolean" },
      research: { type: "boolean" },
      promote: { type: "boolean" },
      "dry-run": { type: "boolean" },
      addons: { type: "string" },
      ledger: { type: "string" },
      specs: { type: "string" },
    },
  });
  if (v.promote) {
    const copied = promote(liveContext(v));
    for (const path of copied) printLine(`promoted=${path}`);
    printLine(`promoted ${copied.length}; review and commit them in an attended session`);
  } else if (v.record) {
    const r = await record(liveContext(v));
    printLine(
      `lastRun=${r.lastRun} sources=${r.sources.map((s) => `${s.id}:${s.version}`).join(",")} rxp=${r.rxp.version}/${r.rxp.hash} specs=${r.specs.length}`,
    );
  } else if (v.research) {
    const ctx = liveContext(v);
    const targets = researchTargets(ctx);
    const results = await refreshResearch(ctx, {
      fetchOptions: liveOptions(localConfig()),
      dryRun: v["dry-run"] ?? false,
      targets,
    });
    for (const r of results) {
      const page =
        r.via.startsWith("planned") || r.via === "error"
          ? ""
          : ` cache=${join(ctx.cacheRoot, slug(r.url).host, slug(r.url).name)}`;
      printLine(
        `url=${r.url} via=${r.via} changed=${r.changed ?? "-"} files=${r.files.join(",")}${page}${r.error ? ` error=${r.error}` : ""}`,
      );
    }
    printLine(
      `pages=${results.length} changed=${results.filter((r) => r.changed).length} deferred=${targets.deferred}`,
    );
  } else if (v.check) {
    for (const line of formatCheck(checkDue(liveContext(v)))) printLine(line);
  } else {
    console.error(
      "usage: node tools/refresh.mjs --check | --record | --research [--dry-run] | --promote",
    );
    process.exitCode = 1;
  }
}
