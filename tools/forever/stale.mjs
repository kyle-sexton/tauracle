// What the Forever collectors have left behind, for `node tools/forever.mjs --report` (section `stale`): per type and
// source, the entities never fetched, the failures by class (tools/web.mjs failureClass) with when each is tried again,
// and when the type was last fully checked; plus consensus.mjs's failed quest pages (data/overrides/checked.json).
//   tooltip  listed: ids the Wowhead list (else db2) names; never-fetched: listed ids with no tooltip read and no failure;
//            failed by class: transient ones are tried next run, permanent ones once web.mjs's failureRetryDays pass
//            after the failure its cache record holds (no record: next run); last-full: the build gate's last full
//            re-check and its build (tools/forever/tooltips.mjs).
//   page     candidates: list rows pages.mjs reads (new, updated, unconfirmed, no envChange); never-fetched and failed
//            as above.
//   list     last-complete: when the type's slices last read clean; failed-slices.
//   consensus  failed pages by class: transient next run, permanent after consensus.mjs RETRY_DAYS.
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { RETRY_DAYS } from '../consensus.mjs';
import { LIMITS, cacheRecord, failureClass } from '../web.mjs';
import { tooltipUrl } from './lib/tooltip.mjs';
import { pageUrl } from './pages.mjs';

const DAY_MS = 86400000;
const readJson = (path, fallback) => {
  try {
    return existsSync(path) ? JSON.parse(readFileSync(path, 'utf8')) : fallback;
  } catch {
    return fallback;
  }
};
const readLines = (path) =>
  existsSync(path)
    ? readFileSync(path, 'utf8')
        .split('\n')
        .filter((l) => l.trim())
        .map((l) => JSON.parse(l))
    : [];

/** { transient: { count }, permanent: { count, from, to, nextRun } } from [{ at, code, reason }] and the retry window in days. */
function byClass(failures, days) {
  const out = {
    transient: { count: 0 },
    permanent: { count: 0, from: null, to: null, nextRun: 0 },
  };
  for (const f of failures) {
    if (
      failureClass({ code: f.code, reason: f.reason ?? '', transient: f.transient }) === 'transient'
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

/**
 * The stale section. root: data/forever; overridesDir: data/overrides; lists: { <type>: Map id -> list record } the
 * caller already holds (else the list files are read); limits: web.mjs limits (failureRetryDays).
 */
export function staleOf({ root, overridesDir, lists = {}, limits = LIMITS }) {
  const days = limits.failureRetryDays ?? LIMITS.failureRetryDays;
  const out = join(root, 'out');
  const tooltipState = readJson(join(root, 'state', 'wowhead-tooltip.json'), { types: {} });
  const tooltipManifest = readJson(join(out, 'wowhead-tooltip', 'manifest.json'), { types: {} });
  const pageState = readJson(join(root, 'state', 'wowhead-page.json'), { types: {} });
  const pageManifest = readJson(join(out, 'wowhead-page', 'manifest.json'), { types: {} });
  const listState = readJson(join(root, 'state', 'wowhead-list.json'), { types: {} });
  const listManifest = readJson(join(out, 'wowhead-list', 'manifest.json'), { types: {} });
  const tooltipCache = {
    cacheRoot: join(root, 'raw', 'wowhead-tooltip'),
    rawCacheRoot: join(root, 'raw', 'wowhead-tooltip', '.raw'),
  };
  const pageCache = { rawCacheRoot: join(root, 'raw', 'wowhead-page'), raw: true };
  const types = [
    ...new Set([
      ...Object.keys(listManifest.types ?? {}),
      ...Object.keys(tooltipState.types ?? {}),
      ...Object.keys(pageState.types ?? {}),
      ...Object.keys(lists),
    ]),
  ].sort();
  const result = { types: {} };
  for (const type of types) {
    const listed =
      lists[type] ??
      new Map(readLines(join(out, 'wowhead-list', `${type}.jsonl`)).map((r) => [r.id, r]));
    const ids = listed.size
      ? [...listed.keys()]
      : readLines(join(out, 'db2', `${type}.jsonl`)).map((r) => r.id);
    const entry = {};
    const tst = tooltipState.types?.[type];
    const tfailed = tooltipManifest.types?.[type]?.failed ?? [];
    if (tst || tfailed.length) {
      const failedIds = new Set(tfailed.map((f) => f.id));
      const hashes = tst?.hashes ?? {};
      const failures = tfailed.map((f) => {
        const failure = cacheRecord(tooltipUrl(type, f.id), tooltipCache)?.failure;
        return {
          code: f.code,
          reason: failure?.reason,
          at: failure?.at,
          transient: failure?.transient,
        };
      });
      entry.tooltip = {
        listed: ids.length,
        neverFetched: ids.filter((id) => hashes[id] === undefined && !failedIds.has(id)).length,
        failed: byClass(failures, days),
        lastFull: tst?.fullAt ?? null,
        build: tst?.build ?? null,
      };
    }
    const seen = pageState.types?.[type]?.ids;
    const pfailed = pageManifest.types?.[type]?.failed ?? [];
    if (seen || pfailed.length) {
      const failedIds = new Set(pfailed.map((f) => f.id));
      const candidates = [...listed.values()];
      entry.page = {
        candidates: candidates.length,
        neverFetched: candidates.filter((r) => !seen?.[r.id] && !failedIds.has(r.id)).length,
        failed: byClass(
          pfailed.map((f) => {
            const failure = cacheRecord(pageUrl(type, f.id), pageCache)?.failure;
            return {
              code: f.code,
              reason: failure?.reason,
              at: failure?.at,
              transient: failure?.transient,
            };
          }),
          days,
        ),
      };
    }
    if (listManifest.types?.[type] || listState.types?.[type])
      entry.list = {
        lastComplete: listState.types?.[type]?.at ?? null,
        failedSlices: (listManifest.types?.[type]?.failed ?? []).length,
      };
    result.types[type] = entry;
  }
  const checked = readJson(join(overridesDir, 'checked.json'), {});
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
    .join(', ');
  return `failed transient=${f.transient.count} (next run) permanent=${p.count}${p.count ? ` (${when})` : ''}`;
};

/** The stale section as text lines. */
export function formatStale(stale) {
  const lines = ['stale'];
  for (const [type, e] of Object.entries(stale.types)) {
    if (e.tooltip)
      lines.push(
        `  ${type} tooltip: listed=${e.tooltip.listed} never-fetched=${e.tooltip.neverFetched} ${classLine(e.tooltip.failed)} last-full=${e.tooltip.lastFull ?? 'never'} build=${e.tooltip.build ?? '-'}`,
      );
    if (e.page)
      lines.push(
        `  ${type} page: candidates=${e.page.candidates} never-fetched=${e.page.neverFetched} ${classLine(e.page.failed)}`,
      );
    if (e.list)
      lines.push(
        `  ${type} list: last-complete=${e.list.lastComplete ?? 'never'} failed-slices=${e.list.failedSlices}`,
      );
  }
  lines.push(`  consensus: ${classLine(stale.consensus.failed)}`);
  return lines;
}
