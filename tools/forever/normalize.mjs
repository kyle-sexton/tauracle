import { createHash } from "node:crypto";
import { once } from "node:events";
import {
  createWriteStream,
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  renameSync,
  rmSync,
  statSync,
} from "node:fs";
import { join } from "node:path";
import { parseArgs } from "node:util";

import { repoRoot } from "../config.mjs";
import { byCodeUnit } from "../order.mjs";
import { printLine } from "../print.mjs";
import { FACTIONS, questDataDir } from "../route.mjs";
import { liveOptions, writeAtomic } from "../web.mjs";
import { foreverRoot } from "./build.mjs";
import { mergeFlights } from "./flights.mjs";
import { installedRedrawn, withoutEraCopies } from "./frames.mjs";
import {
  canonical,
  hashFile,
  hashJsonl,
  readJson,
  readJsonl,
  sha256,
  sortKeys,
  typed,
} from "./lib/jsonl.mjs";
import { loadUiMapTypes, WIDE_ONLY, zonePositions } from "./maps.mjs";
import { compareKeys } from "./values.mjs";
import { bySourceRank, decide, loadAuthority, orderOf, ruleFor } from "./vet.mjs";

const VERSION = 9;
const MISSING_CAP = 1000;
const UNRESOLVED_EXAMPLES = 5;
const AUTHORITY = loadAuthority();
const PROGRESS_EVERY = 10000;

const bump = (counts, key) => {
  counts[key] = (counts[key] ?? 0) + 1;
};
const total = (counts) => Object.values(counts).reduce((a, b) => a + b, 0);

export const precedenceFor = (type, field, authority = AUTHORITY) =>
  orderOf(ruleFor(authority, type, field));

function flatFields(fields) {
  const out = {};
  for (const [k, v] of Object.entries(fields ?? {})) {
    if (k === "extra" && v && typeof v === "object" && !Array.isArray(v)) {
      for (const [ek, ev] of Object.entries(v)) if (ev !== undefined) out[`extra.${ek}`] = ev;
    } else if (v !== undefined) out[k] = v;
  }
  return out;
}

const UNSEEN = "foreverdb-unseen";
const bySeen = (bySource) =>
  Object.fromEntries(
    Object.entries(bySource).map(([s, f]) => [
      s === "foreverdb" && !f?.seenInForever ? UNSEEN : s,
      f,
    ]),
  );

const isPositions = (v) =>
  Array.isArray(v) && v.length > 0 && v.every((p) => Number.isFinite(p?.uiMapId));
const POSITIONS = { pointsOf: (v) => v, withPoints: (_, points) => points };

function zonedValues(values, uiMaps) {
  const lists = Object.entries(values).filter(([, v]) => isPositions(v));
  if (!uiMaps || !lists.length) return { values, wideOnly: new Set() };
  const z = zonePositions(Object.fromEntries(lists), uiMaps, POSITIONS);
  return { values: { ...values, ...z.candidates }, wideOnly: z.wideOnly };
}

const ERA_SOURCES = new Set(["wowhead-page", "wowhead-tooltip", "gatherlite"]);
const PLACED_TYPES = new Set(["npc", "object"]);

function inForeverFrame(flat, redrawn) {
  const lists = Object.entries(flat).filter(([, f]) => Array.isArray(f.spawns));
  if (!redrawn?.size || lists.length === 0) return flat;
  const others = lists.filter(([s]) => !ERA_SOURCES.has(s)).flatMap(([, f]) => f.spawns);
  const known = [...others, ...Object.values(flat).flatMap((f) => f["extra.seen"]?.at ?? [])];
  const out = { ...flat };
  for (const [s, f] of lists.filter(([s]) => ERA_SOURCES.has(s)))
    out[s] = { ...f, spawns: withoutEraCopies(f.spawns, known, redrawn) };
  return out;
}

function mergeField(name, ctx) {
  const {
    type,
    flat,
    authority,
    uiMaps,
    fields,
    extra,
    sources,
    conflicts,
    formatOnly,
    unresolved,
    lowConfidence,
  } = ctx;
  const rule = ruleFor(authority, type, name.startsWith("extra.") ? name.slice(6) : name);
  const all = Object.keys(flat).filter((s) => name in flat[s]);
  const zoned = zonedValues(Object.fromEntries(all.map((s) => [s, flat[s][name]])), uiMaps);
  const given = zoned.values;
  const { kinds, keys } =
    all.length === 1
      ? { kinds: [""], keys: [""] }
      : compareKeys(
          name,
          all.map((s) => given[s]),
        );
  const at = Object.fromEntries(all.map((s, i) => [s, i]));
  const compare = (a, b) =>
    kinds[at[a]] === kinds[at[b]] ? keys[at[a]] !== keys[at[b]] : undefined;
  const d = decide(rule, Object.fromEntries(all.map((s) => [s, { value: given[s] }])), compare);
  if (!d) return;
  const { winner } = d;
  if (d.unresolved) {
    unresolved[name] = Object.fromEntries(d.ranked.map((s) => [s, flat[s][name]]));
  } else {
    const value = given[winner];
    if (name.startsWith("extra.")) extra[name.slice(6)] = value;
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
  } else if (
    comparable.length > 1 &&
    new Set(comparable.map((s) => canonical(given[s]))).size > 1
  ) {
    formatOnly.push(name);
  }
}

function applyMergedFlights(flights, { extra, sources, unresolved, conflicts }) {
  if (!flights) return;
  extra.flightSeconds = flights.seconds;
  sources["extra.flightSeconds"] = flights.from.join("+");
  delete unresolved["extra.flightSeconds"];
  const given = conflicts.findIndex((c) => c.field === "extra.flightSeconds");
  if (given >= 0) conflicts.splice(given, 1);
  if (Object.keys(flights.differ).length)
    conflicts.push({ field: "extra.flightSeconds", values: flights.differ });
}

export function mergeEntity(type, id, bySource, options = {}) {
  const { authority = AUTHORITY, uiMaps = null, redrawn = null } = options;
  const flat = inForeverFrame(
    Object.fromEntries(Object.entries(bySeen(bySource)).map(([s, f]) => [s, flatFields(f)])),
    redrawn,
  );
  const names = [...new Set(Object.values(flat).flatMap((f) => Object.keys(f)))].sort(byCodeUnit);
  const ctx = {
    type,
    flat,
    authority,
    uiMaps,
    fields: {},
    extra: {},
    sources: {},
    conflicts: [],
    formatOnly: [],
    unresolved: {},
    lowConfidence: {},
  };
  for (const name of names) mergeField(name, ctx);
  const flights = mergeFlights(flat, bySourceRank(ruleFor(authority, type, "flightSeconds")));
  applyMergedFlights(flights, ctx);
  if (Object.keys(ctx.extra).length) ctx.fields.extra = ctx.extra;
  const unresolvedFields = Object.keys(ctx.unresolved);
  const lowConfidenceFields = Object.keys(ctx.lowConfidence);
  const record = {
    id,
    type,
    fields: ctx.fields,
    sources: ctx.sources,
    conflicts: ctx.conflicts,
    ...(unresolvedFields.length ? { unresolved: ctx.unresolved } : {}),
    ...(lowConfidenceFields.length ? { lowConfidence: ctx.lowConfidence } : {}),
    ...(flights && Object.keys(flights.only).length
      ? { singleSource: { "extra.flightSeconds": flights.only } }
      : {}),
  };
  return {
    record,
    conflictFields: ctx.conflicts.map((c) => c.field),
    formatOnlyFields: ctx.formatOnly,
    unresolvedFields,
    lowConfidenceFields,
  };
}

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

const GAME_KINDS = { monster: "npc" };
const QUESTIE_KINDS = { creature: "npc", killcredit: "npc" };
const percent = (n) => Number((n * 100).toFixed(2));

function fromObserved(entry) {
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
      ...(o.id == null ? {} : { id: o.id }),
      ...(o.name ? { text: o.name } : {}),
    })),
    extra: { flags: row.flags, special: row.special, sort: row.sort },
  };
  return JSON.parse(JSON.stringify(fields));
}

function loadObserved(path) {
  if (!path || !existsSync(path)) return null;
  const text = readFileSync(path, "utf8");
  const records = Object.values(JSON.parse(text))
    .map((e) => ({ id: Number(e.questId), fields: fromObserved(e) }))
    .sort((a, b) => a.id - b.id);
  return { records, hash: sha256(text) };
}

const mapNames = (dir) =>
  existsSync(dir)
    ? readdirSync(dir)
        .filter((f) => /^\d+\.json$/.test(f))
        .sort((a, b) => Number.parseInt(a, 10) - Number.parseInt(b, 10))
    : [];

function questieFiles(dir) {
  if (!dir || !existsSync(dir)) return [];
  const own = FACTIONS.flatMap((faction) =>
    mapNames(questDataDir(dir, faction)).map((f) => ({ faction, name: `${faction}/${f}` })),
  );
  return own.length ? own : mapNames(dir).map((name) => ({ faction: "", name }));
}

export function factionFields(byFaction) {
  const factions = Object.keys(byFaction);
  const flats = factions.map((f) => flatFields(byFaction[f]));
  const names = [...new Set(flats.flatMap((x) => Object.keys(x)))];
  const shares = new Set(
    names.filter((name) => {
      const first = canonical(flats[0][name]);
      return flats.every((x) => canonical(x[name]) === first);
    }),
  );
  const alike = (name) => shares.has(name);
  const nest = (flat) => {
    const out = {};
    for (const [k, v] of Object.entries(flat)) {
      if (k.startsWith("extra.")) {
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

function loadQuestie(dir) {
  const files = questieFiles(dir);
  if (!files.length) return null;
  const hash = createHash("sha256");
  const byId = new Map();
  for (const { faction, name } of files) {
    const text = readFileSync(join(dir, name), "utf8");
    hash.update(`${name}\n${sha256(text)}\n`);
    for (const row of JSON.parse(text).quests ?? []) {
      const rows = byId.get(row.id) ?? byId.set(row.id, {}).get(row.id);
      rows[faction] ??= fromQuestie(row);
    }
  }
  const fields = (rows) => ("" in rows ? rows[""] : factionFields(rows));
  const records = [...byId]
    .map(([id, rows]) => ({ id, fields: fields(rows) }))
    .sort((a, b) => a.id - b.id);
  return { records, hash: hash.digest("hex") };
}

async function questieHash(dir) {
  const hash = createHash("sha256");
  for (const { name } of questieFiles(dir))
    hash.update(`${name}\n${await hashFile(join(dir, name))}\n`);
  return hash.digest("hex");
}

function discoverInputs(outDir, authority = AUTHORITY) {
  const types = {};
  if (!existsSync(outDir)) return types;
  for (const source of readdirSync(outDir, { withFileTypes: true })
    .filter((d) => d.isDirectory())
    .map((d) => d.name)) {
    for (const file of readdirSync(join(outDir, source)).filter((f) => f.endsWith(".jsonl"))) {
      const type = file.slice(0, -6);
      types[type] ??= [];
      types[type].push(source);
    }
  }
  for (const list of Object.values(types)) list.sort(bySourceRank(ruleFor(authority, "*", "*")));
  return types;
}

function sourceManifest(outDir, source) {
  const path = join(outDir, source, "manifest.json");
  try {
    return readJson(path, null);
  } catch {
    return null;
  }
}

function joinFields(prior, next) {
  if (!prior) return next;
  const extra = { ...prior.extra, ...next.extra };
  return { ...prior, ...next, ...(Object.keys(extra).length ? { extra } : {}) };
}

async function advanceStream(s, id) {
  const next = await s.it.next();
  if (next.done) return false;
  const nextId = next.value.id;
  if (!Number.isInteger(nextId))
    throw typed("BAD_RECORD", `${s.source} ${s.type}: record without an integer id after ${id}`);
  if (nextId <= id)
    throw typed(
      "UNSORTED",
      `${s.source} ${s.type}: id ${nextId} after ${id}; inputs must be sorted by id with no repeats`,
    );
  s.head = next.value;
  return true;
}

async function* mergeStreams(streams) {
  const live = [];
  for (const s of streams) {
    const it = s.records[Symbol.asyncIterator]();
    const next = await it.next();
    if (!next.done) live.push({ ...s, it, head: next.value, prev: Number.NEGATIVE_INFINITY });
  }
  while (live.length) {
    const id = Math.min(...live.map((s) => s.head.id));
    const bySource = {};
    for (let i = live.length - 1; i >= 0; i -= 1) {
      const s = live[i];
      if (s.head.id !== id) continue;
      bySource[s.source] = joinFields(bySource[s.source], s.head.fields ?? {});
      s.prev = id;
      if (!(await advanceStream(s, id))) live.splice(i, 1);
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
      throw typed("BAD_RECORD", `${source} ${type}: record without an integer id`);
    yield r;
  }
}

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

function tallyEntityStats(stats, id, bySource, merged) {
  for (const f of merged.lowConfidenceFields) bump(stats.lowConfidence, f);
  const from = Object.keys(bySource);
  stats.collected += 1;
  for (const s of from) bump(stats.bySource, s);
  if (from.length === 1) {
    stats.singleSource += 1;
    bump(stats.singleSourceBy, from[0]);
  }
  if (!from.includes("db2")) stats.notInClient += 1;
  for (const f of merged.conflictFields) bump(stats.conflicts, f);
  if (merged.conflictFields.length) stats.conflictRecords += 1;
  for (const f of merged.formatOnlyFields) bump(stats.formatOnly, f);
  for (const f of merged.unresolvedFields) {
    bump(stats.unresolved, f);
    stats.unresolvedIds[f] ??= [];
    const ids = stats.unresolvedIds[f];
    if (ids.length < UNRESOLVED_EXAMPLES) ids.push(id);
  }
}

async function writeMergedType({ type, streams, storeDir, authority, uiMaps, redrawn, want, log }) {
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
  const out = createWriteStream(tmp, { encoding: "utf8" });
  try {
    for await (const { id, bySource } of mergeStreams(streams)) {
      const merged = mergeEntity(type, id, bySource, { authority, uiMaps, redrawn });
      if (!out.write(`${storeLine(merged.record)}\n`)) await once(out, "drain");
      tallyEntityStats(stats, id, bySource, merged);
      want.delete(id);
      if (stats.collected % PROGRESS_EVERY === 0) log(`progress ${type} done=${stats.collected}`);
    }
  } catch (error) {
    out.destroy();
    await once(out, "close");
    rmSync(tmp, { force: true });
    throw error;
  }
  out.end();
  await once(out, "finish");
  renameSync(tmp, join(storeDir, `${type}.jsonl`));
  return stats;
}

async function computeTypeInputs({ type, sources, outDir, manifests, observed, questie, canSkip }) {
  const inputs = {};
  for (const s of sources)
    inputs[s] = {
      lines: canSkip ? await hashJsonl(join(outDir, s, `${type}.jsonl`)) : null,
      manifest: sha256(canonical(manifests[s]?.types?.[type] ?? null)),
    };
  const fileKey = (s) => (sources.includes(s) ? `${s}:file` : s);
  if (observed) inputs[fileKey("observed")] = { lines: canSkip ? await observed.hash() : null };
  if (questie) inputs[fileKey("questie")] = { lines: canSkip ? await questie.hash() : null };
  return { inputs, fileKey };
}

function openTypeStreams({ type, sources, outDir, observed, questie }) {
  const hashes = {};
  const streams = sources.map((s) => {
    hashes[s] = createHash("sha256");
    return {
      source: s,
      type,
      records: checked(readJsonl(join(outDir, s, `${type}.jsonl`), { hash: hashes[s] }), s, type),
    };
  });
  const loaded = { observed: observed?.load(), questie: questie?.load() };
  for (const [s, data] of Object.entries(loaded))
    if (data) streams.push({ source: s, type, records: fromArray(data.records) });
  return { hashes, streams, loaded };
}

function buildTypeManifestEntry({ type, sources, manifests, stats, want, inputs, inputHash }) {
  const expectedBy = Object.fromEntries(
    Object.entries(manifests)
      .map(([s, m]) => [s, m?.types?.[type]?.expected])
      .filter(([, n]) => Number.isFinite(n)),
  );
  const expected = Object.keys(expectedBy).length ? Math.max(...Object.values(expectedBy)) : null;
  const missingIds = [...want.keys()].sort((a, b) => a - b);
  return {
    inputHash,
    inputs,
    expected,
    expectedBy,
    ...stats,
    notInClient: sources.includes("db2") ? stats.notInClient : null,
    hiddenInClient: Number.isFinite(manifests.db2?.types?.[type]?.hiddenInClient)
      ? manifests.db2.types[type].hiddenInClient
      : null,
    missing: missingIds.slice(0, MISSING_CAP).map((id) => ({ id, reasons: want.get(id) })),
    missingCount: Math.max(missingIds.length, expected === null ? 0 : expected - stats.collected),
  };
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
  maps,
  uiMaps,
  redrawn,
}) {
  const rules = authority.source;
  const manifests = Object.fromEntries(sources.map((s) => [s, sourceManifest(outDir, s)]));
  const canSkip = !force && previous && existsSync(join(storeDir, `${type}.jsonl`));
  const { inputs, fileKey } = await computeTypeInputs({
    type,
    sources,
    outDir,
    manifests,
    observed,
    questie,
    canSkip,
  });
  const hashInputs = () => sha256(canonical({ VERSION, rules, maps, inputs }));
  if (canSkip && previous.inputHash === hashInputs()) {
    log(`skip ${type} inputs unchanged (same content)`);
    return { entry: previous, skipped: true };
  }

  const { hashes, streams, loaded } = openTypeStreams({ type, sources, outDir, observed, questie });
  const want = namedMissing(manifests, type);
  const stats = await writeMergedType({
    type,
    streams,
    storeDir,
    authority,
    uiMaps,
    redrawn,
    want,
    log,
  });

  for (const s of sources) inputs[s].lines = hashes[s].digest("hex");
  for (const [s, data] of Object.entries(loaded))
    if (data) inputs[fileKey(s)] = { lines: data.hash };
  const entry = buildTypeManifestEntry({
    type,
    sources,
    manifests,
    stats,
    want,
    inputs,
    inputHash: hashInputs(),
  });
  log(
    `done ${type} collected=${entry.collected} expected=${entry.expected ?? "?"} missing=${entry.missingCount} single=${entry.singleSource} conflicts=${entry.conflictRecords} formatOnly=${total(entry.formatOnly)} unresolved=${total(entry.unresolved)} lowConfidence=${total(entry.lowConfidence)}`,
  );
  return { entry, skipped: false };
}

const mapsPrint = (type, uiMaps, redrawn) =>
  uiMaps
    ? [uiMaps.fingerprint, ...(PLACED_TYPES.has(type) ? (redrawn ?? []) : [])].join(";")
    : null;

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
      .join("\n"),
  );
}

function inputFiles({ type, sources, outDir, observedFile, questieDir }) {
  const files = sources.flatMap((s) => [
    join(outDir, s, `${type}.jsonl`),
    join(outDir, s, "manifest.json"),
  ]);
  if (type === "quest" && observedFile) files.push(observedFile);
  if (type === "quest" && questieDir)
    files.push(...questieFiles(questieDir).map((f) => join(questieDir, f.name)));
  return files;
}

async function normalizeChosenType(type, ctx) {
  const {
    found,
    outDir,
    storeDir,
    observedFile,
    questieDir,
    maps,
    old,
    rules,
    manifest,
    manifestPath,
    stats,
    statsPath,
    force,
    log,
    authority,
  } = ctx;
  const mapsText = mapsPrint(type, maps, old);
  const print = sha256(
    canonical({
      VERSION,
      rules,
      maps: mapsText,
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
    return { skipped: true, ...previous };
  }
  const quest = type === "quest";
  const observed =
    quest && observedFile
      ? { hash: () => hashFile(observedFile), load: () => loadObserved(observedFile) }
      : null;
  const questie =
    quest && questieDir
      ? { hash: () => questieHash(questieDir), load: () => loadQuestie(questieDir) }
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
    maps: mapsText,
    uiMaps: maps,
    redrawn: old,
  });
  manifest.types[type] = entry;
  manifest.types = sortKeys(manifest.types);
  writeAtomic(manifestPath, `${JSON.stringify(manifest, null, 2)}\n`);
  stats[type] = { print, inputHash: entry.inputHash };
  writeAtomic(statsPath, `${JSON.stringify(sortKeys(stats), null, 2)}\n`);
  return { skipped, ...entry };
}

export async function normalize({
  inRoot = foreverRoot,
  outRoot = inRoot,
  observedPath,
  questsDir,
  types,
  force = false,
  log = printLine,
  authority = AUTHORITY,
  uiMaps,
  redrawn,
  rawCacheRoot = liveOptions().rawCacheRoot,
} = {}) {
  const outDir = join(inRoot, "out");
  const storeDir = join(outRoot, "store");
  mkdirSync(storeDir, { recursive: true });
  const manifestPath = join(storeDir, "manifest.json");
  const rules = authority.source;
  const fresh = () => ({ version: VERSION, authority: sha256(canonical(rules)), types: {} });
  const manifest = readJson(manifestPath, fresh());
  if (manifest.version !== VERSION) Object.assign(manifest, fresh());
  manifest.authority = sha256(canonical(rules));
  const maps =
    uiMaps === undefined ? loadUiMapTypes({ db2Dir: join(outDir, "db2"), rawCacheRoot }) : uiMaps;
  const old = redrawn === undefined ? installedRedrawn(inRoot, { rawCacheRoot }) : redrawn;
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
    .sort(byCodeUnit);
  const result = { types: {} };
  const statsPath = join(storeDir, "input-stats.json");
  const stats = readJson(statsPath, {});
  const ctx = {
    found,
    outDir,
    storeDir,
    observedFile,
    questieDir,
    maps,
    old,
    rules,
    manifest,
    manifestPath,
    stats,
    statsPath,
    force,
    log,
    authority,
  };
  for (const type of chosen) result.types[type] = await normalizeChosenType(type, ctx);
  log(
    `done normalize types=${chosen.length} skipped=${Object.values(result.types).filter((t) => t.skipped).length}`,
  );
  return result;
}

const defaultPaths = () => ({
  inRoot: foreverRoot,
  observedPath: join(repoRoot, "data", "observed", "quests.json"),
  questsDir: join(repoRoot, "data", "quests"),
});

export function normalizeOptions(values) {
  const d = defaultPaths();
  const inRoot = values.in ?? d.inRoot;
  return {
    inRoot,
    outRoot: values.out ?? inRoot,
    observedPath: values.observed ?? d.observedPath,
    questsDir: values.quests ?? d.questsDir,
    types: values.type ? values.type.split(",") : undefined,
    force: Boolean(values.force),
  };
}

export const NORMALIZE_ARGS = {
  type: { type: "string" },
  force: { type: "boolean" },
  in: { type: "string" },
  out: { type: "string" },
  observed: { type: "string" },
  quests: { type: "string" },
};

if (import.meta.main) {
  try {
    const { values } = parseArgs({ options: NORMALIZE_ARGS });
    await normalize(normalizeOptions(values));
  } catch (error) {
    console.error(`normalize failed code=${error.code ?? "ERROR"}`, error);
    process.exitCode = 1;
  }
}
