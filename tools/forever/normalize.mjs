// The Forever store (D41: one source of truth, internal provenance kept, the UI reads only winners): every source's
// records merged per (type, id) into one record
//   { id, type, fields: <winner per field>, sources: { <field>: <source> }, conflicts: [{ field, values: { <source>: value } }] }
// written to <out>/store/<type>.jsonl sorted by id, plus <out>/store/manifest.json (per type: input hashes, expected,
// collected, per-source counts, single-source ids, missing ids with reasons, hidden-in-client, conflicts by field).
// Usage:
//   node tools/forever/normalize.mjs [--type <t>[,<t>]] [--force] [--in <data/forever>] [--out <data/forever>]
//                                    [--observed <data/observed/quests.json>] [--quests <data/quests>]
//
// Inputs: <in>/out/<source>/<type>.jsonl and manifest.json (.work/tauracle/forever-contract.md), each read a line at a
// time and merged as sorted streams, so memory holds one record per source, never a file. Quests also read the game's
// record (data/observed/quests.json, source `observed`) and QuestieDB's per-map dumps (data/quests, source `questie`).
// A type whose input hashes (each source's lines, its manifest entry, this file's VERSION and data/authority.json) equal the
// store manifest's is skipped; --force merges it anyway. Same inputs give the same bytes. Before hashing, the size and
// modification time of every input file of the type are compared with those recorded at its last merge
// (<out>/store/input-stats.json, kept out of the manifest so the manifest stays byte-identical): all equal skips the
// type without reading a byte of its inputs.
//
// Which source wins each field (and extra.<key>, by its key) is data/authority.json's rule, applied by ./vet.mjs; a
// disagreement no rule settles is listed per field in the manifest's unresolved and on the record. What each source
// supplies, so the rules decide in practice:
//   observed (quest): objectives, extra.poi                    - what the game said; outranks everything.
//   db2 (client tables): names, levels, item quality/slot/class/stats allocations, spells, zones, taxi, factions,
//     talents, skills, item sets, encounters.
//   wowhead-page: loot, sells, teaches, contains, item sources, spawns. wowhead-tooltip: names, levels, stats, objectives,
//     spawns, zoneIds. wowhead-list: names, levels, envChange, zoneIds, faction, classes.
//   questie (quest): name, level, minLevel, classes/races (0 = no restriction, left absent), objectives.
//
// Conflicts: the values of a field from every source the rule admits, kept when two of them of the winner's kind differ
// beyond formatting (./values.mjs compareKeys: text case, punctuation and articles, "1,400" against 1400, money
// strings against copper, points at the coarser source's precision, sets in any order). A value of another kind
// (Wowhead's slot label "Main Hand" against db2's inventory type 21) is a different encoding and is not compared. A
// field whose values differ in formatting only is no conflict; the manifest counts it under formatOnly. Either way the
// stored value is the winner's, as its source gave it.
import { createHash } from 'node:crypto';
import {
  createWriteStream,
  existsSync,
  mkdirSync,
  readFileSync,
  readdirSync,
  renameSync,
  rmSync,
  statSync,
  writeFileSync,
} from 'node:fs';
import { join } from 'node:path';
import { once } from 'node:events';
import { parseArgs } from 'node:util';
import { repoRoot } from '../config.mjs';
import { canonical, hashFile, hashJsonl, readJsonl, sha256, sortKeys } from './lib/jsonl.mjs';
import { compareKeys } from './values.mjs';
import { mergeFlights } from './flights.mjs';
import { bySourceRank, decide, loadAuthority, orderOf, ruleFor } from './vet.mjs';
import { installedRedrawn, withoutEraCopies } from './frames.mjs';
import { loadUiMapTypes, WIDE_ONLY, zonePositions } from './maps.mjs';
import { liveOptions } from '../web.mjs';
import { FACTIONS, questDataDir } from '../route.mjs';

export const VERSION = 9;
export const MISSING_CAP = 1000;
/** Example ids kept per unresolved field. */
export const UNRESOLVED_EXAMPLES = 5;
const AUTHORITY = loadAuthority();
const PROGRESS_EVERY = 10000;

const typed = (code, message) => Object.assign(new Error(message), { code });

/** The sources one field of one type lists, best first. */
export const precedenceFor = (type, field, authority = AUTHORITY) =>
  orderOf(ruleFor(authority, type, field));

/** The fields of one source's record, flattened so each extra.<key> is a field of its own. */
function flatFields(fields) {
  const out = {};
  for (const [k, v] of Object.entries(fields ?? {})) {
    if (k === 'extra' && v && typeof v === 'object' && !Array.isArray(v)) {
      for (const [ek, ev] of Object.entries(v)) if (ev !== undefined) out[`extra.${ek}`] = ev;
    } else if (v !== undefined) out[k] = v;
  }
  return out;
}

/** A ForeverDB record not flagged seen in Forever ranks as the source `foreverdb-unseen`, with Classic data. */
export const UNSEEN = 'foreverdb-unseen';
const bySeen = (bySource) =>
  Object.fromEntries(
    Object.entries(bySource).map(([s, f]) => [
      s === 'foreverdb' && f?.seenInForever !== true ? UNSEEN : s,
      f,
    ]),
  );

const isPositions = (v) =>
  Array.isArray(v) && v.length > 0 && v.every((p) => Number.isFinite(p?.uiMapId));
const POSITIONS = { pointsOf: (v) => v, withPoints: (_, points) => points };

/** Each source's value of one field, a list of map points set aside by zonePositions (./maps.mjs) when uiMaps is given. */
function zonedValues(values, uiMaps) {
  const lists = Object.entries(values).filter(([, v]) => isPositions(v));
  if (!uiMaps || !lists.length) return { values, wideOnly: new Set() };
  const z = zonePositions(Object.fromEntries(lists), uiMaps, POSITIONS);
  return { values: { ...values, ...z.candidates }, wideOnly: z.wideOnly };
}

/** The sources whose spawns still hold points on zone maps as Classic Era drew them. */
const ERA_SOURCES = new Set(['wowhead-page', 'wowhead-tooltip', 'gatherlite']);
const PLACED_TYPES = new Set(['npc', 'object']);

/** The sources' fields with no spawn on a zone's old map (./frames.mjs). */
function inForeverFrame(flat, redrawn) {
  const lists = Object.entries(flat).filter(([, f]) => Array.isArray(f.spawns));
  if (!redrawn?.size || lists.length === 0) return flat;
  const others = lists.filter(([s]) => !ERA_SOURCES.has(s)).flatMap(([, f]) => f.spawns);
  const known = [...others, ...Object.values(flat).flatMap((f) => f['extra.seen']?.at ?? [])];
  const out = { ...flat };
  for (const [s, f] of lists.filter(([s]) => ERA_SOURCES.has(s)))
    out[s] = { ...f, spawns: withoutEraCopies(f.spawns, known, redrawn) };
  return out;
}

/**
 * One store record from each source's fields for (type, id): bySource is { <source>: fields }. Returns { record,
 * conflictFields, formatOnlyFields, unresolvedFields, lowConfidenceFields }: formatOnlyFields differ between sources in
 * formatting only (./values.mjs); unresolvedFields disagree in a way no rule of `authority` settles. An unresolved field
 * has no value in record.fields and no entry in record.sources; record.unresolved[field] holds each admitted source's
 * value. With `uiMaps` (./maps.mjs uiMapTypes) a field of map points drops each source's continent and world map points
 * for another source's zone points; a winner left with wide points only keeps them, and record.lowConfidence[field]
 * says why. `redrawn` (./frames.mjs redrawnMaps) puts spawns on a zone's old map on the new one. Flight times are
 * merged flight by flight (./flights.mjs); record.singleSource names the flights one source alone times.
 */
export function mergeEntity(type, id, bySource, options = {}) {
  const { authority = AUTHORITY, uiMaps = null, redrawn = null } = options;
  const flat = inForeverFrame(
    Object.fromEntries(Object.entries(bySeen(bySource)).map(([s, f]) => [s, flatFields(f)])),
    redrawn,
  );
  const names = [...new Set(Object.values(flat).flatMap((f) => Object.keys(f)))].sort();
  const fields = {};
  const extra = {};
  const sources = {};
  const conflicts = [];
  const formatOnly = [];
  const unresolved = {};
  const lowConfidence = {};
  for (const name of names) {
    const rule = ruleFor(authority, type, name.startsWith('extra.') ? name.slice(6) : name);
    const all = Object.keys(flat).filter((s) => name in flat[s]);
    const zoned = zonedValues(Object.fromEntries(all.map((s) => [s, flat[s][name]])), uiMaps);
    const given = zoned.values;
    const { kinds, keys } = compareKeys(
      name,
      all.map((s) => given[s]),
    );
    const at = Object.fromEntries(all.map((s, i) => [s, i]));
    const compare = (a, b) =>
      kinds[at[a]] !== kinds[at[b]] ? undefined : keys[at[a]] !== keys[at[b]];
    const d = decide(rule, Object.fromEntries(all.map((s) => [s, { value: given[s] }])), compare);
    if (!d) continue;
    const { winner } = d;
    if (d.unresolved)
      unresolved[name] = Object.fromEntries(d.ranked.map((s) => [s, flat[s][name]]));
    else {
      const value = given[winner];
      if (name.startsWith('extra.')) extra[name.slice(6)] = value;
      else fields[name] = value;
      sources[name] = winner;
      if (zoned.wideOnly.has(winner)) lowConfidence[name] = WIDE_ONLY;
    }
    const comparable = d.ranked.filter((s) => kinds[at[s]] === kinds[at[winner]]);
    if (new Set(comparable.map((s) => keys[at[s]])).size > 1) {
      conflicts.push({
        field: name,
        values: Object.fromEntries(comparable.map((s) => [s, given[s]])),
      });
    } else if (new Set(comparable.map((s) => canonical(given[s]))).size > 1) formatOnly.push(name);
  }
  const flights = mergeFlights(flat, bySourceRank(ruleFor(authority, type, 'flightSeconds')));
  if (flights) {
    extra.flightSeconds = flights.seconds;
    sources['extra.flightSeconds'] = flights.from.join('+');
    delete unresolved['extra.flightSeconds'];
    const given = conflicts.findIndex((c) => c.field === 'extra.flightSeconds');
    if (given >= 0) conflicts.splice(given, 1);
    if (Object.keys(flights.differ).length)
      conflicts.push({ field: 'extra.flightSeconds', values: flights.differ });
  }
  if (Object.keys(extra).length) fields.extra = extra;
  const unresolvedFields = Object.keys(unresolved);
  const lowConfidenceFields = Object.keys(lowConfidence);
  const record = {
    id,
    type,
    fields,
    sources,
    conflicts,
    ...(unresolvedFields.length ? { unresolved } : {}),
    ...(lowConfidenceFields.length ? { lowConfidence } : {}),
    ...(flights && Object.keys(flights.only).length
      ? { singleSource: { 'extra.flightSeconds': flights.only } }
      : {}),
  };
  return {
    record,
    conflictFields: conflicts.map((c) => c.field),
    formatOnlyFields: formatOnly,
    unresolvedFields,
    lowConfidenceFields,
  };
}

/** A store line: id and type first, the rest with sorted keys. */
const storeLine = (r) =>
  JSON.stringify({
    id: r.id,
    type: r.type,
    fields: sortKeys(r.fields),
    sources: sortKeys(r.sources),
    conflicts: sortKeys(r.conflicts),
    ...(r.unresolved ? { unresolved: sortKeys(r.unresolved) } : {}),
    ...(r.lowConfidence ? { lowConfidence: sortKeys(r.lowConfidence) } : {}),
    ...(r.singleSource ? { singleSource: sortKeys(r.singleSource) } : {}),
  });

const GAME_KINDS = { monster: 'npc' };
const QUESTIE_KINDS = { creature: 'npc', killcredit: 'npc' };
const percent = (n) => Number((n * 100).toFixed(2));

/** A data/observed/quests.json entry -> contract fields: objectives {kind, text, count}, extra.poi in map percent. */
export function fromObserved(entry) {
  const objectives = (entry.objectives ?? []).map((o) => ({
    kind: GAME_KINDS[o.type] ?? o.type,
    text: o.text,
    ...(Number.isFinite(o.numRequired) ? { count: o.numRequired } : {}),
  }));
  const poi =
    entry.poi && Number.isFinite(entry.poi.uiMapId)
      ? { uiMapId: entry.poi.uiMapId, x: percent(entry.poi.x), y: percent(entry.poi.y) }
      : null;
  return { objectives, ...(poi ? { extra: { poi } } : {}) };
}

/** A data/quests row -> contract fields. Its objective `count` is QuestieDB's icon type, not a count, and is not read. */
export function fromQuestie(row) {
  const nonZero = (n) => (Number.isFinite(n) && n !== 0 ? n : undefined);
  const fields = {
    name: row.name,
    level: row.level,
    minLevel: row.requiredLevel,
    classes: nonZero(row.classes),
    races: nonZero(row.races),
    objectives: (row.objectives ?? []).map((o) => ({
      kind: QUESTIE_KINDS[o.kind] ?? o.kind,
      ...(o.id != null ? { id: o.id } : {}),
      ...(o.name ? { text: o.name } : {}),
    })),
    extra: { flags: row.flags, special: row.special, sort: row.sort },
  };
  return JSON.parse(JSON.stringify(fields));
}

/** { records (sorted by id), hash } of the game's quest record, or null when the file is absent. */
function loadObserved(path) {
  if (!path || !existsSync(path)) return null;
  const text = readFileSync(path, 'utf8');
  const records = Object.values(JSON.parse(text))
    .map((e) => ({ id: Number(e.questId), fields: fromObserved(e) }))
    .sort((a, b) => a.id - b.id);
  return { records, hash: sha256(text) };
}

const mapNames = (dir) =>
  existsSync(dir)
    ? readdirSync(dir)
        .filter((f) => /^\d+\.json$/.test(f))
        .sort((a, b) => parseInt(a, 10) - parseInt(b, 10))
    : [];

/** The map files of a data/quests folder as [{ faction, name }], name relative to it ('Horde/1411.json'); faction '' in a folder with no faction folders. */
function questieFiles(dir) {
  if (!dir || !existsSync(dir)) return [];
  const own = FACTIONS.flatMap((faction) =>
    mapNames(questDataDir(dir, faction)).map((f) => ({ faction, name: `${faction}/${f}` })),
  );
  return own.length ? own : mapNames(dir).map((name) => ({ faction: '', name }));
}

/**
 * One quest's fromQuestie fields per faction ({ <faction>: fields }) as one record's fields. Fields (and extra.<key>)
 * every faction holds alike stay where they are; when the factions differ, extra.factions holds, for each faction that
 * has the quest, the fields it differs on ({ <field>: value, extra: { <key>: value } }): a faction's fields are the
 * shared ones with its entry laid over them.
 */
export function factionFields(byFaction) {
  const factions = Object.keys(byFaction);
  const flats = factions.map((f) => flatFields(byFaction[f]));
  const names = [...new Set(flats.flatMap((x) => Object.keys(x)))];
  const alike = (name) => flats.every((x) => canonical(x[name]) === canonical(flats[0][name]));
  const nest = (flat) => {
    const out = {};
    for (const [k, v] of Object.entries(flat)) {
      if (k.startsWith('extra.')) {
        out.extra ??= {};
        out.extra[k.slice(6)] = v;
      } else out[k] = v;
    }
    return out;
  };
  const pick = (flat, keep) => Object.fromEntries(Object.entries(flat).filter(([k]) => keep(k)));
  const shared = nest(pick(flats[0], alike));
  if (names.every(alike) && FACTIONS.every((f) => factions.includes(f))) return shared;
  const own = Object.fromEntries(
    factions.map((f, i) => [f, nest(pick(flats[i], (k) => !alike(k)))]),
  );
  return { ...shared, extra: { ...shared.extra, factions: own } };
}

/**
 * { records, hash } of QuestieDB's quests (a quest in several map files: the lowest map's row), each faction's rows
 * joined by factionFields, or null. One file parsed at a time.
 */
function loadQuestie(dir) {
  const files = questieFiles(dir);
  if (!files.length) return null;
  const hash = createHash('sha256');
  const byId = new Map();
  for (const { faction, name } of files) {
    const text = readFileSync(join(dir, name), 'utf8');
    hash.update(`${name}\n${sha256(text)}\n`);
    for (const row of JSON.parse(text).quests ?? []) {
      const rows = byId.get(row.id) ?? byId.set(row.id, {}).get(row.id);
      rows[faction] ??= fromQuestie(row);
    }
  }
  const fields = (rows) => ('' in rows ? rows[''] : factionFields(rows));
  const records = [...byId]
    .map(([id, rows]) => ({ id, fields: fields(rows) }))
    .sort((a, b) => a.id - b.id);
  return { records, hash: hash.digest('hex') };
}

async function questieHash(dir) {
  const hash = createHash('sha256');
  for (const { name } of questieFiles(dir))
    hash.update(`${name}\n${await hashFile(join(dir, name))}\n`);
  return hash.digest('hex');
}

const readJson = (path) => JSON.parse(readFileSync(path, 'utf8'));

/** { <type>: [<source>, ...] } of every <in>/out/<source>/<type>.jsonl, sources in the default rule's order. */
export function discoverInputs(outDir, authority = AUTHORITY) {
  const types = {};
  if (!existsSync(outDir)) return types;
  for (const source of readdirSync(outDir, { withFileTypes: true })
    .filter((d) => d.isDirectory())
    .map((d) => d.name)) {
    for (const file of readdirSync(join(outDir, source)).filter((f) => f.endsWith('.jsonl'))) {
      const type = file.slice(0, -6);
      types[type] ??= [];
      types[type].push(source);
    }
  }
  for (const list of Object.values(types)) list.sort(bySourceRank(ruleFor(authority, '*', '*')));
  return types;
}

function sourceManifest(outDir, source) {
  const path = join(outDir, source, 'manifest.json');
  try {
    return existsSync(path) ? readJson(path) : null;
  } catch {
    return null;
  }
}

/** Two records of one source for one id as one: `next`'s fields over `prior`'s, their extras joined. */
function joinFields(prior, next) {
  if (!prior) return next;
  const extra = { ...prior.extra, ...next.extra };
  return { ...prior, ...next, ...(Object.keys(extra).length ? { extra } : {}) };
}

/** Merges sorted record streams: yields { id, bySource: { <source>: fields } } in id order; streams of one source join per id. */
async function* mergeStreams(streams) {
  const live = [];
  for (const s of streams) {
    const it = s.records[Symbol.asyncIterator]();
    const next = await it.next();
    if (!next.done) live.push({ ...s, it, head: next.value, prev: -Infinity });
  }
  while (live.length) {
    const id = Math.min(...live.map((s) => s.head.id));
    const bySource = {};
    for (let i = live.length - 1; i >= 0; i -= 1) {
      const s = live[i];
      if (s.head.id !== id) continue;
      bySource[s.source] = joinFields(bySource[s.source], s.head.fields ?? {});
      s.prev = id;
      const next = await s.it.next();
      if (next.done) {
        live.splice(i, 1);
        continue;
      }
      const nextId = next.value.id;
      if (!Number.isInteger(nextId))
        throw typed(
          'BAD_RECORD',
          `${s.source} ${s.type}: record without an integer id after ${id}`,
        );
      if (nextId <= id)
        throw typed(
          'UNSORTED',
          `${s.source} ${s.type}: id ${nextId} after ${id}; inputs must be sorted by id with no repeats`,
        );
      s.head = next.value;
    }
    yield { id, bySource };
  }
}

async function* fromArray(records) {
  yield* records;
}

async function* checked(records, source, type) {
  for await (const r of records) {
    if (!Number.isInteger(r.id))
      throw typed('BAD_RECORD', `${source} ${type}: record without an integer id`);
    yield r;
  }
}

/** Every (id -> [reason]) a source manifest names missing or failed for the type. */
function namedMissing(manifests, type) {
  const out = new Map();
  for (const [source, m] of Object.entries(manifests)) {
    const t = m?.types?.[type];
    if (!t) continue;
    const add = (id, why) => {
      if (!Number.isInteger(id)) return;
      if (!out.has(id)) out.set(id, []);
      if (!out.get(id).includes(why)) out.get(id).push(why);
    };
    for (const f of t.failed ?? []) add(f.id, `${source} ${f.code}`);
    for (const id of t.missing ?? []) add(id, `${source} missing`);
  }
  return out;
}

async function normalizeType({
  type,
  sources,
  outDir,
  storeDir,
  observed,
  questie,
  previous,
  force,
  log,
  authority,
  uiMaps,
  redrawn,
}) {
  const rules = authority.source;
  const manifests = Object.fromEntries(sources.map((s) => [s, sourceManifest(outDir, s)]));
  const inputs = {};
  for (const s of sources)
    inputs[s] = {
      lines: await hashJsonl(join(outDir, s, `${type}.jsonl`)),
      manifest: sha256(canonical(manifests[s]?.types?.[type] ?? null)),
    };
  const fileKey = (s) => (sources.includes(s) ? `${s}:file` : s);
  if (observed) inputs[fileKey('observed')] = { lines: observed.hash };
  if (questie) inputs[fileKey('questie')] = { lines: questie.hash };
  const maps = mapsPrint(type, uiMaps, redrawn);
  const inputHash = sha256(canonical({ VERSION, rules, maps, inputs }));
  if (!force && previous?.inputHash === inputHash && existsSync(join(storeDir, `${type}.jsonl`))) {
    log(`skip ${type} inputs unchanged (same content)`);
    return { entry: previous, skipped: true };
  }

  const hashes = {};
  const streams = sources.map((s) => {
    hashes[s] = createHash('sha256');
    return {
      source: s,
      type,
      records: checked(readJsonl(join(outDir, s, `${type}.jsonl`), { hash: hashes[s] }), s, type),
    };
  });
  const loaded = { observed: observed?.load(), questie: questie?.load() };
  for (const [s, data] of Object.entries(loaded))
    if (data) streams.push({ source: s, type, records: fromArray(data.records) });

  const want = namedMissing(manifests, type);
  const stats = {
    collected: 0,
    bySource: {},
    singleSource: 0,
    singleSourceBy: {},
    conflicts: {},
    conflictRecords: 0,
    formatOnly: {},
    unresolved: {},
    unresolvedIds: {},
    lowConfidence: {},
    notInClient: 0,
  };
  const tmp = join(storeDir, `${type}.jsonl.tmp`);
  const out = createWriteStream(tmp, { encoding: 'utf8' });
  try {
    for await (const { id, bySource } of mergeStreams(streams)) {
      const { record, conflictFields, formatOnlyFields, unresolvedFields, lowConfidenceFields } =
        mergeEntity(type, id, bySource, { authority, uiMaps, redrawn });
      for (const f of lowConfidenceFields)
        stats.lowConfidence[f] = (stats.lowConfidence[f] ?? 0) + 1;
      if (!out.write(`${storeLine(record)}\n`)) await once(out, 'drain');
      const from = Object.keys(bySource);
      stats.collected += 1;
      for (const s of from) stats.bySource[s] = (stats.bySource[s] ?? 0) + 1;
      if (from.length === 1) {
        stats.singleSource += 1;
        stats.singleSourceBy[from[0]] = (stats.singleSourceBy[from[0]] ?? 0) + 1;
      }
      if (!from.includes('db2')) stats.notInClient += 1;
      for (const f of conflictFields) stats.conflicts[f] = (stats.conflicts[f] ?? 0) + 1;
      if (conflictFields.length) stats.conflictRecords += 1;
      for (const f of formatOnlyFields) stats.formatOnly[f] = (stats.formatOnly[f] ?? 0) + 1;
      for (const f of unresolvedFields) {
        stats.unresolved[f] = (stats.unresolved[f] ?? 0) + 1;
        stats.unresolvedIds[f] ??= [];
        const ids = stats.unresolvedIds[f];
        if (ids.length < UNRESOLVED_EXAMPLES) ids.push(id);
      }
      want.delete(id);
      if (stats.collected % PROGRESS_EVERY === 0) log(`progress ${type} done=${stats.collected}`);
    }
  } catch (error) {
    out.destroy();
    await once(out, 'close');
    rmSync(tmp, { force: true });
    throw error;
  }
  out.end();
  await once(out, 'finish');
  renameSync(tmp, join(storeDir, `${type}.jsonl`));

  for (const s of sources) inputs[s].lines = hashes[s].digest('hex');
  for (const [s, data] of Object.entries(loaded))
    if (data) inputs[fileKey(s)] = { lines: data.hash };
  const expectedBy = Object.fromEntries(
    Object.entries(manifests)
      .map(([s, m]) => [s, m?.types?.[type]?.expected])
      .filter(([, n]) => Number.isFinite(n)),
  );
  const expected = Object.keys(expectedBy).length ? Math.max(...Object.values(expectedBy)) : null;
  const missingIds = [...want.keys()].sort((a, b) => a - b);
  const entry = {
    inputHash: sha256(canonical({ VERSION, rules, maps, inputs })),
    inputs,
    expected,
    expectedBy,
    ...stats,
    notInClient: sources.includes('db2') ? stats.notInClient : null,
    hiddenInClient: Number.isFinite(manifests.db2?.types?.[type]?.hiddenInClient)
      ? manifests.db2.types[type].hiddenInClient
      : null,
    missing: missingIds.slice(0, MISSING_CAP).map((id) => ({ id, reasons: want.get(id) })),
    missingCount: Math.max(missingIds.length, expected === null ? 0 : expected - stats.collected),
  };
  log(
    `done ${type} collected=${entry.collected} expected=${expected ?? '?'} missing=${entry.missingCount} single=${entry.singleSource} conflicts=${entry.conflictRecords} formatOnly=${Object.values(entry.formatOnly).reduce((a, b) => a + b, 0)} unresolved=${Object.values(entry.unresolved).reduce((a, b) => a + b, 0)} lowConfidence=${Object.values(entry.lowConfidence).reduce((a, b) => a + b, 0)}`,
  );
  return { entry, skipped: false };
}

const mapsPrint = (type, uiMaps, redrawn) =>
  uiMaps
    ? [uiMaps.fingerprint, ...(PLACED_TYPES.has(type) ? (redrawn ?? []) : [])].join(';')
    : null;

/** A fingerprint of files by path, size and modification time; a missing file counts as absent. */
function statPrint(paths) {
  return sha256(
    paths
      .map((p) => {
        try {
          const st = statSync(p);
          return `${p}|${st.size}|${st.mtimeMs}`;
        } catch {
          return `${p}|absent`;
        }
      })
      .join('\n'),
  );
}

/** Every file a type's merge reads. */
function inputFiles({ type, sources, outDir, observedFile, questieDir }) {
  const files = sources.flatMap((s) => [
    join(outDir, s, `${type}.jsonl`),
    join(outDir, s, 'manifest.json'),
  ]);
  if (type === 'quest' && observedFile) files.push(observedFile);
  if (type === 'quest' && questieDir)
    files.push(...questieFiles(questieDir).map((f) => join(questieDir, f.name)));
  return files;
}

/**
 * Normalizes every type found under <inRoot>/out (or `types`) into <outRoot>/store. Returns { types: { <type>:
 * { skipped, ...manifest entry } } }. The store manifest is rewritten after each type, so a killed run keeps the types
 * it finished. `uiMaps` (./maps.mjs uiMapTypes) and `redrawn` (./frames.mjs redrawnMaps) default to the map tables of
 * <inRoot>/out/db2's last run, read from `rawCacheRoot`; null leaves continent points, or points on an old map, standing.
 */
export async function normalize({
  inRoot = join(repoRoot, 'data', 'forever'),
  outRoot = inRoot,
  observedPath,
  questsDir,
  types,
  force = false,
  log = console.log,
  authority = AUTHORITY,
  uiMaps,
  redrawn,
  rawCacheRoot = liveOptions().rawCacheRoot,
} = {}) {
  const outDir = join(inRoot, 'out');
  const storeDir = join(outRoot, 'store');
  mkdirSync(storeDir, { recursive: true });
  const manifestPath = join(storeDir, 'manifest.json');
  const rules = authority.source;
  const fresh = () => ({ version: VERSION, authority: sha256(canonical(rules)), types: {} });
  const manifest = existsSync(manifestPath) ? readJson(manifestPath) : fresh();
  if (manifest.version !== VERSION) Object.assign(manifest, fresh());
  manifest.authority = sha256(canonical(rules));
  const maps =
    uiMaps !== undefined ? uiMaps : loadUiMapTypes({ db2Dir: join(outDir, 'db2'), rawCacheRoot });
  const old = redrawn !== undefined ? redrawn : installedRedrawn(inRoot, { rawCacheRoot });
  if (!maps)
    log(
      'skipped rule=zone-positions reason="no UiMap table from tools/forever/db2.mjs; continent points stand"',
    );
  if (!old?.size)
    log(
      'skipped rule=old-maps reason="no UiMapAssignment table from tools/forever/db2.mjs; points on a zone\'s Classic map stand"',
    );

  const found = discoverInputs(outDir, authority);
  const observedFile = observedPath && existsSync(observedPath) ? observedPath : null;
  const questieDir = questieFiles(questsDir).length ? questsDir : null;
  if ((observedFile || questieDir) && !found.quest) found.quest = [];
  const chosen = Object.keys(found)
    .filter((t) => !types || types.includes(t))
    .sort();
  const result = { types: {} };
  const statsPath = join(storeDir, 'input-stats.json');
  const stats = existsSync(statsPath) ? readJson(statsPath) : {};
  for (const type of chosen) {
    const print = sha256(
      canonical({
        VERSION,
        rules,
        maps: mapsPrint(type, maps, old),
        files: statPrint(
          inputFiles({ type, sources: found[type], outDir, observedFile, questieDir }),
        ),
      }),
    );
    const previous = manifest.types[type];
    if (
      !force &&
      previous &&
      stats[type]?.print === print &&
      stats[type].inputHash === previous.inputHash &&
      existsSync(join(storeDir, `${type}.jsonl`))
    ) {
      log(`skip ${type} inputs unchanged`);
      result.types[type] = { skipped: true, ...previous };
      continue;
    }
    const quest = type === 'quest';
    const observed =
      quest && observedFile
        ? { hash: await hashFile(observedFile), load: () => loadObserved(observedFile) }
        : null;
    const questie =
      quest && questieDir
        ? { hash: await questieHash(questieDir), load: () => loadQuestie(questieDir) }
        : null;
    const { entry, skipped } = await normalizeType({
      type,
      sources: found[type],
      outDir,
      storeDir,
      observed,
      questie,
      previous: manifest.types[type],
      force,
      log,
      authority,
      uiMaps: maps,
      redrawn: old,
    });
    manifest.types[type] = entry;
    manifest.types = sortKeys(manifest.types);
    writeAtomic(manifestPath, `${JSON.stringify(manifest, null, 2)}\n`);
    stats[type] = { print, inputHash: entry.inputHash };
    writeAtomic(statsPath, `${JSON.stringify(sortKeys(stats), null, 2)}\n`);
    result.types[type] = { skipped, ...entry };
  }
  log(
    `done normalize types=${chosen.length} skipped=${Object.values(result.types).filter((t) => t.skipped).length}`,
  );
  return result;
}

function writeAtomic(path, text) {
  const tmp = `${path}.tmp`;
  writeFileSync(tmp, text);
  renameSync(tmp, path);
}

export const defaultPaths = () => ({
  inRoot: join(repoRoot, 'data', 'forever'),
  observedPath: join(repoRoot, 'data', 'observed', 'quests.json'),
  questsDir: join(repoRoot, 'data', 'quests'),
});

/** normalize() options from command-line values (--in, --out, --observed, --quests, --type, --force). */
export function normalizeOptions(values) {
  const d = defaultPaths();
  const inRoot = values.in ?? d.inRoot;
  return {
    inRoot,
    outRoot: values.out ?? inRoot,
    observedPath: values.observed ?? d.observedPath,
    questsDir: values.quests ?? d.questsDir,
    types: values.type ? values.type.split(',') : undefined,
    force: Boolean(values.force),
  };
}

export const NORMALIZE_ARGS = {
  type: { type: 'string' },
  force: { type: 'boolean' },
  in: { type: 'string' },
  out: { type: 'string' },
  observed: { type: 'string' },
  quests: { type: 'string' },
};

if (import.meta.main) {
  try {
    const { values } = parseArgs({ options: NORMALIZE_ARGS });
    await normalize(normalizeOptions(values));
  } catch (error) {
    console.error(`normalize failed code=${error.code ?? 'ERROR'}`, error);
    process.exitCode = 1;
  }
}
