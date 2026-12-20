import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { parseArgs } from 'node:util';
import { repoRoot } from '../config.mjs';
import { liveOptions } from '../web.mjs';
import { spotOf, writeSource } from './extract/lib.mjs';
import { recordsIn } from './lib/jsonl.mjs';

export const SOURCE = 'eglink';
const couldBeEnglish = (name) => /^[\x20-\x7e]+$/.test(name);
export const BASE = 'https://raw.githubusercontent.com/JIVESCORP/eg-link-output-wowf/main/data';
const PRODUCT = 'wowf';
/** Every build's files are kept, since each holds only what was seen on that build; LATEST files only from the newest build that has one. */
const DATASETS = Object.freeze(['npcs', 'quests.enUS', 'creatures', 'objectives']);
const LATEST = Object.freeze(['quest_prerequisites']);
/** Changes to what recordsOf makes of the same files: the records are written again. */
const VERSION = 2;
/** Continent and world maps: a client reads its place on one only where it has no zone map, such as in a cave. */
const WIDE = new Set([947, 1414, 1415]);
const CITIES = new Set([1453, 1454, 1455, 1456, 1457, 1458]);
const BESIDE = 3;
/** Map percent within which two positions are one place. */
const SAME_PLACE = 1;
const beside = (a, b, radius) =>
  a.uiMapId === b.uiMapId && Math.hypot(a.x - b.x, a.y - b.y) <= radius;
const MIN_PLAYERS = 2;
const QUEST_CLASS = '"class":12';
const MADE = /"craft"|"contained-in-item"/;

const readJson = (path, fallback) =>
  existsSync(path) ? JSON.parse(readFileSync(path, 'utf8')) : fallback;
function writeAtomic(path, text) {
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(`${path}.tmp`, text);
  renameSync(`${path}.tmp`, path);
}
const buildOrder = (a, b) => Number(a.split('.').at(-1)) - Number(b.split('.').at(-1));
const stampOf = (entry) => `${entry.records}/${entry.sources}@${entry.lastCollectedOn}`;

/** [{ build, dataset, stamp }] the index offers and this collector reads, oldest build first. */
export function wantedFiles(index) {
  const builds = Object.entries(index?.products?.[PRODUCT] ?? {}).sort(([a], [b]) =>
    buildOrder(a, b),
  );
  const file = (build, dataset, entry) => ({ build, dataset, stamp: stampOf(entry) });
  const every = builds.flatMap(([build, sets]) =>
    DATASETS.filter((d) => sets[d]).map((d) => file(build, d, sets[d])),
  );
  const last = LATEST.flatMap((d) => {
    const at = builds.filter(([, sets]) => sets[d]).at(-1);
    return at ? [file(at[0], d, at[1][d])] : [];
  });
  return [...every, ...last];
}

const KINDS = { monster: 'npc', talkTo: 'npc', gameObject: 'object' };
const byId = (map) => [...map].sort(([a], [b]) => a - b).map(([id, fields]) => ({ id, fields }));
const ids = (o) => Object.keys(o ?? {}).map(Number);

/**
 * The store records of the kept files: [{ build, dataset, data }], oldest build first, so a newer build's facts replace
 * an older one's and what was seen adds up. quest: name, level, minLevel, starts and ends ({ kind, id }, everyone seen
 * giving or taking it), extra.wants ({ kind, id, count, at } per objective the server listed, `at` the places
 * a player stood when its count went up, each with the `players` its files prove were there), extra.doneBefore (quests every character seen accepting it had done, with how many
 * characters). npc and object: name, spawns (where players stood at it, map percent), npc extra.levels ([lowest,
 * highest] seen).
 */
export function recordsOf(files) {
  const out = { quest: new Map(), npc: new Map(), object: new Map() };
  const at = (type, id) => out[type].get(id) ?? out[type].set(id, {}).get(id);
  const ends = (field, quest, kind, id) => {
    const record = at('quest', quest);
    record[field] ??= [];
    const list = record[field];
    if (!list.some((e) => e.kind === kind && e.id === id)) list.push({ kind, id });
  };
  const levels = (fields, seen) => {
    const real = seen.filter((n) => n > 0);
    if (!real.length) return;
    const was = fields.extra?.levels ?? [];
    fields.extra = {
      ...fields.extra,
      levels: [Math.min(...was, ...real), Math.max(...was, ...real)],
    };
  };
  const moves = new Map();
  const places = (list, positions) => {
    for (const p of positions ?? []) {
      if (!(p.uiMap > 0) || WIDE.has(p.uiMap) || !Number.isFinite(p.mapX)) continue;
      const spot = spotOf(p.uiMap, p.mapX, p.mapY);
      if (!list.some((s) => beside(s, spot, SAME_PLACE))) list.push(spot);
    }
    return list;
  };
  /** Adds one build's row: a file says how many players its places have together, so each place proves one unless it is the only one. */
  const gained = (list, { positions, sources = 0 }) => {
    const spots = places([], positions);
    const alone = spots.length === 1 && positions.every((p) => !WIDE.has(p.uiMap));
    for (const spot of spots) {
      const players = alone ? sources : Math.min(1, sources);
      const was = list.find((s) => beside(s, spot, SAME_PLACE));
      if (was) was.players += players;
      else list.push({ ...spot, players });
    }
  };
  for (const { dataset, data } of files) {
    if (dataset === 'quests.enUS') {
      for (const [id, q] of Object.entries(data.quests ?? {})) {
        const f = at('quest', Number(id));
        Object.assign(f, { name: q.title, level: q.level, minLevel: q.minLevel });
        const wants = (q.objectives ?? []).map((o) => ({
          kind: KINDS[o.type] ?? o.type,
          id: o.objectId,
          count: o.amount,
        }));
        f.extra = { ...f.extra, wants: wants.length ? wants : undefined };
      }
    } else if (dataset === 'npcs') {
      for (const [kind, rows] of [
        ['npc', data.npcs],
        ['object', data.objects],
      ]) {
        for (const [key, row] of Object.entries(rows ?? {})) {
          const id = Number(key);
          const f = at(kind, id);
          if (couldBeEnglish(row.name ?? '')) f.name = row.name;
          if (kind === 'npc') levels(f, row.levels ?? []);
          const spawns = places(f.spawns ?? [], row.positions);
          if (spawns.length) f.spawns = spawns;
          for (const quest of ids(row.offers)) ends('starts', quest, kind, id);
          for (const quest of ids(row.takes)) ends('ends', quest, kind, id);
        }
      }
    } else if (dataset === 'creatures') {
      for (const [id, c] of Object.entries(data.creatures ?? {}))
        levels(at('npc', Number(id)), Array.isArray(c.levels) ? c.levels : ids(c.levels));
    } else if (dataset === 'objectives') {
      for (const [id, rows] of Object.entries(data.quests ?? {})) {
        const of = moves.get(Number(id)) ?? moves.set(Number(id), {}).get(Number(id));
        for (const [n, row] of Object.entries(rows)) {
          of[n] ??= { at: [] };
          const was = of[n];
          Object.assign(was, {
            kind: KINDS[row.type] ?? row.type,
            required: row.required ?? was.required,
          });
          gained(was.at, { ...row, positions: row.positions ?? [] });
        }
      }
    } else if (dataset === 'quest_prerequisites') {
      for (const [id, q] of Object.entries(data.quests ?? {})) {
        const f = at('quest', Number(id));
        f.extra = { ...f.extra, doneBefore: { quests: q.before ?? [], characters: q.characters } };
      }
    }
  }
  for (const [id, of] of moves) {
    const wants = out.quest.get(id)?.extra?.wants ?? [];
    for (const [n, move] of Object.entries(of)) {
      const fits = (w) =>
        w && w.kind === move.kind && (move.required === undefined || w.count === move.required);
      const want = fits(wants[n - 1])
        ? wants[n - 1]
        : wants.filter(fits).length === 1
          ? wants.find(fits)
          : null;
      if (want && move.at.length) want.at = move.at;
    }
  }
  const order = (a, b) => (a.kind < b.kind ? -1 : a.kind > b.kind ? 1 : a.id - b.id);
  for (const f of out.quest.values()) for (const k of ['starts', 'ends']) f[k]?.sort(order);
  for (const map of Object.values(out))
    for (const [id, f] of map) if (!Object.keys(f).length) map.delete(id);
  return Object.fromEntries(Object.entries(out).map(([type, map]) => [type, byId(map)]));
}

/**
 * questId -> { checkedAt, spots: { <kind>:<id>: [{ uiMapId, x, y }] in 0-1 map units } }: where players stood when an
 * objective's count went up, from the collector's output; null without one. A place beside the quest's giver or taker, and one in a city the quest is
 * not given or taken in, is where the player bought, fetched or handed over what he had, and is left out. An item counts
 * only when the item list calls it a quest item, its page neither makes it nor finds it inside another item, and every
 * place is on one map: where an item is bought, put together or unpacked says nothing of where it is found. A place
 * fewer than MIN_PLAYERS players stood at is no evidence yet.
 */
export function objectivePlaces(outDir = join(repoRoot, 'data', 'forever', 'out', SOURCE)) {
  if (!existsSync(join(outDir, 'quest.jsonl'))) return null;
  const rows = (type) => recordsIn(join(outDir, `${type}.jsonl`));
  const spawns = new Map(
    ['npc', 'object'].flatMap((type) =>
      rows(type).map((r) => [`${type}:${r.id}`, r.fields.spawns ?? []]),
    ),
  );
  const questItems = new Set(
    recordsIn(join(outDir, '..', 'wowhead-list', 'item.jsonl'), {
      wanted: (l) => l.includes(QUEST_CLASS),
    })
      .filter((r) => r.fields.class === 12)
      .map((r) => r.id),
  );
  const made = new Set(
    recordsIn(join(outDir, '..', 'wowhead-page', 'item.jsonl'), { wanted: (l) => MADE.test(l) })
      .filter(
        ({ id, fields }) =>
          questItems.has(id) &&
          (fields.sources?.some((s) => s.kind === 'craft') ||
            fields.extra?.otherSources?.some((s) => s.view === 'contained-in-item')),
      )
      .map((r) => r.id),
  );
  const checkedAt = readJson(join(outDir, 'manifest.json'), {}).ranAt ?? null;
  const found = new Map();
  for (const { id, fields } of rows('quest')) {
    const ends = [...(fields.starts ?? []), ...(fields.ends ?? [])].flatMap(
      (e) => spawns.get(`${e.kind}:${e.id}`) ?? [],
    );
    const order = (fields.extra?.wants ?? []).map((w) =>
      /^areaTrigger/.test(w.kind) ? 'event' : `${w.kind}:${w.id}`,
    );
    const wants = order.filter((k) => k.startsWith('item:')).map((k) => Number(k.slice(5)));
    const places = {};
    for (const want of ends.length ? (fields.extra?.wants ?? []) : []) {
      const at = (want.at ?? []).filter(
        (p) =>
          p.players >= MIN_PLAYERS &&
          !ends.some((e) => beside(e, p, BESIDE)) &&
          (!CITIES.has(p.uiMapId) || ends.some((e) => e.uiMapId === p.uiMapId)),
      );
      if (
        want.kind === 'item' &&
        (!questItems.has(want.id) ||
          made.has(want.id) ||
          new Set(want.at?.map((p) => p.uiMapId)).size > 1)
      )
        continue;
      if (at.length)
        places[`${want.kind}:${want.id}`] = at.map((p) => ({
          uiMapId: p.uiMapId,
          x: Math.round(p.x * 100) / 1e4,
          y: Math.round(p.y * 100) / 1e4,
        }));
    }
    if (order.length || Object.keys(places).length)
      found.set(id, {
        checkedAt,
        spots: places,
        ...(wants.length && { wants }),
        ...(order.length && { order }),
      });
  }
  return found;
}

/**
 * Runs the collector: { build (the newest one read), changed: ['<build>/<dataset>'], failed: [{ file, code }], counts }.
 * plain: (url) -> { status, text }, a web.mjs plain fetch. An unreadable index throws EGLINK_INDEX; a failed file keeps
 * its last copy and is asked for again by the next run.
 */
export async function collect({
  plain,
  root = join(repoRoot, 'data', 'forever'),
  now = () => new Date(),
  log = console.log,
}) {
  const statePath = join(root, 'state', 'eglink.json');
  const state = readJson(statePath, { files: {} });
  const answer = await plain(`${BASE}/index.json`);
  if (answer.status !== 200)
    throw Object.assign(new Error(`eglink index: HTTP ${answer.status}`), { code: 'EGLINK_INDEX' });
  const files = wantedFiles(JSON.parse(answer.text));
  const changed = [];
  const failed = [];
  for (const { build, dataset, stamp } of files) {
    const key = `${build}/${dataset}`;
    const path = join(root, 'raw', 'eglink', build, `${dataset}.json`);
    if (state.files[key] === stamp && existsSync(path)) continue;
    const res = await plain(`${BASE}/${PRODUCT}/${build}/${dataset}.json`).catch((error) => ({
      status: error.code ?? 'NETWORK',
    }));
    try {
      if (res.status !== 200) throw new Error(`HTTP ${res.status}`);
      JSON.parse(res.text);
    } catch (error) {
      failed.push({ file: key, code: error.message });
      log(`eglink failed file=${key} reason="${error.message}"`);
      continue;
    }
    writeAtomic(path, res.text);
    state.files[key] = stamp;
    changed.push(key);
    log(`eglink read file=${key} at=${stamp}`);
  }
  const build = files.at(-1)
    ? [...new Set(files.map((f) => f.build))].sort(buildOrder).at(-1)
    : null;
  const manifest = readJson(join(root, 'out', SOURCE, 'manifest.json'), null);
  let counts = null;
  if (changed.length || state.version !== VERSION || !manifest) {
    const kept = files
      .map((f) => ({ ...f, path: join(root, 'raw', 'eglink', f.build, `${f.dataset}.json`) }))
      .filter((f) => existsSync(f.path));
    counts = writeSource(
      root,
      SOURCE,
      recordsOf(kept.map((f) => ({ ...f, data: readJson(f.path) }))),
      { build, ranAt: now().toISOString() },
    );
  }
  writeAtomic(
    statePath,
    `${JSON.stringify({ ...state, version: VERSION, checkedAt: now().toISOString() }, null, 2)}\n`,
  );
  log(
    `done source=${SOURCE} build=${build} files=${files.length} changed=${changed.length} failed=${failed.length}${
      counts
        ? ` ${Object.entries(counts)
            .map(([t, n]) => `${t}=${n}`)
            .join(' ')}`
        : ' records=unchanged'
    }`,
  );
  return { build, changed, failed, counts };
}

if (import.meta.main) {
  const { values } = parseArgs({ options: { out: { type: 'string' } } });
  const { failed } = await collect({
    plain: liveOptions({}).plain,
    ...(values.out ? { root: values.out } : {}),
  });
  if (failed.length) process.exitCode = 1;
}
