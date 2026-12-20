// ForeverDB collector (https://foreverdb.net/developers): pages every documented data endpoint of
// https://api.foreverdb.net/api/v1 through tools/web.mjs into the Forever store (.work contract, Phase 31b):
//
//   <root>/raw/foreverdb/       web.mjs cache of each answer (URL and body only; the key travels in a header)
//   <root>/state/foreverdb.json requests used per UTC day, the current pull, changes-seen entries handled
//   <root>/out/foreverdb/       <type>.jsonl and manifest.json
// <root> is data/forever unless --out names another. Usage:
//   node tools/forever/foreverdb.mjs [--type <t>] [--ids a-b] [--dry-run] [--max <n>] [--config <path>] [--out <dir>] [--full]
// Settings (tauracle.config.json `foreverdb`): apiKey (none: one `skipped` line, exit 0) and the DEFAULTS knobs below.
// The data is GPL-3.0; on the free tier, wherever it is shown, credit ForeverDB.net with a visible link to https://foreverdb.net.
//
// A pull walks every endpoint once per client build: pages fetched since the pull started are read from the cache, so a
// run stopped by the daily limit resumes where it stopped. Once a pull is complete, later runs read it from the cache and
// fetch only /meta (build check) and /changes-seen, refreshing the item, quest and vendor records named by entries not
// handled before; npc and trainer entries have no endpoint and are counted as unrefreshable. --full starts a new pull
// once the current one is complete. ETags are used when the API sends them (web.mjs sends If-None-Match on refetch).
//
// The docs show only the envelope ({data, meta}; meta: build, total, next page), paths and query names. Row field
// names below are UNVERIFIED and read defensively: a field the answer lacks is left out.
import { createHash, randomBytes } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { checkKnobs, repoRoot } from '../config.mjs';
import { createLimiter, fetchPage, liveOptions, rawBody } from '../web.mjs';

const SOURCE = 'foreverdb';
/** The API host: calls to foreverdb.net itself pass a bot check that can block scripts. */
const BASE = 'https://api.foreverdb.net/api/v1';
const LEGACY_HOST = 'foreverdb.net';
const DAY_MS = 86400000;
const USER_AGENT = 'tauracle-forever-collector/1.0';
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
/** Server and network failures a later try can pass: retried after serverRetrySeconds, doubling each time. */
const TRANSIENT = /^(HTTP_50[0234]|NETWORK)$/;

const sha256 = (text) => createHash('sha256').update(text).digest('hex');

const num = (v) => {
  if (typeof v === 'number') return Number.isFinite(v) ? v : undefined;
  if (typeof v === 'string' && v.trim() !== '' && Number.isFinite(Number(v))) return Number(v);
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

/** true for "seen in WoW Forever", false for "Classic data", from a boolean field or a source label. */
function seenInForever(row) {
  const flag = pick(row, 'seenInForever', 'seen', 'knownInForever', 'inForever');
  if (typeof flag === 'boolean') return flag;
  const label =
    typeof row?.source === 'string' ? row.source : pick(row?.source, 'label', 'type', 'kind');
  if (typeof label !== 'string') return undefined;
  if (/classic|cmangos/i.test(label)) return false;
  if (/forever|seen/i.test(label)) return true;
  return undefined;
}

function faction(v) {
  if (typeof v !== 'string') return undefined;
  if (/^a(lliance)?$/i.test(v)) return 'A';
  if (/^h(orde)?$/i.test(v)) return 'H';
  if (/^(both|any|neutral|ah)$/i.test(v)) return 'AH';
  return undefined;
}

function spawn(loc) {
  const uiMapId = intId(pick(loc, 'uiMapId', 'mapId'));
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
    const itemId = intId(typeof line === 'object' ? pick(line, 'itemId', 'id') : line);
    if (itemId === undefined) continue;
    const raw =
      typeof line === 'object' ? pick(line, 'chance', 'dropChance', 'dropRate') : undefined;
    const chance = num(typeof raw === 'object' ? pick(raw, 'percent', 'value', 'chance') : raw);
    out.push(chance === undefined ? { itemId } : { itemId, chance });
  }
  return out.length ? out : undefined;
}

/** A contract record; keys of `row` not in `used` go to fields.extra, undefined fields are left out; the hash is of `hashOf`. */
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
      'item',
      id,
      {
        name: row.name,
        quality: num(row.quality),
        itemLevel: num(pick(row, 'itemLevel', 'ilvl')),
        minLevel: num(pick(row, 'requiredLevel', 'minLevel', 'reqLevel')),
        slot: num(pick(row, 'slot', 'inventoryType')),
        class: num(pick(row, 'class', 'classId', 'itemClass')),
        subclass: num(pick(row, 'subclass', 'subClass', 'subclassId')),
        stats:
          row.stats && typeof row.stats === 'object' && !Array.isArray(row.stats)
            ? row.stats
            : undefined,
        seenInForever: seenInForever(row),
      },
      {
        row,
        used: [
          'id',
          'name',
          'quality',
          'itemLevel',
          'ilvl',
          'requiredLevel',
          'minLevel',
          'reqLevel',
          'slot',
          'inventoryType',
          'class',
          'classId',
          'itemClass',
          'subclass',
          'subClass',
          'subclassId',
          'stats',
          'seenInForever',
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
      'spell',
      id,
      {
        name: row.name,
        rank: row.rank,
        school: row.school,
        level: num(pick(row, 'level', 'requiredLevel', 'spellLevel')),
        classMask: num(row.classMask),
      },
      {
        row,
        used: ['id', 'name', 'rank', 'school', 'level', 'requiredLevel', 'spellLevel', 'classMask'],
      },
    ),
  ];
}

/** The quest, plus an npc or object record for each start or end that names one (with its spot when known). */
function mapQuest(row) {
  const id = intId(row?.id);
  if (id === undefined) return [];
  const ends = (v) => {
    const out = [];
    for (const e of list(v)) {
      const kind = pick(e, 'type', 'kind');
      const eid = intId(e?.id);
      if (['npc', 'object', 'item'].includes(kind) && eid !== undefined)
        out.push({ kind, id: eid });
    }
    return out.length ? out : undefined;
  };
  const records = [
    record(
      'quest',
      id,
      {
        name: row.name,
        level: num(row.level),
        minLevel: num(pick(row, 'minLevel', 'requiredLevel', 'reqLevel')),
        faction: faction(pick(row, 'side', 'faction')),
        seenInForever: seenInForever(row),
        starts: ends(row.starts),
        ends: ends(row.ends),
      },
      {
        row,
        used: [
          'id',
          'name',
          'level',
          'minLevel',
          'requiredLevel',
          'reqLevel',
          'side',
          'faction',
          'seenInForever',
          'starts',
          'ends',
        ],
      },
    ),
  ];
  for (const e of [...list(row.starts), ...list(row.ends)]) {
    const kind = pick(e, 'type', 'kind');
    const eid = intId(e?.id);
    if ((kind !== 'npc' && kind !== 'object') || eid === undefined) continue;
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

function mapZone(row) {
  const id = intId(row?.id);
  return id === undefined
    ? []
    : [record('zone', id, { name: row.name }, { row, used: ['id', 'name'] })];
}

function mapVendor(row) {
  const id = intId(row?.id);
  if (id === undefined) return [];
  const stock = list(pick(row, 'items', 'stock', 'sells', 'inventory'));
  const sells = [
    ...new Set(
      stock
        .map((s) => intId(typeof s === 'object' ? pick(s, 'itemId', 'id') : s))
        .filter((v) => v !== undefined),
    ),
  ];
  return [
    record(
      'npc',
      id,
      {
        name: row.name,
        flags: ['vendor'],
        sells: sells.length ? sells : undefined,
        spawns: spawns(pick(row, 'location', 'locations') ?? row),
        faction: faction(pick(row, 'side', 'faction')),
        seenInForever: seenInForever(row),
      },
      {
        row,
        used: [
          'id',
          'name',
          'location',
          'locations',
          'mapId',
          'uiMapId',
          'x',
          'y',
          'side',
          'faction',
          'seenInForever',
        ],
      },
    ),
  ];
}

function mapItemset(row) {
  const id = intId(row?.id);
  return id === undefined
    ? []
    : [record('itemset', id, { name: row.name }, { row, used: ['id', 'name'] })];
}

/** Each boss as an encounter (and its npc when the answer names one), the trash loot as the dungeon's loot record. */
function mapDungeon(dungeon) {
  const dungeonId = intId(dungeon?.id);
  const records = [];
  for (const boss of list(dungeon?.bosses)) {
    const loot = lootLines(boss.loot);
    const encounterId = intId(pick(boss, 'encounterId', 'id'));
    if (encounterId !== undefined) {
      records.push(
        record(
          'encounter',
          encounterId,
          { name: boss.name, loot },
          { row: { ...boss, dungeonId }, used: ['id', 'encounterId', 'name', 'loot'] },
        ),
      );
    }
    const npcId = intId(boss.npcId);
    if (npcId !== undefined)
      records.push(record('npc', npcId, { name: boss.name, loot }, { hashOf: boss }));
  }
  if (dungeonId !== undefined) {
    const { bosses: _bosses, trashLoot, ...rest } = dungeon;
    records.push(
      record(
        'loot',
        dungeonId,
        {
          name: dungeon.name,
          minLevel: num(dungeon.minLevel),
          level: num(dungeon.maxLevel),
          loot: lootLines(trashLoot),
        },
        { row: rest, used: ['id', 'name', 'minLevel', 'maxLevel'] },
      ),
    );
  }
  return records;
}

const mapRecipe = (profession) => (row) => {
  const id = intId(pick(row, 'spellId', 'id'));
  return id === undefined
    ? []
    : [
        record(
          'recipe',
          id,
          { name: row.name },
          { row: { ...row, profession }, used: ['spellId', 'id', 'name'] },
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
    const id = intId(pick(t, 'id', 'talentId'));
    return id === undefined
      ? []
      : [
          record(
            'talent',
            id,
            { name: t.name },
            { row: { ...t, class: className }, used: ['id', 'talentId', 'name'] },
          ),
        ];
  });
};

const slugOf = (row) => {
  const v = pick(row, 'slug', 'name', 'id');
  return v === undefined ? undefined : String(v).toLowerCase().replace(/\s+/g, '-');
};

const BIS_LEVELS = [10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60];
/** Each spec's bis answers: pve for both sides at every BIS_LEVELS level, and at 60 with easy=1 (24 a spec). */
const BIS_QUERIES = ['a', 'h'].flatMap((side) => [
  ...BIS_LEVELS.map((level) => ({ mode: 'pve', level, side })),
  { mode: 'pve', level: 60, easy: 1, side },
]);
const single = (name) => ({ name, path: `/${name}`, paging: 'one', types: [], doc: name });

/**
 * Every endpoint the collector reads. paging 'list' pages by limit/offset, 'one' is a single answer. A `child` is read
 * for each row key of its parent's answer, once per query of its queries(key) (default: its query), its map(key) giving
 * the row mapper. `rows` picks the paged array out of `data`; `expects` is the contract type whose expected count is
 * the list total; `doc` names the out/<doc>.json the answers are kept in, whole: answers with no per-entity integer id,
 * which normalize.mjs (it reads every <type>.jsonl) cannot take. Vendors come with their full stock from the paged
 * list (full=true); changed vendors are refreshed together, VENDOR_BATCH to a request (/vendors?ids=).
 */
export const ENDPOINTS = [
  { name: 'items', path: '/items', paging: 'list', types: ['item'], expects: 'item', map: mapItem },
  {
    name: 'spells',
    path: '/spells',
    paging: 'list',
    types: ['spell'],
    expects: 'spell',
    map: mapSpell,
  },
  {
    name: 'quests',
    path: '/quests',
    paging: 'list',
    types: ['quest', 'npc', 'object'],
    expects: 'quest',
    map: mapQuest,
  },
  { name: 'zones', path: '/zones', paging: 'list', types: ['zone'], expects: 'zone', map: mapZone },
  {
    name: 'vendors',
    path: '/vendors',
    query: { full: 'true' },
    paging: 'list',
    types: ['npc'],
    map: mapVendor,
  },
  {
    name: 'itemsets',
    path: '/itemsets',
    paging: 'list',
    types: ['itemset'],
    expects: 'itemset',
    map: mapItemset,
  },
  {
    name: 'dungeons',
    path: '/dungeons',
    paging: 'list',
    types: ['encounter', 'loot', 'npc'],
    child: {
      key: (row) => intId(row?.id),
      path: (k) => `/dungeons/${k}`,
      query: { loot: 'full' },
      paging: 'one',
      map: () => mapDungeon,
    },
  },
  {
    name: 'professions',
    path: '/professions',
    paging: 'one',
    types: ['recipe'],
    child: {
      key: slugOf,
      path: (k) => `/professions/${encodeURIComponent(k)}`,
      paging: 'list',
      rows: (data) => data?.recipes,
      map: mapRecipe,
    },
  },
  {
    name: 'classes',
    path: '/classes',
    paging: 'one',
    types: ['talent'],
    child: {
      key: slugOf,
      path: (k) => `/classes/${encodeURIComponent(k)}`,
      paging: 'one',
      map: mapClass,
    },
  },
  {
    name: 'gathering',
    paths: ['herbalism', 'mining', 'fishing'].map((s) => `/gathering/${s}`),
    paging: 'one',
    types: [],
    doc: 'gathering',
  },
  {
    name: 'gathering-skinning',
    path: '/gathering/skinning',
    paging: 'one',
    types: [],
    doc: 'gathering',
    rows: (data) => data?.zones,
    child: {
      key: (zone) => intId(pick(zone, 'mapId', 'uiMapId', 'id')),
      path: () => '/gathering/skinning',
      queries: (zone) => [{ zone }],
      paging: 'one',
      doc: 'gathering',
    },
  },
  ...['poisons', 'disenchant', 'merchants-favor', 'battlegrounds', 'endgame'].map(single),
  { name: 'builds', path: '/builds', paging: 'list', types: [], doc: 'builds' },
  { name: 'buffs-nerfs', path: '/buffs-nerfs', paging: 'list', types: [], doc: 'buffs-nerfs' },
  {
    name: 'bis',
    path: '/bis',
    paging: 'one',
    types: [],
    doc: 'bis',
    child: {
      key: (row) =>
        typeof row?.id === 'string' || typeof row?.id === 'number' ? String(row.id) : undefined,
      path: (k) => `/bis/${encodeURIComponent(k)}`,
      queries: () => BIS_QUERIES,
      paging: 'one',
      doc: 'bis',
    },
  },
];
const VENDOR_BATCH = 100;

/** changes-seen kinds with a detail endpoint; npc and trainer have none. */
const REFRESH = {
  item: { path: (id) => `/items/${id}`, map: mapItem, type: 'item' },
  quest: { path: (id) => `/quests/${id}`, map: mapQuest, type: 'quest' },
  vendor: {
    batch: (ids) => urlOf('/vendors', { ids: ids.join(',') }),
    map: mapVendor,
    type: 'npc',
  },
};

const urlOf = (path, query = {}) => {
  const q = new URLSearchParams(Object.entries(query).map(([k, v]) => [k, String(v)])).toString();
  return `${BASE}${path}${q ? `?${q}` : ''}`;
};

/** A doc entry's request: the path and its query keys sorted, without limit and offset. */
const requestOf = (path, query = {}) => {
  const q = Object.entries(query)
    .filter(([k]) => k !== 'limit' && k !== 'offset')
    .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))
    .map(([k, v]) => `${k}=${v}`)
    .join('&');
  return q ? `${path}?${q}` : path;
};

/** Moves a cache an older collector wrote under foreverdb.net to the current host, unless the current one exists. */
function moveLegacyCache(cacheRoot, log) {
  const host = new URL(BASE).host;
  const moves = [
    [join(cacheRoot, LEGACY_HOST), join(cacheRoot, host)],
    [join(cacheRoot, '.index', LEGACY_HOST), join(cacheRoot, '.index', host)],
  ];
  if (!existsSync(moves[0][0]) || existsSync(moves[0][1])) return;
  for (const [from, to] of moves) if (existsSync(from) && !existsSync(to)) renameSync(from, to);
  log(`moved source=${SOURCE} cache=${LEGACY_HOST} to=${host}`);
}

function rowsOf(data, rows) {
  if (rows) return list(rows(data));
  return Array.isArray(data) ? data : data == null ? [] : [data];
}

function writeAtomic(path, text) {
  mkdirSync(dirname(path), { recursive: true });
  const tmp = `${path}.${process.pid}.${randomBytes(4).toString('hex')}.tmp`;
  writeFileSync(tmp, text);
  renameSync(tmp, path);
}

const readJson = (path, fallback) =>
  existsSync(path) ? JSON.parse(readFileSync(path, 'utf8')) : fallback;

class Stop extends Error {
  constructor(reason) {
    super(`stopped: ${reason}`);
    this.reason = reason;
  }
}

function retryAfterMs(value, now) {
  if (value == null) return undefined;
  const s = String(value).trim();
  if (/^\d+$/.test(s)) return Number(s) * 1000;
  const at = Date.parse(s);
  return Number.isNaN(at) ? undefined : Math.max(0, at - now.getTime());
}

/** Merges b into a: scalars keep a's value, arrays are unioned, extra is merged key by key. */
function merge(a, b) {
  const fields = { ...a.fields };
  for (const [k, v] of Object.entries(b.fields)) {
    if (fields[k] === undefined) fields[k] = v;
    else if (Array.isArray(fields[k]) && Array.isArray(v)) {
      const seen = new Set(fields[k].map((x) => JSON.stringify(x)));
      fields[k] = [...fields[k], ...v.filter((x) => !seen.has(JSON.stringify(x)))];
    } else if (k === 'extra') fields.extra = { ...v, ...fields.extra };
  }
  const hash = a.hash === b.hash ? a.hash : sha256([a.hash, b.hash].sort().join('\n'));
  return { ...a, fields, hash };
}

function parseIds(spec) {
  if (!spec) return undefined;
  const m = /^(\d+)(?:-(\d+))?$/.exec(spec);
  if (!m) throw new Error(`--ids takes a-b or a single id, not ${spec}`);
  return { from: Number(m[1]), to: Number(m[2] ?? m[1]) };
}

/**
 * Runs the collector. opts: root (the forever store), config ({ foreverdb }), transport ((url, { headers }) ->
 * { status, text, etag, lastModified, retryAfter? }), now, sleep, log, pageSize, type, ids ('a-b'), dryRun, max, full.
 * Resolves { skipped } without a key, else { build, requests, stopped?, changes, types }.
 */
export async function collect(opts) {
  const configured = checkKnobs('foreverdb', opts.config?.foreverdb, DEFAULTS, {
    apiKey: 'string',
  });
  const settings = {
    ...DEFAULTS,
    ...configured,
    ...(opts.pageSize ? { pageSize: opts.pageSize } : {}),
  };
  const {
    now = () => new Date(),
    sleep = (ms) => new Promise((r) => setTimeout(r, ms)),
    log = console.log,
  } = opts;
  const root = opts.root ?? join(repoRoot, 'data', 'forever');
  const outDir = join(root, 'out', SOURCE);
  const statePath = join(root, 'state', `${SOURCE}.json`);
  const manifestPath = join(outDir, 'manifest.json');
  const key = typeof settings.apiKey === 'string' ? settings.apiKey.trim() : '';

  if (!key) {
    log(`skipped source=${SOURCE} reason=no-api-key`);
    if (!opts.dryRun)
      writeAtomic(
        manifestPath,
        `${JSON.stringify({ source: SOURCE, build: null, ranAt: now().toISOString(), skipped: { reason: 'no-api-key' }, types: {} }, null, 2)}\n`,
      );
    return { skipped: 'no-api-key' };
  }
  const endpoints = ENDPOINTS.filter((e) => !opts.type || e.types.includes(opts.type));
  const ids = parseIds(opts.ids);
  const state = readJson(statePath, {});
  const today = now().toISOString().slice(0, 10);
  if (state.usage?.day !== today) state.usage = { day: today, requests: 0 };
  const usage = state.usage;

  if (opts.dryRun) {
    for (const e of endpoints) {
      const child = e.child
        ? ` child=yes queriesPerChild=${e.child.queries ? e.child.queries(undefined).length : 1}`
        : '';
      log(
        `plan endpoint=${e.name} paths=${(e.paths ?? [e.path]).join(',')} paging=${e.paging}${child}`,
      );
    }
    log(
      `plan source=${SOURCE} pull=${state.pass?.complete ? 'complete' : state.pass ? 'resuming' : 'new'} requestsToday=${usage.requests}/${settings.dailyLimit}`,
    );
    return { dryRun: true };
  }

  const saveState = () => writeAtomic(statePath, `${JSON.stringify(state, null, 2)}\n`);
  moveLegacyCache(join(root, 'raw', SOURCE), log);
  const run = { requests: 0, retryAfter: undefined };
  const failed = [];
  const limiter = createLimiter(
    { concurrency: 1, minIntervalMs: Math.ceil(60000 / settings.perMinute) },
    { clock: () => now().getTime(), sleep },
  );
  const auth = { 'X-API-Key': key, Accept: 'application/json', 'User-Agent': USER_AGENT };
  const web = {
    cacheRoot: join(root, 'raw', SOURCE),
    rawCacheRoot: join(root, 'raw', SOURCE, '.raw'),
    ledgerPath: join(root, 'state', `${SOURCE}-ledger.json`),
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

  /** The parsed answer of url ({ body, via }), null when it failed; throws Stop at a limit. */
  const get = async (url, maxAgeDays) => {
    try {
      const page = await fetchPage(url, { ...web, maxAgeDays, cacheOnly: true });
      return { body: JSON.parse(rawBody(page.text)), via: page.via };
    } catch (error) {
      if (error.code !== 'CACHE_MISS') throw error;
    }
    for (let attempt = 0; ; attempt += 1) {
      if (usage.requests >= settings.dailyLimit) throw new Stop('daily-limit');
      if (opts.max !== undefined && run.requests >= opts.max) throw new Stop('max');
      try {
        const page = await fetchPage(url, { ...web, maxAgeDays });
        saveState();
        return { body: JSON.parse(rawBody(page.text)), via: page.via };
      } catch (error) {
        saveState();
        if (error.code === 'HTTP_429') {
          if (attempt >= settings.maxRetries) throw new Stop('rate-limited');
          const wait = retryAfterMs(run.retryAfter, now()) ?? settings.retryAfterSeconds * 1000;
          log(`retry source=${SOURCE} status=429 waitMs=${wait} attempt=${attempt + 1}`);
          await sleep(wait);
          continue;
        }
        if (TRANSIENT.test(error.code ?? '')) {
          if (attempt < settings.maxRetries) {
            const wait = settings.serverRetrySeconds * 1000 * 2 ** attempt;
            log(`retry source=${SOURCE} code=${error.code} waitMs=${wait} attempt=${attempt + 1}`);
            await sleep(wait);
            continue;
          }
        }
        if (error.code === 'HTTP_402') {
          usage.requests = Math.max(usage.requests, settings.dailyLimit);
          saveState();
          throw new Stop('quota-exhausted');
        }
        if (error.code === 'HTTP_401' || error.code === 'HTTP_403')
          throw new Stop(error.code.toLowerCase().replace('_', '-'));
        if (!error.code) throw error;
        failed.push({ id: url.slice(BASE.length), code: error.code, types: currentTypes });
        log(`failed source=${SOURCE} path=${url.slice(BASE.length)} code=${error.code}`);
        return null;
      }
    }
  };

  const records = new Map();
  const add = (recs, priority = false) => {
    for (const r of recs) {
      if (ids && (r.id < ids.from || r.id > ids.to)) continue;
      if (opts.type && r.type !== opts.type) continue;
      if (!records.has(r.type)) records.set(r.type, new Map());
      const byId = records.get(r.type);
      const prev = byId.get(r.id);
      byId.set(r.id, !prev ? r : priority ? merge(r, prev) : merge(prev, r));
    }
  };
  const docs = new Map();
  /**
   * Keeps one answer in its doc entry { request, data | rows and total, attribution, sources }: a single answer's data,
   * or a list's rows appended page by page, with the answer's meta.attribution and sources where it has them.
   */
  const keep = (doc, path, query, spec, body) => {
    if (!docs.has(doc)) docs.set(doc, new Map());
    const request = requestOf(path, query);
    const entries = docs.get(doc);
    const entry = entries.get(request) ?? { request };
    const data = body?.data;
    if (spec.paging === 'list') {
      entry.rows = [...(entry.rows ?? []), ...rowsOf(data)];
      const total = num(body?.meta?.total);
      if (total !== undefined) entry.total = total;
    } else entry.data = data;
    const attribution = body?.meta?.attribution;
    if (attribution !== undefined) entry.attribution = attribution;
    const sources =
      pick(data && !Array.isArray(data) ? data : undefined, 'sources') ?? body?.meta?.sources;
    if (sources !== undefined) entry.sources = sources;
    entries.set(request, entry);
  };
  const expected = {};
  let currentTypes = [];
  let stopped;
  let build = null;
  const changes = { new: 0, refreshed: 0, unrefreshable: 0 };

  /** Reads one spec (a list paged to its total, or one answer), mapping each page's rows as it goes. */
  const walk = async (label, path, spec, maxAgeDays, onRows, baseQuery = spec.query) => {
    const via = {};
    let done = 0;
    let total;
    let reported = 0;
    const progress = () =>
      log(
        `progress ${label} done=${done}/${total ?? done} via=${
          Object.entries(via)
            .map(([k, v]) => `${k}:${v}`)
            .join(',') || 'none'
        } failed=${failed.length}`,
      );
    for (let offset = 0; ; offset += settings.pageSize) {
      const query =
        spec.paging === 'list' ? { ...baseQuery, limit: settings.pageSize, offset } : baseQuery;
      const answer = await get(urlOf(path, query), maxAgeDays);
      if (!answer) return { total, ok: false };
      via[answer.via] = (via[answer.via] ?? 0) + 1;
      const page = rowsOf(answer.body?.data, spec.rows);
      const pageTotal = num(answer.body?.meta?.total);
      total = spec.paging === 'list' ? pageTotal : page.length;
      done += page.length;
      if (spec.doc) keep(spec.doc, path, baseQuery, spec, answer.body);
      await onRows(page);
      if (done - reported >= 500) {
        reported = done;
        progress();
      }
      if (spec.paging !== 'list' || !page.length) break;
      if (
        pageTotal !== undefined
          ? offset + page.length >= pageTotal
          : answer.body?.meta?.next === null || page.length < settings.pageSize
      )
        break;
    }
    if (done !== reported || done === 0) progress();
    return { total: total ?? done, ok: true };
  };

  try {
    const meta = await get(urlOf('/meta'), settings.metaMaxAgeDays);
    build = meta
      ? String(pick(meta.body?.meta, 'build') ?? pick(meta.body?.data, 'build') ?? '') || null
      : null;
    const buildChanged = build !== null && state.pass && state.pass.build !== build;
    if (!state.pass || buildChanged || (opts.full && state.pass.complete)) {
      state.pass = { build, startedAt: now().toISOString(), complete: false };
      state.changes = { baselined: false, seen: {} };
      state.refreshed = {};
      log(
        `pull source=${SOURCE} build=${build ?? 'unknown'} reason=${buildChanged ? 'new-build' : opts.full ? 'full' : 'first'}`,
      );
    }
    build ??= state.pass.build;
    saveState();
    const passAge = () => (now() - new Date(state.pass.startedAt) + 1000) / DAY_MS;

    let clean = true;
    for (const e of endpoints) {
      const label = e.types[0] ?? e.name;
      currentTypes = e.types;
      for (const path of e.paths ?? [e.path]) {
        const children = [];
        const result = await walk(label, path, e, passAge(), async (rows) => {
          if (e.map) add(rows.flatMap((row) => e.map(row)));
          if (e.child) children.push(...rows.map(e.child.key).filter((k) => k !== undefined));
        });
        if (!result.ok) clean = false;
        if (e.expects) expected[e.expects] = (expected[e.expects] ?? 0) + result.total;
        for (const k of children) {
          if (ids && typeof k === 'number' && (k < ids.from || k > ids.to)) continue;
          const map = e.child.map?.(k);
          for (const query of e.child.queries ? e.child.queries(k) : [e.child.query]) {
            const child = await walk(
              label,
              e.child.path(k),
              e.child,
              passAge(),
              async (rows) => {
                if (map) add(rows.flatMap((row) => map(row)));
              },
              query,
            );
            if (!child.ok) clean = false;
          }
        }
      }
    }
    if (clean && !opts.type && !ids && !state.pass.complete) {
      Object.assign(state.pass, { complete: true, completedAt: now().toISOString() });
      saveState();
    }

    if (state.pass.complete) {
      currentTypes = [];
      const fresh = [];
      await walk(
        'changes',
        '/changes-seen',
        { paging: 'list' },
        settings.changesMaxAgeDays,
        async (rows) => {
          for (const entry of rows) {
            const fp = sha256(JSON.stringify(entry));
            if (!state.changes.seen[fp] && !fresh.some((f) => f.fp === fp))
              fresh.push({ fp, entry });
          }
          if (
            rows.length &&
            rows.every((entry) => state.changes.seen[sha256(JSON.stringify(entry))])
          )
            throw new KnownPage();
        },
      ).catch((error) => {
        if (!(error instanceof KnownPage)) throw error;
      });
      if (!state.changes.baselined) {
        for (const { fp } of fresh) state.changes.seen[fp] = true;
        state.changes.baselined = true;
        saveState();
      } else {
        const pending = [];
        for (const { fp, entry } of fresh) {
          changes.new += 1;
          const kind = pick(entry, 'kind', 'type');
          const target = REFRESH[kind];
          const id = intId(pick(entry, 'id', 'entityId', `${kind}Id`));
          if (!target || id === undefined) {
            changes.unrefreshable += 1;
            state.changes.seen[fp] = true;
            continue;
          }
          if (opts.type && target.type !== opts.type) continue;
          pending.push({ fp, kind, id, target });
        }
        /** Fetches one url for these entries and marks them handled; false when it failed. */
        const refresh = async (url, group) => {
          currentTypes = [group[0].target.type];
          if (!(await get(url, 0))) return false;
          for (const keyOf of new Set(group.map((p) => `${p.kind}:${p.id}`))) {
            state.refreshed[keyOf] = url;
            changes.refreshed += 1;
          }
          for (const p of group) state.changes.seen[p.fp] = true;
          saveState();
          return true;
        };
        const singles = pending.filter((p) => !p.target.batch);
        for (const keyOf of new Set(singles.map((p) => `${p.kind}:${p.id}`))) {
          const group = singles.filter((p) => `${p.kind}:${p.id}` === keyOf);
          await refresh(urlOf(group[0].target.path(group[0].id)), group);
        }
        for (const kind of new Set(pending.filter((p) => p.target.batch).map((p) => p.kind))) {
          const group = pending.filter((p) => p.kind === kind);
          const batchIds = [...new Set(group.map((p) => p.id))].sort((a, b) => a - b);
          for (let i = 0; i < batchIds.length; i += VENDOR_BATCH) {
            const slice = new Set(batchIds.slice(i, i + VENDOR_BATCH));
            await refresh(
              group[0].target.batch([...slice]),
              group.filter((p) => slice.has(p.id)),
            );
          }
        }
      }
    }
  } catch (error) {
    if (!(error instanceof Stop)) throw error;
    stopped = error.reason;
  }

  const refreshedUrls = new Map(
    Object.entries(state.refreshed ?? {}).map(([refreshKey, url]) => [
      url,
      refreshKey.split(':')[0],
    ]),
  );
  for (const [url, kind] of refreshedUrls) {
    const cached = await fetchPage(url, { ...web, maxAgeDays: Infinity, cacheOnly: true }).catch(
      () => null,
    );
    if (cached)
      add(
        rowsOf(JSON.parse(rawBody(cached.text)).data).flatMap((row) => REFRESH[kind].map(row)),
        true,
      );
  }

  const manifest = readJson(manifestPath, {});
  const types = manifest.skipped ? {} : { ...manifest.types };
  for (const [type, byId] of [...records].sort(([a], [b]) => a.localeCompare(b))) {
    const lines = [...byId.values()].sort((a, b) => a.id - b.id).map((r) => JSON.stringify(r));
    const text = lines.length ? `${lines.join('\n')}\n` : '';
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
    const text = `${JSON.stringify({ source: SOURCE, build, entries: sorted })}\n`;
    writeAtomic(join(outDir, `${doc}.json`), text);
    docStats[doc] = { entries: sorted.length, hash: sha256(text) };
  }
  writeAtomic(
    manifestPath,
    `${JSON.stringify({ source: SOURCE, build, ranAt: now().toISOString(), complete: Boolean(state.pass?.complete) && !stopped, stopped: stopped ?? null, requestsToday: usage.requests, dailyLimit: settings.dailyLimit, types, docs: docStats }, null, 2)}\n`,
  );
  saveState();

  if (stopped)
    log(
      `stopped source=${SOURCE} reason=${stopped} requestsToday=${usage.requests}/${settings.dailyLimit}`,
    );
  const counts = [...records]
    .sort(([a], [b]) => a.localeCompare(b))
    .map(([t, m]) => `${t}:${m.size}`)
    .join(',');
  log(
    `done source=${SOURCE} build=${build ?? 'unknown'} requests=${run.requests} requestsToday=${usage.requests}/${settings.dailyLimit} types=${counts || 'none'} changes=new:${changes.new},refreshed:${changes.refreshed},unrefreshable:${changes.unrefreshable} failed=${failed.length} stopped=${stopped ?? 'none'}`,
  );
  return { build, requests: run.requests, stopped, changes, types };
}

class KnownPage extends Error {}

/**
 * The collected quests as tools/consensus.mjs reads them, with no request: (questId) -> the quest's list-row answer
 * text ({ data: { id, knownInForever, starts, ends } }, each start or end with its npc or object's first spawn as its
 * location, an item one its name from item.jsonl) or null when ForeverDB lists no such quest. Null when outDir holds
 * no quest.jsonl.
 */
export function questAnswers(outDir = join(repoRoot, 'data', 'forever', 'out', SOURCE)) {
  const questPath = join(outDir, 'quest.jsonl');
  if (!existsSync(questPath)) return null;
  const lines = (type) => {
    const path = join(outDir, `${type}.jsonl`);
    return existsSync(path)
      ? readFileSync(path, 'utf8')
          .split('\n')
          .filter(Boolean)
          .map((l) => JSON.parse(l))
      : [];
  };
  const spots = new Map(
    ['npc', 'object'].flatMap((type) =>
      lines(type).map((r) => [`${type}:${r.id}`, r.fields.spawns?.[0] ?? null]),
    ),
  );
  const quests = new Map(lines('quest').map((r) => [r.id, r.fields]));
  const items = new Map(lines('item').map((r) => [r.id, r.fields.name]));
  const end = (e) => ({
    type: e.kind,
    id: e.id,
    ...(e.kind === 'item' && items.has(e.id) && { name: items.get(e.id) }),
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

/** The live transport: web.mjs's plain fetch (its User-Agent and Accept replaced by ours through the headers). */
function liveTransport(config) {
  const { plain } = liveOptions(config);
  return (url, init) => plain(url, init);
}

if (import.meta.main) {
  const args = process.argv.slice(2);
  const flag = (name) => {
    const i = args.indexOf(name);
    return i >= 0 ? args[i + 1] : undefined;
  };
  const configPath = resolve(flag('--config') ?? join(repoRoot, 'tauracle.config.json'));
  const config = readJson(configPath, {});
  const max = flag('--max');
  const out = flag('--out');
  try {
    await collect({
      config,
      transport: liveTransport(config),
      root: out ? resolve(out) : undefined,
      type: flag('--type'),
      ids: flag('--ids'),
      dryRun: args.includes('--dry-run'),
      full: args.includes('--full'),
      max: max === undefined ? undefined : Number(max),
    });
  } catch (error) {
    console.error(
      `failed source=${SOURCE} code=${error.code ?? 'UNKNOWN'} reason="${error.message}"`,
    );
    process.exitCode = 1;
  }
}
