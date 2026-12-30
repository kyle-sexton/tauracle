import { join } from "node:path";

import { fetchPage, rawBody, retryAfterMs, writeAtomic } from "../../web.mjs";
import { readJson, sha256 } from "../lib/jsonl.mjs";

const TRANSIENT = /^(HTTP_50[0234]|NETWORK)$/;
const VENDOR_BATCH = 100;

export class Stop extends Error {
  constructor(reason) {
    super(`stopped: ${reason}`);
    this.reason = reason;
  }
}

async function handleGetError(ctx, url, attempt, error) {
  const { settings, usage, run, failed, now, sleep, log, saveState, base, source } = ctx;
  saveState();
  if (error.code === "HTTP_429") {
    if (attempt >= settings.maxRetries) throw new Stop("rate-limited");
    const wait = retryAfterMs(run.retryAfter, now) ?? settings.retryAfterSeconds * 1000;
    log(`retry source=${source} status=429 waitMs=${wait} attempt=${attempt + 1}`);
    await sleep(wait);
    return true;
  }
  if (TRANSIENT.test(error.code ?? "") && attempt < settings.maxRetries) {
    const wait = settings.serverRetrySeconds * 1000 * 2 ** attempt;
    log(`retry source=${source} code=${error.code} waitMs=${wait} attempt=${attempt + 1}`);
    await sleep(wait);
    return true;
  }
  if (error.code === "HTTP_402") {
    usage.requests = Math.max(usage.requests, settings.dailyLimit);
    saveState();
    throw new Stop("quota-exhausted");
  }
  if (error.code === "HTTP_401" || error.code === "HTTP_403")
    throw new Stop(error.code.toLowerCase().replace("_", "-"));
  if (!error.code) throw error;
  failed.push({ id: url.slice(base.length), code: error.code, types: ctx.currentTypes });
  log(`failed source=${source} path=${url.slice(base.length)} code=${error.code}`);
  return false;
}

async function readCachedPage(web, url, maxAgeDays) {
  try {
    const page = await fetchPage(url, { ...web, maxAgeDays, cacheOnly: true });
    return { body: JSON.parse(rawBody(page.text)), via: page.via };
  } catch (error) {
    if (error.code !== "CACHE_MISS") throw error;
    return null;
  }
}

async function fetchLivePage(ctx, url, maxAgeDays) {
  const { web, settings, usage, run, opts, saveState } = ctx;
  for (let attempt = 0; ; attempt += 1) {
    if (usage.requests >= settings.dailyLimit) throw new Stop("daily-limit");
    if (opts.max !== undefined && run.requests >= opts.max) throw new Stop("max");
    try {
      const page = await fetchPage(url, { ...web, maxAgeDays });
      saveState();
      return { body: JSON.parse(rawBody(page.text)), via: page.via };
    } catch (error) {
      if (!(await handleGetError(ctx, url, attempt, error))) return null;
    }
  }
}

export function createGet(ctx) {
  return async (url, maxAgeDays) =>
    (await readCachedPage(ctx.web, url, maxAgeDays)) ?? (await fetchLivePage(ctx, url, maxAgeDays));
}

function isLastPage({ spec, page, pageTotal, offset, pageSize, body }) {
  if (spec.paging !== "list" || !page.length) return true;
  if (pageTotal === undefined) return body?.meta?.next === null || page.length < pageSize;
  return offset + page.length >= pageTotal;
}

const formatVia = (via) =>
  Object.entries(via)
    .map(([k, v]) => `${k}:${v}`)
    .join(",") || "none";

async function walkSinglePage(ctx, req, walkState, offset) {
  const { get, keep, settings, urlOf, rowsOf, num } = ctx;
  const { path, spec, maxAgeDays, onRows, baseQuery = spec.query } = req;
  const query =
    spec.paging === "list" ? { ...baseQuery, limit: settings.pageSize, offset } : baseQuery;
  const answer = await get(urlOf(path, query), maxAgeDays);
  if (!answer) return "failed";
  walkState.via[answer.via] = (walkState.via[answer.via] ?? 0) + 1;
  const page = rowsOf(answer.body?.data, spec.rows);
  const pageTotal = num(answer.body?.meta?.total);
  walkState.total = spec.paging === "list" ? pageTotal : page.length;
  walkState.done += page.length;
  if (spec.doc) keep(spec.doc, path, baseQuery, spec, answer.body);
  if (!((await onRows(page)) ?? true)) return "stopped";
  return isLastPage({
    spec,
    page,
    pageTotal,
    offset,
    pageSize: settings.pageSize,
    body: answer.body,
  })
    ? "last"
    : "more";
}

async function walkEndpoint(ctx, req) {
  const { settings, log, failed } = ctx;
  const walkState = { via: {}, done: 0, total: undefined, reported: 0 };
  const progress = () =>
    log(
      `progress ${req.label} done=${walkState.done}/${walkState.total ?? walkState.done} via=${formatVia(walkState.via)} failed=${failed.length}`,
    );
  for (let offset = 0; ; offset += settings.pageSize) {
    const status = await walkSinglePage(ctx, req, walkState, offset);
    if (status === "failed") return { total: walkState.total, ok: false };
    if (status === "stopped") return { total: walkState.total, ok: true };
    if (walkState.done - walkState.reported >= 500) {
      walkState.reported = walkState.done;
      progress();
    }
    if (status === "last") break;
  }
  if (walkState.done !== walkState.reported || walkState.done === 0) progress();
  return { total: walkState.total ?? walkState.done, ok: true };
}

async function walkEndpointChildren(ctx, e, label, children) {
  const { ids, add, passAge } = ctx;
  let clean = true;
  for (const k of children) {
    if (ids && typeof k === "number" && (k < ids.from || k > ids.to)) continue;
    const map = e.child.map?.(k);
    for (const query of e.child.queries ? e.child.queries(k) : [e.child.query]) {
      const child = await walkEndpoint(ctx, {
        label,
        path: e.child.path(k),
        spec: e.child,
        maxAgeDays: passAge(),
        onRows: async (rows) => {
          if (map) add(rows.flatMap((row) => map(row)));
        },
        baseQuery: query,
      });
      if (!child.ok) clean = false;
    }
  }
  return clean;
}

export async function walkAllEndpoints(ctx, endpoints) {
  const { add, passAge, expected } = ctx;
  let clean = true;
  for (const e of endpoints) {
    const label = e.types[0] ?? e.name;
    ctx.currentTypes = e.types;
    for (const path of e.paths ?? [e.path]) {
      const children = [];
      const result = await walkEndpoint(ctx, {
        label,
        path,
        spec: e,
        maxAgeDays: passAge(),
        onRows: async (rows) => {
          if (e.map) add(rows.flatMap((row) => e.map(row)));
          if (e.child) children.push(...rows.map(e.child.key).filter((k) => k !== undefined));
        },
      });
      if (!result.ok) clean = false;
      if (e.expects) expected[e.expects] = result.total;
      if (children.length && !(await walkEndpointChildren(ctx, e, label, children))) clean = false;
    }
  }
  return clean;
}

function collectPendingChanges(ctx, fresh, seen) {
  const { changes, opts, refreshMap, pick, intId } = ctx;
  const pending = [];
  for (const [fp, entry] of fresh) {
    changes.new += 1;
    const kind = pick(entry, "kind", "type");
    const target = refreshMap[kind];
    const id = intId(pick(entry, "id", "entityId", `${kind}Id`));
    if (!target || id === undefined) {
      changes.unrefreshable += 1;
      seen[fp] = true;
      continue;
    }
    if (opts.type && target.type !== opts.type) continue;
    pending.push({ fp, kind, id, target });
  }
  return pending;
}

async function refreshChangeGroup(ctx, url, group, seen) {
  const { get, state, changes, saveState } = ctx;
  ctx.currentTypes = [group[0].target.type];
  if (!(await get(url, 0))) return;
  for (const keyOf of new Set(group.map((p) => `${p.kind}:${p.id}`))) {
    state.refreshed[keyOf] = url;
    changes.refreshed += 1;
  }
  for (const p of group) seen[p.fp] = true;
  saveState();
}

export async function syncChangesSeen(ctx) {
  const { state, settings, saveState, urlOf } = ctx;
  ctx.currentTypes = [];
  const { seen } = state.changes;
  const fresh = new Map();
  await walkEndpoint(ctx, {
    label: "changes",
    path: "/changes-seen",
    spec: { paging: "list" },
    maxAgeDays: settings.changesMaxAgeDays,
    onRows: async (rows) => {
      let known = rows.length > 0;
      for (const entry of rows) {
        const fp = sha256(JSON.stringify(entry));
        if (seen[fp]) continue;
        known = false;
        if (!fresh.has(fp)) fresh.set(fp, entry);
      }
      return !known;
    },
  });
  if (!state.changes.baselined) {
    for (const fp of fresh.keys()) seen[fp] = true;
    state.changes.baselined = true;
    saveState();
    return;
  }
  const pending = collectPendingChanges(ctx, fresh, seen);
  const singles = pending.filter((p) => !p.target.batch);
  for (const group of Map.groupBy(singles, (p) => `${p.kind}:${p.id}`).values())
    await refreshChangeGroup(ctx, urlOf(group[0].target.path(group[0].id)), group, seen);
  const batched = pending.filter((p) => p.target.batch);
  for (const group of Map.groupBy(batched, (p) => p.kind).values()) {
    const batchIds = [...new Set(group.map((p) => p.id))].sort((a, b) => a - b);
    for (let i = 0; i < batchIds.length; i += VENDOR_BATCH) {
      const slice = new Set(batchIds.slice(i, i + VENDOR_BATCH));
      await refreshChangeGroup(
        ctx,
        group[0].target.batch([...slice]),
        group.filter((p) => slice.has(p.id)),
        seen,
      );
    }
  }
}

export async function applyRefreshedCache(ctx) {
  const { state, web, add, rowsOf, refreshMap } = ctx;
  const refreshedUrls = new Map(
    Object.entries(state.refreshed ?? {}).map(([refreshKey, url]) => [
      url,
      refreshKey.split(":")[0],
    ]),
  );
  for (const [url, kind] of refreshedUrls) {
    const cached = await fetchPage(url, {
      ...web,
      maxAgeDays: Number.POSITIVE_INFINITY,
      cacheOnly: true,
    }).catch(() => null);
    if (cached)
      add(
        rowsOf(JSON.parse(rawBody(cached.text)).data).flatMap((row) => refreshMap[kind].map(row)),
        true,
      );
  }
}

export function writeCollectOutputs(ctx) {
  const {
    source,
    outDir,
    manifestPath,
    records,
    docs,
    expected,
    failed,
    build,
    state,
    stopped,
    usage,
    settings,
    now,
    saveState,
    log,
    run,
    changes,
  } = ctx;
  const manifest = readJson(manifestPath, {});
  const types = manifest.skipped ? {} : { ...manifest.types };
  for (const [type, byId] of [...records].sort(([a], [b]) => a.localeCompare(b))) {
    const lines = [...byId.values()].sort((a, b) => a.id - b.id).map((r) => JSON.stringify(r));
    const text = lines.length ? `${lines.join("\n")}\n` : "";
    writeAtomic(join(outDir, `${type}.jsonl`), text);
    const exp = expected[type] ?? null;
    types[type] = {
      expected: exp,
      collected: lines.length,
      missing: [],
      missingCount: exp === null ? 0 : Math.max(0, exp - lines.length),
      failed: failed
        .filter((f) => f.types.includes(type))
        .slice(0, 1000)
        .map(({ id, code }) => ({ id, code })),
      hash: sha256(text),
    };
  }
  const docStats = manifest.skipped ? {} : { ...manifest.docs };
  for (const [doc, entries] of [...docs].sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))) {
    const sorted = [...entries.values()].sort((a, b) =>
      a.request < b.request ? -1 : a.request > b.request ? 1 : 0,
    );
    const text = `${JSON.stringify({ source, build, entries: sorted })}\n`;
    writeAtomic(join(outDir, `${doc}.json`), text);
    docStats[doc] = { entries: sorted.length, hash: sha256(text) };
  }
  writeAtomic(
    manifestPath,
    `${JSON.stringify({ source, build, ranAt: now().toISOString(), complete: Boolean(state.pass?.complete) && !stopped, stopped: stopped ?? null, requestsToday: usage.requests, dailyLimit: settings.dailyLimit, types, docs: docStats }, null, 2)}\n`,
  );
  saveState();
  if (stopped)
    log(
      `stopped source=${source} reason=${stopped} requestsToday=${usage.requests}/${settings.dailyLimit}`,
    );
  const counts = [...records]
    .sort(([a], [b]) => a.localeCompare(b))
    .map(([t, m]) => `${t}:${m.size}`)
    .join(",");
  log(
    `done source=${source} build=${build ?? "unknown"} requests=${run.requests} requestsToday=${usage.requests}/${settings.dailyLimit} types=${counts || "none"} changes=new:${changes.new},refreshed:${changes.refreshed},unrefreshable:${changes.unrefreshable} failed=${failed.length} stopped=${stopped ?? "none"}`,
  );
  return types;
}
