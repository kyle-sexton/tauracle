import { existsSync } from "node:fs";
import { join } from "node:path";
import { parseArgs } from "node:util";

import { printLine } from "../print.mjs";
import { liveOptions, writeAtomic } from "../web.mjs";
import { foreverRoot } from "./build.mjs";
import { spotOf, writeSource } from "./extract/lib.mjs";
import { readJson, recordsIn, typed } from "./lib/jsonl.mjs";

const SOURCE = "eglink";
const couldBeEnglish = (name) => /^[\x20-\x7e]+$/.test(name);
export const BASE = "https://raw.githubusercontent.com/JIVESCORP/eg-link-output-wowf/main/data";
const PRODUCT = "wowf";
const EVERY_BUILD_DATASETS = Object.freeze(["npcs", "quests.enUS", "creatures", "objectives"]);
const NEWEST_BUILD_DATASETS = Object.freeze(["quest_prerequisites"]);
const RECORDS_VERSION = 2;
const WIDE_MAPS = new Set([947, 1414, 1415]);
const CITIES = new Set([1453, 1454, 1455, 1456, 1457, 1458]);
const BESIDE = 3;
const SAME_PLACE_PERCENT = 1;
const beside = (a, b, radius) =>
  a.uiMapId === b.uiMapId && Math.hypot(a.x - b.x, a.y - b.y) <= radius;
const MIN_PLAYERS = 2;
const QUEST_CLASS = '"class":12';
const MADE = /"craft"|"contained-in-item"/;

const buildOrder = (a, b) => Number(a.split(".").at(-1)) - Number(b.split(".").at(-1));
const stampOf = (entry) => `${entry.records}/${entry.sources}@${entry.lastCollectedOn}`;

export function wantedFiles(index) {
  const builds = Object.entries(index?.products?.[PRODUCT] ?? {}).sort(([a], [b]) =>
    buildOrder(a, b),
  );
  const file = (build, dataset, entry) => ({ build, dataset, stamp: stampOf(entry) });
  const every = builds.flatMap(([build, sets]) =>
    EVERY_BUILD_DATASETS.filter((d) => sets[d]).map((d) => file(build, d, sets[d])),
  );
  const last = NEWEST_BUILD_DATASETS.flatMap((d) => {
    const at = builds.filter(([, sets]) => sets[d]).at(-1);
    return at ? [file(at[0], d, at[1][d])] : [];
  });
  return [...every, ...last];
}

const KINDS = { monster: "npc", talkTo: "npc", gameObject: "object" };
const byId = (map) => [...map].sort(([a], [b]) => a - b).map(([id, fields]) => ({ id, fields }));
const ids = (o) => Object.keys(o ?? {}).map(Number);

function addQuestEnd(at, field, quest, kind, id) {
  const record = at("quest", quest);
  record[field] ??= [];
  const list = record[field];
  if (!list.some((e) => e.kind === kind && e.id === id)) list.push({ kind, id });
}

function mergeLevels(fields, seen) {
  const real = seen.filter((n) => n > 0);
  if (!real.length) return;
  const was = fields.extra?.levels ?? [];
  fields.extra = {
    ...fields.extra,
    levels: [Math.min(...was, ...real), Math.max(...was, ...real)],
  };
}

function appendPlaces(list, positions) {
  for (const p of positions ?? []) {
    if (!(p.uiMap > 0) || WIDE_MAPS.has(p.uiMap) || !Number.isFinite(p.mapX)) continue;
    const spot = spotOf(p.uiMap, p.mapX, p.mapY);
    if (!list.some((s) => beside(s, spot, SAME_PLACE_PERCENT))) list.push(spot);
  }
  return list;
}

function appendGained(list, { positions, sources = 0 }) {
  const spots = appendPlaces([], positions);
  const alone = spots.length === 1 && positions.every((p) => !WIDE_MAPS.has(p.uiMap));
  for (const spot of spots) {
    const players = alone ? sources : Math.min(1, sources);
    const was = list.find((s) => beside(s, spot, SAME_PLACE_PERCENT));
    if (was) was.players += players;
    else list.push({ ...spot, players });
  }
}

function ingestQuests(at, data) {
  for (const [id, q] of Object.entries(data.quests ?? {})) {
    const f = at("quest", Number(id));
    Object.assign(f, { name: q.title, level: q.level, minLevel: q.minLevel });
    const wants = (q.objectives ?? []).map((o) => ({
      kind: KINDS[o.type] ?? o.type,
      id: o.objectId,
      count: o.amount,
    }));
    f.extra = { ...f.extra, wants: wants.length ? wants : undefined };
  }
}

function ingestNpcRows(at, kind, rows) {
  for (const [key, row] of Object.entries(rows ?? {})) {
    const id = Number(key);
    const f = at(kind, id);
    if (couldBeEnglish(row.name ?? "")) f.name = row.name;
    if (kind === "npc") mergeLevels(f, row.levels ?? []);
    const spawns = appendPlaces(f.spawns ?? [], row.positions);
    if (spawns.length) f.spawns = spawns;
    for (const quest of ids(row.offers)) addQuestEnd(at, "starts", quest, kind, id);
    for (const quest of ids(row.takes)) addQuestEnd(at, "ends", quest, kind, id);
  }
}

function ingestObjectives(moves, data) {
  for (const [id, rows] of Object.entries(data.quests ?? {})) {
    const of = moves.get(Number(id)) ?? moves.set(Number(id), {}).get(Number(id));
    for (const [n, row] of Object.entries(rows)) {
      of[n] ??= { at: [] };
      const was = of[n];
      Object.assign(was, {
        kind: KINDS[row.type] ?? row.type,
        required: row.required ?? was.required,
      });
      appendGained(was.at, { ...row, positions: row.positions ?? [] });
    }
  }
}

function ingestDataset(at, moves, dataset, data) {
  if (dataset === "quests.enUS") ingestQuests(at, data);
  else if (dataset === "npcs") {
    ingestNpcRows(at, "npc", data.npcs);
    ingestNpcRows(at, "object", data.objects);
  } else if (dataset === "creatures") {
    for (const [id, c] of Object.entries(data.creatures ?? {}))
      mergeLevels(at("npc", Number(id)), Array.isArray(c.levels) ? c.levels : ids(c.levels));
  } else if (dataset === "objectives") ingestObjectives(moves, data);
  else if (dataset === "quest_prerequisites") {
    for (const [id, q] of Object.entries(data.quests ?? {})) {
      const f = at("quest", Number(id));
      f.extra = { ...f.extra, doneBefore: { quests: q.before ?? [], characters: q.characters } };
    }
  }
}

function attachObjectiveMoves(out, moves) {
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
}

export function recordsOf(files) {
  const out = { quest: new Map(), npc: new Map(), object: new Map() };
  const at = (type, id) => out[type].get(id) ?? out[type].set(id, {}).get(id);
  const moves = new Map();
  for (const { dataset, data } of files) ingestDataset(at, moves, dataset, data);
  attachObjectiveMoves(out, moves);
  const order = (a, b) => (a.kind < b.kind ? -1 : a.kind > b.kind ? 1 : a.id - b.id);
  for (const f of out.quest.values()) for (const k of ["starts", "ends"]) f[k]?.sort(order);
  for (const map of Object.values(out))
    for (const [id, f] of map) if (!Object.keys(f).length) map.delete(id);
  return Object.fromEntries(Object.entries(out).map(([type, map]) => [type, byId(map)]));
}

function loadQuestItemSets(outDir) {
  const questItems = new Set(
    recordsIn(join(outDir, "..", "wowhead-list", "item.jsonl"), {
      wanted: (l) => l.includes(QUEST_CLASS),
    })
      .filter((r) => r.fields.class === 12)
      .map((r) => r.id),
  );
  const made = new Set(
    recordsIn(join(outDir, "..", "wowhead-page", "item.jsonl"), { wanted: (l) => MADE.test(l) })
      .filter(
        ({ id, fields }) =>
          questItems.has(id) &&
          (fields.sources?.some((s) => s.kind === "craft") ||
            fields.extra?.otherSources?.some((s) => s.view === "contained-in-item")),
      )
      .map((r) => r.id),
  );
  return { questItems, made };
}

function isSkippedQuestItem(want, questItems, made) {
  return (
    want.kind === "item" &&
    (!questItems.has(want.id) ||
      made.has(want.id) ||
      new Set(want.at?.map((p) => p.uiMapId)).size > 1)
  );
}

function placesForQuest(fields, { spawns, questItems, made }) {
  const ends = [...(fields.starts ?? []), ...(fields.ends ?? [])].flatMap(
    (e) => spawns.get(`${e.kind}:${e.id}`) ?? [],
  );
  const places = {};
  for (const want of ends.length ? (fields.extra?.wants ?? []) : []) {
    if (isSkippedQuestItem(want, questItems, made)) continue;
    const at = (want.at ?? []).filter(
      (p) =>
        p.players >= MIN_PLAYERS &&
        !ends.some((e) => beside(e, p, BESIDE)) &&
        (!CITIES.has(p.uiMapId) || ends.some((e) => e.uiMapId === p.uiMapId)),
    );
    if (at.length)
      places[`${want.kind}:${want.id}`] = at.map((p) => ({
        uiMapId: p.uiMapId,
        x: Math.round(p.x * 100) / 1e4,
        y: Math.round(p.y * 100) / 1e4,
      }));
  }
  return places;
}

export function objectivePlaces(outDir = join(foreverRoot, "out", SOURCE)) {
  if (!existsSync(join(outDir, "quest.jsonl"))) return null;
  const rows = (type) => recordsIn(join(outDir, `${type}.jsonl`));
  const spawns = new Map(
    ["npc", "object"].flatMap((type) =>
      rows(type).map((r) => [`${type}:${r.id}`, r.fields.spawns ?? []]),
    ),
  );
  const { questItems, made } = loadQuestItemSets(outDir);
  const checkedAt = readJson(join(outDir, "manifest.json"), {}).ranAt ?? null;
  const found = new Map();
  for (const { id, fields } of rows("quest")) {
    const order = (fields.extra?.wants ?? []).map((w) =>
      /^areaTrigger/.test(w.kind) ? "event" : `${w.kind}:${w.id}`,
    );
    const wants = order.filter((k) => k.startsWith("item:")).map((k) => Number(k.slice(5)));
    const places = placesForQuest(fields, { spawns, questItems, made });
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

export async function collect({
  plain,
  root = foreverRoot,
  now = () => new Date(),
  log = printLine,
}) {
  const statePath = join(root, "state", "eglink.json");
  const state = readJson(statePath, { files: {} });
  const answer = await plain(`${BASE}/index.json`);
  if (answer.status !== 200) throw typed("EGLINK_INDEX", `eglink index: HTTP ${answer.status}`);
  const files = wantedFiles(JSON.parse(answer.text));
  const changed = [];
  const failed = [];
  for (const { build, dataset, stamp } of files) {
    const key = `${build}/${dataset}`;
    const path = join(root, "raw", "eglink", build, `${dataset}.json`);
    if (state.files[key] === stamp && existsSync(path)) continue;
    const res = await plain(`${BASE}/${PRODUCT}/${build}/${dataset}.json`).catch((error) => ({
      status: error.code ?? "NETWORK",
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
  const manifest = readJson(join(root, "out", SOURCE, "manifest.json"), null);
  let counts = null;
  if (changed.length || state.version !== RECORDS_VERSION || !manifest) {
    const kept = files
      .map((f) => ({ ...f, path: join(root, "raw", "eglink", f.build, `${f.dataset}.json`) }))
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
    `${JSON.stringify({ ...state, version: RECORDS_VERSION, checkedAt: now().toISOString() }, null, 2)}\n`,
  );
  log(
    `done source=${SOURCE} build=${build} files=${files.length} changed=${changed.length} failed=${failed.length}${
      counts
        ? ` ${Object.entries(counts)
            .map(([t, n]) => `${t}=${n}`)
            .join(" ")}`
        : " records=unchanged"
    }`,
  );
  return { build, changed, failed, counts };
}

if (import.meta.main) {
  const { values } = parseArgs({ options: { out: { type: "string" } } });
  const { failed } = await collect({
    plain: liveOptions({}).plain,
    ...(values.out ? { root: values.out } : {}),
  });
  if (failed.length) process.exitCode = 1;
}
