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

export function formatCheck({ due, stale, lines }) {
  return [`due=${due.length ? due.join(",") : "none"} stale=${stale ?? "never"}`, ...lines];
}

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

function firecrawlHost(ctx, host, memo) {
  if (!memo.has(host)) {
    const dir = join(ctx.cacheRoot, host);
    const pages = existsSync(dir) ? readdirSync(dir).filter((f) => f.endsWith(".md")) : [];
    const viaOf = (f) => /^via: (.+)$/m.exec(readFileSync(join(dir, f), "utf8"))?.[1];
    memo.set(host, pages.length > 0 && pages.every((f) => viaOf(f) === "firecrawl"));
  }
  return memo.get(host);
}

function collectDueResearchUrls(ctx, ledger) {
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
  return [...byUrl.values()];
}

function remainingDailyCredits(ctx, ledger) {
  const web = ledger.web ?? {};
  const cap = (ctx.limits ?? LIMITS).dailyCap;
  if (cap == null) return Number.POSITIVE_INFINITY;
  const used = web.day === today(ctx.now) ? (web.creditsToday ?? 0) : 0;
  return Math.max(0, cap - used);
}

export function researchTargets(ctx) {
  const ledger = readLedger(ctx.ledgerPath);
  const all = collectDueResearchUrls(ctx, ledger);
  const memo = new Map();
  const viaFirecrawl = (t) =>
    t.cache ? t.cache.via === "firecrawl" : firecrawlHost(ctx, slug(t.url).host, memo);
  const plain = all.filter((t) => !viaFirecrawl(t));
  const firecrawl = all
    .filter(viaFirecrawl)
    .sort((a, b) => (a.cache?.fetchedAt ?? "").localeCompare(b.cache?.fetchedAt ?? ""));
  const left = remainingDailyCredits(ctx, ledger);
  return {
    plain,
    rotation: firecrawl.slice(0, left),
    deferred: Math.max(0, firecrawl.length - left),
  };
}

const NO_CREDIT = new Set(["FLOOR", "DAILY_CAP", "RESEARCH_BUDGET", "CREDIT_CHECK"]);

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
