import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";

import { RETRY_DAYS } from "../consensus.mjs";
import { byCodeUnit } from "../order.mjs";
import { cacheRecord, failureClass, LIMITS } from "../web.mjs";
import { tooltipUrl } from "./lib/tooltip.mjs";
import { readJsonl } from "./lib/wowhead.mjs";
import { pageUrl } from "./pages.mjs";
import { tooltipCache } from "./tooltips.mjs";

const DAY_MS = 86400000;
const readJson = (path, fallback) => {
  try {
    return existsSync(path) ? JSON.parse(readFileSync(path, "utf8")) : fallback;
  } catch {
    return fallback;
  }
};

const recordedFailures = (failed, urlOf, cache) =>
  failed.map(({ id, code }) => {
    const { reason, at, transient } = cacheRecord(urlOf(id), cache)?.failure ?? {};
    return { code, reason, at, transient };
  });

function byClass(failures, days) {
  const out = {
    transient: { count: 0 },
    permanent: { count: 0, from: null, to: null, nextRun: 0 },
  };
  for (const f of failures) {
    if (
      failureClass({ code: f.code, reason: f.reason ?? "", transient: f.transient }) === "transient"
    ) {
      out.transient.count += 1;
      continue;
    }
    out.permanent.count += 1;
    if (!f.at) {
      out.permanent.nextRun += 1;
      continue;
    }
    const after = new Date(Date.parse(f.at) + days * DAY_MS).toISOString();
    if (!out.permanent.from || after < out.permanent.from) out.permanent.from = after;
    if (!out.permanent.to || after > out.permanent.to) out.permanent.to = after;
  }
  return out;
}

function tooltipStale({ type, ids, tst, tfailed, root, days }) {
  if (!tst && !tfailed.length) return undefined;
  const failedIds = new Set(tfailed.map((f) => f.id));
  const hashes = tst?.hashes ?? {};
  return {
    listed: ids.length,
    neverFetched: ids.filter((id) => hashes[id] === undefined && !failedIds.has(id)).length,
    failed: byClass(
      recordedFailures(tfailed, (id) => tooltipUrl(type, id), tooltipCache(root)),
      days,
    ),
    lastFull: tst?.fullAt ?? null,
    build: tst?.build ?? null,
  };
}

function pageStale({ type, listed, seen, pfailed, pageCache, days }) {
  if (!seen && !pfailed.length) return undefined;
  const failedIds = new Set(pfailed.map((f) => f.id));
  const candidates = [...listed.values()];
  return {
    candidates: candidates.length,
    neverFetched: candidates.filter((r) => !seen?.[r.id] && !failedIds.has(r.id)).length,
    failed: byClass(
      recordedFailures(pfailed, (id) => pageUrl(type, id), pageCache),
      days,
    ),
  };
}

function typeStale(type, ctx) {
  const {
    root,
    out,
    lists,
    days,
    pageCache,
    tooltipState,
    tooltipManifest,
    pageState,
    pageManifest,
    listState,
    listManifest,
  } = ctx;
  const listed = lists[type] ?? readJsonl(join(out, "wowhead-list", `${type}.jsonl`));
  const ids = [...(listed.size ? listed : readJsonl(join(out, "db2", `${type}.jsonl`))).keys()];
  const entry = {};
  const tooltip = tooltipStale({
    type,
    ids,
    tst: tooltipState.types?.[type],
    tfailed: tooltipManifest.types?.[type]?.failed ?? [],
    root,
    days,
  });
  if (tooltip) entry.tooltip = tooltip;
  const page = pageStale({
    type,
    listed,
    seen: pageState.types?.[type]?.ids,
    pfailed: pageManifest.types?.[type]?.failed ?? [],
    pageCache,
    days,
  });
  if (page) entry.page = page;
  if (listManifest.types?.[type] || listState.types?.[type]) {
    entry.list = {
      lastComplete: listState.types?.[type]?.at ?? null,
      failedSlices: (listManifest.types?.[type]?.failed ?? []).length,
    };
  }
  return entry;
}

export function staleOf({ root, overridesDir, lists = {}, limits = LIMITS }) {
  const days = limits.failureRetryDays ?? LIMITS.failureRetryDays;
  const out = join(root, "out");
  const tooltipState = readJson(join(root, "state", "wowhead-tooltip.json"), { types: {} });
  const tooltipManifest = readJson(join(out, "wowhead-tooltip", "manifest.json"), { types: {} });
  const pageState = readJson(join(root, "state", "wowhead-page.json"), { types: {} });
  const pageManifest = readJson(join(out, "wowhead-page", "manifest.json"), { types: {} });
  const listState = readJson(join(root, "state", "wowhead-list.json"), { types: {} });
  const listManifest = readJson(join(out, "wowhead-list", "manifest.json"), { types: {} });
  const pageCache = { rawCacheRoot: join(root, "raw", "wowhead-page"), raw: true };
  const types = [
    ...new Set([
      ...Object.keys(listManifest.types ?? {}),
      ...Object.keys(tooltipState.types ?? {}),
      ...Object.keys(pageState.types ?? {}),
      ...Object.keys(lists),
    ]),
  ].sort(byCodeUnit);
  const ctx = {
    root,
    out,
    lists,
    days,
    pageCache,
    tooltipState,
    tooltipManifest,
    pageState,
    pageManifest,
    listState,
    listManifest,
  };
  const result = { types: {} };
  for (const type of types) result.types[type] = typeStale(type, ctx);
  const checked = readJson(join(overridesDir, "checked.json"), {});
  const pageFailures = Object.values(checked).flatMap((q) => Object.values(q?.failed ?? {}));
  result.consensus = { failed: byClass(pageFailures, RETRY_DAYS) };
  return result;
}

const classLine = (f) => {
  const p = f.permanent;
  const when = [
    p.from && (p.from === p.to ? `after ${p.from}` : `from ${p.from} to ${p.to}`),
    p.nextRun && `${p.nextRun} next run`,
  ]
    .filter(Boolean)
    .join(", ");
  return `failed transient=${f.transient.count} (next run) permanent=${p.count}${p.count ? ` (${when})` : ""}`;
};

export function formatStale(stale) {
  const lines = ["stale"];
  for (const [type, e] of Object.entries(stale.types)) {
    if (e.tooltip)
      lines.push(
        `  ${type} tooltip: listed=${e.tooltip.listed} never-fetched=${e.tooltip.neverFetched} ${classLine(e.tooltip.failed)} last-full=${e.tooltip.lastFull ?? "never"} build=${e.tooltip.build ?? "-"}`,
      );
    if (e.page)
      lines.push(
        `  ${type} page: candidates=${e.page.candidates} never-fetched=${e.page.neverFetched} ${classLine(e.page.failed)}`,
      );
    if (e.list)
      lines.push(
        `  ${type} list: last-complete=${e.list.lastComplete ?? "never"} failed-slices=${e.list.failedSlices}`,
      );
  }
  lines.push(`  consensus: ${classLine(stale.consensus.failed)}`);
  return lines;
}
