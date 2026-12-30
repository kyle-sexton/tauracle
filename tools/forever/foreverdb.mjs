import { existsSync, readFileSync, renameSync } from "node:fs";
import { join } from "node:path";

import { checkKnobs } from "../config.mjs";
import { printLine } from "../print.mjs";
import { createLimiter, writeAtomic } from "../web.mjs";
import { foreverRoot } from "./build.mjs";
import { readOptions } from "./foreverdb/cli-options.mjs";
import {
  applyRefreshedCache,
  createGet,
  Stop,
  syncChangesSeen,
  walkAllEndpoints,
  writeCollectOutputs,
} from "./foreverdb/collect-helpers.mjs";
import { mergeRecords } from "./foreverdb/merge-records.mjs";
import { readJson, sha256 } from "./lib/jsonl.mjs";

const SOURCE = "foreverdb";
const BASE = "https://api.foreverdb.net/api/v1";
const LEGACY_HOST = "foreverdb.net";
const DAY_MS = 86400000;
const USER_AGENT = "tauracle-forever-collector/1.0";
export const DEFAULTS = {
  pageSize: 100,
  perMinute: 30,
  dailyLimit: 5000,
  metaMaxAgeDays: 1,
  changesMaxAgeDays: 1,
  retryAfterSeconds: 60,
  serverRetrySeconds: 5,
  maxRetries: 5,
};

const num = (v) => {
  if (typeof v === "number") return Number.isFinite(v) ? v : undefined;
  if (typeof v === "string" && v.trim() !== "" && Number.isFinite(Number(v))) return Number(v);
  return undefined;
};
const intId = (v) => {
  const n = num(v);
  return Number.isInteger(n) ? n : undefined;
};
const pick = (row, ...keys) => {
  for (const k of keys) if (row?.[k] !== undefined && row[k] !== null) return row[k];
  return undefined;
};
const list = (v) => (Array.isArray(v) ? v : v == null ? [] : [v]);
const round2 = (v) => Math.round(v * 100) / 100;

function seenInForever(row) {
  const flag = pick(row, "seenInForever", "seen", "knownInForever", "inForever");
  if (typeof flag === "boolean") return flag;
  const label =
    typeof row?.source === "string" ? row.source : pick(row?.source, "label", "type", "kind");
  if (typeof label !== "string") return undefined;
  if (/classic|cmangos/i.test(label)) return false;
  if (/forever|seen/i.test(label)) return true;
  return undefined;
}

function faction(v) {
  if (typeof v !== "string") return undefined;
  if (/^a(lliance)?$/i.test(v)) return "A";
  if (/^h(orde)?$/i.test(v)) return "H";
  if (/^(both|any|neutral|ah)$/i.test(v)) return "AH";
  return undefined;
}

function spawn(loc) {
  const uiMapId = intId(pick(loc, "uiMapId", "mapId"));
  const x = num(loc?.x);
  const y = num(loc?.y);
  return uiMapId === undefined || x === undefined || y === undefined
    ? undefined
    : { uiMapId, x: round2(x), y: round2(y) };
}

const spawns = (locs) => {
  const out = list(locs).map(spawn).filter(Boolean);
  return out.length ? out : undefined;
};

function lootLines(lines) {
  const out = [];
  for (const line of list(lines)) {
    const itemId = intId(typeof line === "object" ? pick(line, "itemId", "id") : line);
    if (itemId === undefined) continue;
    const raw =
      typeof line === "object" ? pick(line, "chance", "dropChance", "dropRate") : undefined;
    const chance = num(typeof raw === "object" ? pick(raw, "percent", "value", "chance") : raw);
    out.push(chance === undefined ? { itemId } : { itemId, chance });
  }
  return out.length ? out : undefined;
}

function record(type, id, fields, { row = {}, used = [], hashOf = row } = {}) {
  const out = {};
  for (const [k, v] of Object.entries(fields)) if (v !== undefined) out[k] = v;
  const extra = {};
  for (const [k, v] of Object.entries(row ?? {})) if (!used.includes(k)) extra[k] = v;
  if (Object.keys(extra).length) out.extra = extra;
  return { id, type, source: SOURCE, fields: out, hash: sha256(JSON.stringify(hashOf)) };
}

function mapItem(row) {
  const id = intId(row?.id);
  if (id === undefined) return [];
  return [
    record(
      "item",
      id,
      {
        name: row.name,
        quality: num(row.quality),
        itemLevel: num(pick(row, "itemLevel", "ilvl")),
        minLevel: num(pick(row, "requiredLevel", "minLevel", "reqLevel")),
        slot: num(pick(row, "slot", "inventoryType")),
        class: num(pick(row, "class", "classId", "itemClass")),
        subclass: num(pick(row, "subclass", "subClass", "subclassId")),
        stats:
          row.stats && typeof row.stats === "object" && !Array.isArray(row.stats)
            ? row.stats
            : undefined,
        seenInForever: seenInForever(row),
      },
      {
        row,
        used: [
          "id",
          "name",
          "quality",
          "itemLevel",
          "ilvl",
          "requiredLevel",
          "minLevel",
          "reqLevel",
          "slot",
          "inventoryType",
          "class",
          "classId",
          "itemClass",
          "subclass",
          "subClass",
          "subclassId",
          "stats",
          "seenInForever",
        ],
      },
    ),
  ];
}

function mapSpell(row) {
  const id = intId(row?.id);
  if (id === undefined) return [];
  return [
    record(
      "spell",
      id,
      {
        name: row.name,
        rank: row.rank,
        school: row.school,
        level: num(pick(row, "level", "requiredLevel", "spellLevel")),
        classMask: num(row.classMask),
      },
      {
        row,
        used: ["id", "name", "rank", "school", "level", "requiredLevel", "spellLevel", "classMask"],
      },
    ),
  ];
}

function mapQuest(row) {
  const id = intId(row?.id);
  if (id === undefined) return [];
  const ends = (v) => {
    const out = [];
    for (const e of list(v)) {
      const kind = pick(e, "type", "kind");
      const eid = intId(e?.id);
      if (["npc", "object", "item"].includes(kind) && eid !== undefined)
        out.push({ kind, id: eid });
    }
    return out.length ? out : undefined;
  };
  const records = [
    record(
      "quest",
      id,
      {
        name: row.name,
        level: num(row.level),
        minLevel: num(pick(row, "minLevel", "requiredLevel", "reqLevel")),
        faction: faction(pick(row, "side", "faction")),
        seenInForever: seenInForever(row),
        starts: ends(row.starts),
        ends: ends(row.ends),
      },
      {
        row,
        used: [
          "id",
          "name",
          "level",
          "minLevel",
          "requiredLevel",
          "reqLevel",
          "side",
          "faction",
          "seenInForever",
          "starts",
          "ends",
        ],
      },
    ),
  ];
  for (const e of [...list(row.starts), ...list(row.ends)]) {
    const kind = pick(e, "type", "kind");
    const eid = intId(e?.id);
    if ((kind !== "npc" && kind !== "object") || eid === undefined) continue;
    records.push(
      record(
        kind,
        eid,
        { name: e.name ?? undefined, spawns: spawns(e.location), seenInForever: seenInForever(e) },
        { hashOf: e },
      ),
    );
  }
  return records;
}

const mapNamed = (type) => (row) => {
  const id = intId(row?.id);
  return id === undefined
    ? []
    : [record(type, id, { name: row.name }, { row, used: ["id", "name"] })];
};

function mapVendor(row) {
  const id = intId(row?.id);
  if (id === undefined) return [];
  const stock = list(pick(row, "items", "stock", "sells", "inventory"));
  const sells = [
    ...new Set(
      stock
        .map((s) => intId(typeof s === "object" ? pick(s, "itemId", "id") : s))
        .filter((v) => v !== undefined),
    ),
  ];
  return [
    record(
      "npc",
      id,
      {
        name: row.name,
        flags: ["vendor"],
        sells: sells.length ? sells : undefined,
        spawns: spawns(pick(row, "location", "locations") ?? row),
        faction: faction(pick(row, "side", "faction")),
        seenInForever: seenInForever(row),
      },
      {
        row,
        used: [
          "id",
          "name",
          "location",
          "locations",
          "mapId",
          "uiMapId",
          "x",
          "y",
          "side",
          "faction",
          "seenInForever",
        ],
      },
    ),
  ];
}

function mapDungeon(dungeon) {
  const dungeonId = intId(dungeon?.id);
  const records = [];
  for (const boss of list(dungeon?.bosses)) {
    const loot = lootLines(boss.loot);
    const encounterId = intId(pick(boss, "encounterId", "id"));
    if (encounterId !== undefined) {
      records.push(
        record(
          "encounter",
          encounterId,
          { name: boss.name, loot },
          { row: { ...boss, dungeonId }, used: ["id", "encounterId", "name", "loot"] },
        ),
      );
    }
    const npcId = intId(boss.npcId);
    if (npcId !== undefined)
      records.push(record("npc", npcId, { name: boss.name, loot }, { hashOf: boss }));
  }
  if (dungeonId !== undefined) {
    const { bosses: _bosses, trashLoot, ...rest } = dungeon;
    records.push(
      record(
        "loot",
        dungeonId,
        {
          name: dungeon.name,
          minLevel: num(dungeon.minLevel),
          level: num(dungeon.maxLevel),
          loot: lootLines(trashLoot),
        },
        { row: rest, used: ["id", "name", "minLevel", "maxLevel"] },
      ),
    );
  }
  return records;
}

const mapRecipe = (profession) => (row) => {
  const id = intId(pick(row, "spellId", "id"));
  return id === undefined
    ? []
    : [
        record(
          "recipe",
          id,
          { name: row.name },
          { row: { ...row, profession }, used: ["spellId", "id", "name"] },
        ),
      ];
};

const mapClass = (className) => (data) => {
  const talents = [
    ...list(data?.talents),
    ...list(data?.trees).flatMap((tree) =>
      list(tree?.talents).map((t) => ({ tree: tree.name, ...t })),
    ),
  ];
  return talents.flatMap((t) => {
    const id = intId(pick(t, "id", "talentId"));
    return id === undefined
      ? []
      : [
          record(
            "talent",
            id,
            { name: t.name },
            { row: { ...t, class: className }, used: ["id", "talentId", "name"] },
          ),
        ];
  });
};

const slugOf = (row) => {
  const v = pick(row, "slug", "name", "id");
  return v === undefined ? undefined : String(v).toLowerCase().replace(/\s+/g, "-");
};

const BIS_LEVELS = [10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60];
const BIS_QUERIES = ["a", "h"].flatMap((side) => [
  ...BIS_LEVELS.map((level) => ({ mode: "pve", level, side })),
  { mode: "pve", level: 60, easy: 1, side },
]);
const single = (name) => ({ name, path: `/${name}`, paging: "one", types: [], doc: name });

const ENDPOINTS = [
  { name: "items", path: "/items", paging: "list", types: ["item"], expects: "item", map: mapItem },
  {
    name: "spells",
    path: "/spells",
    paging: "list",
    types: ["spell"],
    expects: "spell",
    map: mapSpell,
  },
  {
    name: "quests",
    path: "/quests",
    paging: "list",
    types: ["quest", "npc", "object"],
    expects: "quest",
    map: mapQuest,
  },
  {
    name: "zones",
    path: "/zones",
    paging: "list",
    types: ["zone"],
    expects: "zone",
    map: mapNamed("zone"),
  },
  {
    name: "vendors",
    path: "/vendors",
    query: { full: "true" },
    paging: "list",
    types: ["npc"],
    map: mapVendor,
  },
  {
    name: "itemsets",
    path: "/itemsets",
    paging: "list",
    types: ["itemset"],
    expects: "itemset",
    map: mapNamed("itemset"),
  },
  {
    name: "dungeons",
    path: "/dungeons",
    paging: "list",
    types: ["encounter", "loot", "npc"],
    child: {
      key: (row) => intId(row?.id),
      path: (k) => `/dungeons/${k}`,
      query: { loot: "full" },
      paging: "one",
      map: () => mapDungeon,
    },
  },
  {
    name: "professions",
    path: "/professions",
    paging: "one",
    types: ["recipe"],
    child: {
      key: slugOf,
      path: (k) => `/professions/${encodeURIComponent(k)}`,
      paging: "list",
      rows: (data) => data?.recipes,
      map: mapRecipe,
    },
  },
  {
    name: "classes",
    path: "/classes",
    paging: "one",
    types: ["talent"],
    child: {
      key: slugOf,
      path: (k) => `/classes/${encodeURIComponent(k)}`,
      paging: "one",
      map: mapClass,
    },
  },
  {
    name: "gathering",
    paths: ["herbalism", "mining", "fishing"].map((s) => `/gathering/${s}`),
    paging: "one",
    types: [],
    doc: "gathering",
  },
  {
    name: "gathering-skinning",
    path: "/gathering/skinning",
    paging: "one",
    types: [],
    doc: "gathering",
    rows: (data) => data?.zones,
    child: {
      key: (zone) => intId(pick(zone, "mapId", "uiMapId", "id")),
      path: () => "/gathering/skinning",
      queries: (zone) => [{ zone }],
      paging: "one",
      doc: "gathering",
    },
  },
  ...["poisons", "disenchant", "merchants-favor", "battlegrounds", "endgame"].map(single),
  { name: "builds", path: "/builds", paging: "list", types: [], doc: "builds" },
  { name: "buffs-nerfs", path: "/buffs-nerfs", paging: "list", types: [], doc: "buffs-nerfs" },
  {
    name: "bis",
    path: "/bis",
    paging: "one",
    types: [],
    doc: "bis",
    child: {
      key: (row) =>
        typeof row?.id === "string" || typeof row?.id === "number" ? String(row.id) : undefined,
      path: (k) => `/bis/${encodeURIComponent(k)}`,
      queries: () => BIS_QUERIES,
      paging: "one",
      doc: "bis",
    },
  },
];

const REFRESH = {
  item: { path: (id) => `/items/${id}`, map: mapItem, type: "item" },
  quest: { path: (id) => `/quests/${id}`, map: mapQuest, type: "quest" },
  vendor: {
    batch: (ids) => urlOf("/vendors", { ids: ids.join(",") }),
    map: mapVendor,
    type: "npc",
  },
};

const urlOf = (path, query = {}) => {
  const q = new URLSearchParams(Object.entries(query).map(([k, v]) => [k, String(v)])).toString();
  return `${BASE}${path}${q ? `?${q}` : ""}`;
};

const requestOf = (path, query = {}) => {
  const q = Object.entries(query)
    .filter(([k]) => k !== "limit" && k !== "offset")
    .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))
    .map(([k, v]) => `${k}=${v}`)
    .join("&");
  return q ? `${path}?${q}` : path;
};

function moveLegacyCache(cacheRoot, log) {
  const host = new URL(BASE).host;
  const moves = [
    [join(cacheRoot, LEGACY_HOST), join(cacheRoot, host)],
    [join(cacheRoot, ".index", LEGACY_HOST), join(cacheRoot, ".index", host)],
  ];
  if (!existsSync(moves[0][0]) || existsSync(moves[0][1])) return;
  for (const [from, to] of moves) if (existsSync(from) && !existsSync(to)) renameSync(from, to);
  log(`moved source=${SOURCE} cache=${LEGACY_HOST} to=${host}`);
}

const rowsOf = (data, rows) => list(rows ? rows(data) : data);

function parseIds(spec) {
  if (!spec) return undefined;
  const m = /^(\d+)(?:-(\d+))?$/.exec(spec);
  if (!m) throw new Error(`--ids takes a-b or a single id, not ${spec}`);
  return { from: Number(m[1]), to: Number(m[2] ?? m[1]) };
}

function logDryRunPlan({ endpoints, state, usage, settings, log }) {
  for (const e of endpoints) {
    const child = e.child
      ? ` child=yes queriesPerChild=${e.child.queries ? e.child.queries(undefined).length : 1}`
      : "";
    log(
      `plan endpoint=${e.name} paths=${(e.paths ?? [e.path]).join(",")} paging=${e.paging}${child}`,
    );
  }
  log(
    `plan source=${SOURCE} pull=${state.pass?.complete ? "complete" : state.pass ? "resuming" : "new"} requestsToday=${usage.requests}/${settings.dailyLimit}`,
  );
}

function addCollectorRecords({ records, recs, priority, ids, typeFilter }) {
  for (const r of recs) {
    if (ids && (r.id < ids.from || r.id > ids.to)) continue;
    if (typeFilter && r.type !== typeFilter) continue;
    if (!records.has(r.type)) records.set(r.type, new Map());
    const byId = records.get(r.type);
    const prev = byId.get(r.id);
    byId.set(r.id, prev ? (priority ? mergeRecords(r, prev) : mergeRecords(prev, r)) : r);
  }
}

function keepDocEntry({ docs, doc, path, query, spec, body }) {
  if (!docs.has(doc)) docs.set(doc, new Map());
  const request = requestOf(path, query);
  const entries = docs.get(doc);
  const entry = entries.get(request) ?? { request };
  const data = body?.data;
  if (spec.paging === "list") {
    entry.rows = [...(entry.rows ?? []), ...rowsOf(data)];
    const total = num(body?.meta?.total);
    if (total !== undefined) entry.total = total;
  } else entry.data = data;
  const attribution = body?.meta?.attribution;
  if (attribution !== undefined) entry.attribution = attribution;
  const sources = pick(data, "sources") ?? body?.meta?.sources;
  if (sources !== undefined) entry.sources = sources;
  entries.set(request, entry);
}

async function resolvePassBuild({ get, state, opts, settings, now, log, saveState }) {
  const meta = await get(urlOf("/meta"), settings.metaMaxAgeDays);
  let build = meta
    ? String(pick(meta.body?.meta, "build") ?? pick(meta.body?.data, "build") ?? "") || null
    : null;
  const buildChanged = build !== null && state.pass && state.pass.build !== build;
  if (!state.pass || buildChanged || (opts.full && state.pass.complete)) {
    state.pass = { build, startedAt: now().toISOString(), complete: false };
    state.changes = { baselined: false, seen: {} };
    state.refreshed = {};
    log(
      `pull source=${SOURCE} build=${build ?? "unknown"} reason=${buildChanged ? "new-build" : opts.full ? "full" : "first"}`,
    );
  }
  build ??= state.pass.build;
  saveState();
  return build;
}

export async function collect(opts) {
  const configured = checkKnobs("foreverdb", opts.config?.foreverdb, DEFAULTS, {
    apiKey: "string",
  });
  const settings = {
    ...DEFAULTS,
    ...configured,
    ...(opts.pageSize ? { pageSize: opts.pageSize } : {}),
  };
  const {
    now = () => new Date(),
    sleep = (ms) => new Promise((r) => setTimeout(r, ms)),
    log = printLine,
  } = opts;
  const root = opts.root ?? foreverRoot;
  const outDir = join(root, "out", SOURCE);
  const statePath = join(root, "state", `${SOURCE}.json`);
  const manifestPath = join(outDir, "manifest.json");
  const key = typeof settings.apiKey === "string" ? settings.apiKey.trim() : "";

  if (!key) {
    log(`skipped source=${SOURCE} reason=no-api-key`);
    if (!opts.dryRun)
      writeAtomic(
        manifestPath,
        `${JSON.stringify({ source: SOURCE, build: null, ranAt: now().toISOString(), skipped: { reason: "no-api-key" }, types: {} }, null, 2)}\n`,
      );
    return { skipped: "no-api-key" };
  }
  const endpoints = ENDPOINTS.filter((e) => !opts.type || e.types.includes(opts.type));
  const ids = parseIds(opts.ids);
  const state = readJson(statePath, {});
  const today = now().toISOString().slice(0, 10);
  if (state.usage?.day !== today) state.usage = { day: today, requests: 0 };
  const usage = state.usage;

  if (opts.dryRun) {
    logDryRunPlan({ endpoints, state, usage, settings, log });
    return { dryRun: true };
  }

  const saveState = () => writeAtomic(statePath, `${JSON.stringify(state, null, 2)}\n`);
  moveLegacyCache(join(root, "raw", SOURCE), log);
  const run = { requests: 0, retryAfter: undefined };
  const failed = [];
  const limiter = createLimiter(
    { concurrency: 1, minIntervalMs: Math.ceil(60000 / settings.perMinute) },
    { clock: () => now().getTime(), sleep },
  );
  const auth = { "X-API-Key": key, Accept: "application/json", "User-Agent": USER_AGENT };
  const web = {
    cacheRoot: join(root, "raw", SOURCE),
    rawCacheRoot: join(root, "raw", SOURCE, ".raw"),
    ledgerPath: join(root, "state", `${SOURCE}-ledger.json`),
    now,
    limiter: () => limiter,
    plainOnly: true,
    force: true,
    retries: 0,
    plain: async (url, init) => {
      usage.requests += 1;
      run.requests += 1;
      const res = await opts.transport(url, { headers: { ...init?.headers, ...auth } });
      run.retryAfter = res.status === 429 ? res.retryAfter : undefined;
      return res;
    },
  };

  const records = new Map();
  const docs = new Map();
  const expected = {};
  const changes = { new: 0, refreshed: 0, unrefreshable: 0 };
  const ctx = {
    source: SOURCE,
    base: BASE,
    web,
    settings,
    opts,
    state,
    usage,
    run,
    failed,
    records,
    docs,
    expected,
    changes,
    ids,
    outDir,
    manifestPath,
    now,
    sleep,
    log,
    saveState,
    urlOf,
    rowsOf,
    num,
    intId,
    pick,
    refreshMap: REFRESH,
    currentTypes: [],
    add: (recs, priority = false) =>
      addCollectorRecords({ records, recs, priority, ids, typeFilter: opts.type }),
    keep: (doc, path, query, spec, body) => keepDocEntry({ docs, doc, path, query, spec, body }),
    passAge: () => (now() - new Date(state.pass.startedAt) + 1000) / DAY_MS,
  };
  ctx.get = createGet(ctx);

  let stopped;
  let build = null;
  try {
    build = await resolvePassBuild(ctx);
    const clean = await walkAllEndpoints(ctx, endpoints);
    if (clean && !opts.type && !ids && !state.pass.complete) {
      Object.assign(state.pass, { complete: true, completedAt: now().toISOString() });
      saveState();
    }
    if (state.pass.complete) await syncChangesSeen(ctx);
  } catch (error) {
    if (!(error instanceof Stop)) throw error;
    stopped = error.reason;
  }

  await applyRefreshedCache(ctx);
  const types = writeCollectOutputs({ ...ctx, build, stopped });
  return { build, requests: run.requests, stopped, changes, types };
}

export function questAnswers(outDir = join(foreverRoot, "out", SOURCE)) {
  const questPath = join(outDir, "quest.jsonl");
  if (!existsSync(questPath)) return null;
  const lines = (type) => {
    const path = join(outDir, `${type}.jsonl`);
    return existsSync(path)
      ? readFileSync(path, "utf8")
          .split("\n")
          .filter(Boolean)
          .map((l) => JSON.parse(l))
      : [];
  };
  const spots = new Map(
    ["npc", "object"].flatMap((type) =>
      lines(type).map((r) => [`${type}:${r.id}`, r.fields.spawns?.[0] ?? null]),
    ),
  );
  const quests = new Map(lines("quest").map((r) => [r.id, r.fields]));
  const items = new Map(lines("item").map((r) => [r.id, r.fields.name]));
  const end = (e) => ({
    type: e.kind,
    id: e.id,
    ...(e.kind === "item" && items.has(e.id) && { name: items.get(e.id) }),
    location: spots.get(`${e.kind}:${e.id}`) ?? null,
  });
  return (questId) => {
    const q = quests.get(Number(questId));
    if (!q) return null;
    return JSON.stringify({
      data: {
        id: Number(questId),
        knownInForever: q.seenInForever,
        starts: list(q.starts).map(end),
        ends: list(q.ends).map(end),
      },
    });
  };
}

if (import.meta.main) {
  try {
    await collect(readOptions(process.argv.slice(2)));
  } catch (error) {
    console.error(
      `failed source=${SOURCE} code=${error.code ?? "UNKNOWN"} reason="${error.message}"`,
    );
    process.exitCode = 1;
  }
}
