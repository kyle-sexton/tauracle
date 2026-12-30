import { existsSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { parseArgs } from "node:util";

import { addonRoot, configPath, localConfig, repoRoot } from "./config.mjs";
import { maxPagesArg, questIdArg } from "./consensus-args.mjs";
import {
  areaMap,
  byKindId,
  itemSources,
  NotFoundError,
  ParseError,
  parseListviews,
  parseMapperData,
  parseQuestPage,
  parseTooltip,
  pct,
  round,
} from "./consensus-wowhead.mjs";
import { foreverRoot } from "./forever/build.mjs";
import { objectivePlaces } from "./forever/eglink.mjs";
import { loadEvidence, placedBySources } from "./forever/evidence.mjs";
import { questAnswers } from "./forever/foreverdb.mjs";
import { installedRedrawn, share, withoutEraCopies } from "./forever/frames.mjs";
import { readJson } from "./forever/lib/jsonl.mjs";
import { withRunLock } from "./forever/lib/runlock.mjs";
import { loadUiMapTypes, WIDE_ONLY, zonePositions } from "./forever/maps.mjs";
import { sameValue, textKey } from "./forever/values.mjs";
import { loadAuthority, ruleFor, decide as vet } from "./forever/vet.mjs";
import { printLine } from "./print.mjs";
import { compileInstalled, readQuestData, routeQuestIds } from "./route.mjs";
import { failureClass, fetchPage, liveOptions, rawBody, slug, writeAtomic } from "./web.mjs";

export const SOURCES = Object.freeze({
  learned: "learned",
  game: "observed",
  wowhead: "wowhead-page",
  questie: "questie",
  foreverdb: "foreverdb",
  players: "eglink",
});
const UNSEEN = "foreverdb-unseen";
const CONSENSUS_NAME = {
  ...Object.fromEntries(Object.entries(SOURCES).map(([k, v]) => [v, k])),
  [UNSEEN]: "foreverdb",
};
const authorityName = (source, candidate) =>
  source === "foreverdb" && !candidate.seen ? UNSEEN : SOURCES[source];
const AUTHORITY = loadAuthority();

const RADIUS = 3;
const MAX_SOURCE_PAGES = 3;
const PROGRESS_EVERY = 50;
export const RETRY_DAYS = 7;
const STOPPED =
  /--cache-only|--dry-run|at or below the floor|budget of \d+ credits is spent|daily cap of \d+ credits is spent|firecrawl credit check failed|could not take .*\.lock/;
const NOT_FOUND_CODE = /^(HTTP_404|HTTP_410|NOT_FOUND)$/;
const portableReason = (reason) =>
  reason
    .replace(/(?<![A-Za-z])[A-Za-z]:[\\/][^\s'"]*/g, (p) => p.split(/[\\/]/).at(-1))
    .replace(/(^|[\s'"(])\/(?:[^\s'"/]+\/)+([^\s'"/]+)/g, "$1$2")
    .replaceAll(`${WOWHEAD}/`, "");

const WOWHEAD = "https://www.wowhead.com/forever";
const pageId = (url) => (url.startsWith(`${WOWHEAD}/`) ? url.slice(WOWHEAD.length + 1) : null);
const DAY = 86400000;
const TOOLTIP = "https://nether.wowhead.com/forever/tooltip/quest";
const FOREVERDB = "https://api.foreverdb.net/api/v1/quests";

export {
  areaMap,
  itemSources,
  NotFoundError,
  ParseError,
  parseListviews,
  parseMapperData,
  parseQuestPage,
  parseTooltip,
};

const fdbPoint = (end) => {
  const e = end.location && typeof end.location === "object" ? end.location : end;
  const uiMapId = e.uiMapId ?? e.uiMapID ?? e.mapId;
  if (!Number.isFinite(uiMapId) || !Number.isFinite(e.x) || !Number.isFinite(e.y)) return [];
  return e.x > 1 || e.y > 1
    ? [pct([e.x, e.y], uiMapId)]
    : [{ uiMapId, x: round(e.x), y: round(e.y) }];
};
const fdbEnd = (list) => {
  const e = (Array.isArray(list) ? list : list ? [list] : [])[0];
  const id = e?.id ?? e?.npcId ?? e?.objectId;
  if (!Number.isFinite(id)) return null;
  const type = e.type ?? e.kind ?? "";
  const kind =
    e.objectId !== undefined || /object/i.test(type)
      ? "object"
      : /^item$/i.test(type)
        ? "item"
        : "npc";
  return {
    kind,
    id,
    ...(typeof e.name === "string" && e.name && { name: e.name }),
    points: fdbPoint(e),
  };
};

export function parseForeverDb(json) {
  let data;
  try {
    data = JSON.parse(json);
  } catch {
    throw new ParseError("ForeverDB response is not JSON");
  }
  const r = data?.data ?? data?.quest ?? data ?? {};
  const flag = [r.seenInForever, r.knownInForever, r.seen, r.observed].find(
    (v) => typeof v === "boolean",
  );
  const source = typeof r.source === "string" ? r.source : "";
  const seen =
    flag ?? (/classic|cmangos/i.test(source) ? false : /forever/i.test(source) ? true : null);
  return { seen, start: fdbEnd(r.starts ?? r.start), end: fdbEnd(r.ends ?? r.end) };
}

const QUESTIE_KINDS = { creature: "npc", killcredit: "npc" };
const GAME_KINDS = { monster: "npc" };
const norm = textKey;
const sameName = (a, b) => sameValue("name", a ?? "", b ?? "");
const objectiveKey = (o) => `${o.kind}:${o.id}`;
const points = (list) =>
  (list ?? [])
    .filter((p) => Number.isFinite(p.uiMapId))
    .map((p) => ({ uiMapId: p.uiMapId, x: round(p.x), y: round(p.y) }));

function fromQuestie(row) {
  const objectives = (row.objectives ?? []).map((o) => ({
    kind: QUESTIE_KINDS[o.kind] ?? o.kind,
    id: o.id ?? null,
    name: o.name ?? o.text ?? "",
    ...(o.kind === "killcredit" && o.npcs?.length && { group: o.npcs }),
  }));
  const locations = {};
  const sources = {};
  for (const o of row.objectives ?? []) {
    if (o.id == null) continue;
    const key = objectiveKey({ kind: QUESTIE_KINDS[o.kind] ?? o.kind, id: o.id });
    if (o.points?.length) locations[key] = points(o.points);
    if (o.kind === "item" && o.npcs?.length)
      sources[o.id] = o.npcs.map((id) => ({ kind: "npc", id })).sort(byKindId);
  }
  const end = (list, givers) =>
    list?.length
      ? { kind: null, id: null, points: points(list), ...(givers?.length && { givers }) }
      : undefined;
  return {
    objectives,
    start: end(row.starts, row.starters),
    end: end(row.ends, row.finishers),
    locations,
    itemSources: sources,
    sourceItems: row.sourceItems ?? [],
    vendorItems: row.vendorItems ?? [],
    given: row.given ?? null,
  };
}

async function questieSourceItems(addonsDir) {
  const { loadQuestieDB } = await import("./questie.mjs");
  const { globalAsJson } = await import("./lua.mjs");
  const { lua } = await loadQuestieDB(addonsDir, { faction: "Horde" });
  try {
    await lua.doString(`__s = {} local Q, I = LibQuestieDB.Quest, LibQuestieDB.Item for _, id in ipairs(Q.GetAllIds()) do
      local list, sold = {}, {} local one = Q.Get(id, "sourceItemId") if type(one) == "number" and one > 0 then list[#list + 1] = one end
      for _, it in ipairs(Q.Get(id, "requiredSourceItems") or {}) do list[#list + 1] = it end
      for _, it in ipairs((Q.Get(id, "objectives") or {})[3] or {}) do
        local vendors = I.Get(it[1], "vendors") if vendors and #vendors > 0 then sold[#sold + 1] = it[1] end
      end
      if #list > 0 or #sold > 0 then __s[tostring(id)] = { sourceItems = list, vendorItems = sold, given = one } end end`);
    const rows = Object.entries((await globalAsJson(lua, "__s")) ?? {});
    return new Map(
      rows.map(([id, r]) => [
        Number(id),
        {
          sourceItems: Object.values(r.sourceItems ?? {}),
          vendorItems: Object.values(r.vendorItems ?? {}),
          given: r.given || null,
        },
      ]),
    );
  } finally {
    lua.global.close();
  }
}

const unionPoints = (a = [], b = []) => [
  ...a,
  ...b.filter((p) => !a.some((q) => q.uiMapId === p.uiMapId && q.x === p.x && q.y === p.y)),
];
const unionIds = (a = [], b = []) => [...new Set([...a, ...b])];

function questieRows(maps) {
  const rows = new Map();
  for (const m of maps) {
    for (const q of m.quests ?? []) {
      const prior = rows.get(q.id);
      rows.set(
        q.id,
        prior
          ? {
              ...prior,
              starts: unionPoints(prior.starts, q.starts),
              ends: unionPoints(prior.ends, q.ends),
              starters: unionIds(prior.starters, q.starters),
              finishers: unionIds(prior.finishers, q.finishers),
            }
          : q,
      );
    }
  }
  return rows;
}

function fromGame(entry, named = []) {
  const objectives = (entry.objectives ?? []).map((o) => {
    const kind = GAME_KINDS[o.type] ?? o.type;
    const name = String(o.text ?? "")
      .replace(/:\s*\d+\s*\/\s*\d+\s*$/, "")
      .replace(/\s+slain$/i, "")
      .trim();
    const match = named.find((n) => n.kind === kind && n.id != null && sameName(n.name, name));
    return {
      kind,
      id: match?.id ?? null,
      name,
      count: Number.isFinite(o.numRequired) ? o.numRequired : null,
    };
  });
  const poi = entry.poi && Number.isFinite(entry.poi.uiMapId) ? points([entry.poi]) : null;
  return { objectives, poi };
}

export function compareObjectives(a, b, { byName = false } = {}) {
  if (!a || !b) return undefined;
  const use = (list) => list.filter((o) => o.id != null || byName);
  const left = use(a);
  const right = use(b).map((r, at) => ({ r, at }));
  const diffs = [];
  const order = [];
  for (const o of left) {
    const i = right.findIndex(
      ({ r }) =>
        r.kind === o.kind &&
        (o.id != null && r.id != null ? o.id === r.id : sameName(o.name, r.name)),
    );
    if (i < 0) {
      diffs.push(`only-first ${o.kind}:${o.id ?? norm(o.name)}`);
      continue;
    }
    const [{ r, at }] = right.splice(i, 1);
    order.push(at);
    if (Number.isFinite(o.count) && Number.isFinite(r.count) && o.count !== r.count)
      diffs.push(`count ${o.kind}:${o.id ?? norm(o.name)} ${o.count}/${r.count}`);
  }
  for (const { r } of right) diffs.push(`only-second ${r.kind}:${r.id ?? norm(r.name)}`);
  if (!diffs.length && order.some((at, i) => i > 0 && at < order[i - 1])) diffs.push("order");
  return diffs.length > 0;
}

export function comparePoints(a, b) {
  if (!a?.length || !b?.length) return undefined;
  return !a.some((p) =>
    b.some(
      (q) =>
        p.uiMapId === q.uiMapId &&
        Math.hypot((p.x - q.x) * 100, (p.y - q.y) * 100) <= RADIUS + 1e-9,
    ),
  );
}

export function compareEndpoint(a, b) {
  if (!a || !b) return undefined;
  const giver = (named, listed) =>
    named.kind === "npc" && named.id != null && listed.givers?.includes(named.id);
  if (giver(a, b) || giver(b, a)) return false;
  if (a.id != null && b.id != null && (a.id !== b.id || a.kind !== b.kind)) return true;
  return comparePoints(a.points, b.points);
}

export function compareSources(a, b) {
  if (!a?.length || !b?.length) return undefined;
  const key = (l) => l.map(objectiveKey).sort().join(",");
  return key(a) !== key(b);
}

const COMPARE = {
  objectives: compareObjectives,
  location: comparePoints,
  itemSource: compareSources,
  start: compareEndpoint,
  end: compareEndpoint,
};

const fieldKind = (field) => field.split(":")[0];
const citation = ({ url, file }) => {
  const page = url && pageId(url);
  if (page) return { page };
  return url ? { url } : { file };
};

export function decide(field, original, authority = AUTHORITY, uiMaps = null, seenAt = () => []) {
  const kind = fieldKind(field);
  const { candidates, wideOnly, borrowed } = zoned(kind, original, uiMaps);
  const has = Object.fromEntries(
    Object.entries(candidates)
      .filter(([s, c]) => SOURCES[s] && c?.value !== undefined && c?.value !== null)
      .map(([s, c]) => [authorityName(s, c), c]),
  );
  const compare = (a, b) =>
    COMPARE[kind](has[a].value, has[b].value, { byName: a === SOURCES.game || b === SOURCES.game });
  const rule = ruleFor(authority, "quest", kind);
  const d = vet(rule, has, compare);
  if (!d) return null;
  const present = d.ranked.map((s) => CONSENSUS_NAME[s]);
  if (d.unresolved) {
    const values = Object.fromEntries(present.map((s) => [s, original[s].value]));
    return {
      winner: null,
      value: null,
      disagree: present,
      override: { unresolved: true, candidates: values },
      tieBreak: null,
      unresolved: true,
    };
  }
  const winner = CONSENSUS_NAME[d.winner];
  const same = ENDPOINTS.has(kind)
    ? present.filter((s) => s !== winner).map((s) => candidates[s].value)
    : [];
  const filled = filledEndpoint(candidates[winner].value, same, rule.fillPoints);
  const placedBy = ENDPOINTS.has(kind)
    ? betterPlaced(filled, winner, present, candidates, seenAt)
    : null;
  const value = placedBy ? { ...filled, points: candidates[placedBy].value.points } : filled;
  const disagree = d.disagree.map((s) => CONSENSUS_NAME[s]);
  const lowConfidence = wideOnly.has(winner) ? WIDE_ONLY : null;
  const base = rule.baseline && CONSENSUS_NAME[rule.baseline];
  let override = null;
  if (d.changesBaseline || borrowed.has(base) || placedBy) {
    const c = candidates[winner];
    const others = Object.fromEntries(
      present.filter((s) => s !== winner).map((s) => [s, original[s].value]),
    );
    override = {
      value,
      source: winner,
      ...(placedBy && { placedBy }),
      ...citation(c),
      checkedAt: c.checkedAt,
      others,
      ...(lowConfidence && { lowConfidence }),
    };
  }
  return {
    winner,
    value,
    disagree,
    override,
    tieBreak: d.tieBreak,
    unresolved: false,
    lowConfidence,
  };
}

const sharePlace = (a, b) => !(comparePoints(a, b) ?? true);
const ENDPOINTS = new Set(["start", "end"]);

function betterPlaced(value, winner, present, candidates, seenAt) {
  if (!TARGET_KINDS.has(value?.kind) || value.id == null) return null;
  const seen = seenAt(value);
  if (sharePlace(seen, value.points)) return null;
  const oneMap = (points) => new Set((points ?? []).map((p) => p.uiMapId)).size === 1;
  return (
    present.find(
      (s) =>
        s !== winner &&
        oneMap(candidates[s].value.points) &&
        candidates[s].value.id === value.id &&
        candidates[s].value.kind === value.kind &&
        comparePoints(candidates[s].value.points, value.points) &&
        sharePlace(seen, candidates[s].value.points),
    ) ?? null
  );
}
const POSITION_SHAPES = {
  start: {
    pointsOf: (v) => v.points,
    withPoints: (v, points) => ({ ...v, points }),
    identity: (v) => (v.id == null ? null : `${v.kind}:${v.id}`),
  },
  location: { pointsOf: (v) => v, withPoints: (_, points) => points },
};
POSITION_SHAPES.end = POSITION_SHAPES.start;

function zoned(kind, candidates, uiMaps) {
  const shape = uiMaps && POSITION_SHAPES[kind];
  if (!shape) return { candidates, wideOnly: new Set(), borrowed: new Set() };
  const present = Object.entries(candidates).filter(([, c]) => c?.value != null);
  const z = zonePositions(Object.fromEntries(present.map(([s, c]) => [s, c.value])), uiMaps, shape);
  return {
    candidates: {
      ...candidates,
      ...Object.fromEntries(present.map(([s, c]) => [s, { ...c, value: z.candidates[s] }])),
    },
    wideOnly: z.wideOnly,
    borrowed: z.borrowed,
  };
}

function filledEndpoint(winner, losers, fillPoints = false) {
  if (winner?.id == null) return winner;
  const twins = losers.filter((v) => v && v.id === winner.id && v.kind === winner.kind);
  if (!twins.length) return winner;
  const out = { ...winner };
  if (!out.name) {
    const name = twins.find((v) => v.name)?.name;
    if (name) out.name = name;
  }
  if (fillPoints) {
    const points = [...(out.points ?? [])];
    for (const p of twins.flatMap((v) => v.points ?? []))
      if (!sharePlace([p], points)) points.push(p);
    out.points = points;
  }
  return out;
}

function show(kind, v) {
  if (v == null) return "-";
  if (kind === "objectives")
    return (
      v
        .map(
          (o) =>
            `${o.kind}:${o.id ?? norm(o.name).replace(/ /g, "_")}${Number.isFinite(o.count) ? `x${o.count}` : ""}`,
        )
        .join(",") || "none"
    );
  if (kind === "location")
    return (
      v
        .slice(0, 2)
        .map((p) => `${p.uiMapId}@${(p.x * 100).toFixed(1)},${(p.y * 100).toFixed(1)}`)
        .join(";") + (v.length > 2 ? `;+${v.length - 2}` : "")
    );
  if (kind === "itemSource") return v.map(objectiveKey).join(",");
  return `${v.kind ?? "?"}:${v.id ?? "?"}@${show("location", v.points)}`;
}

const tooltipRows = (tooltip, name) => tooltip?.filter((r) => sameName(r.name, name)).length ?? 0;

function withIdless(override, questie = [], tooltip = null) {
  if (override.source === "game") return override;
  const rows = (name) => Math.max(1, tooltipRows(tooltip, name));
  const has = (o) => override.value.filter((w) => sameName(w.name, o.name)).length >= rows(o.name);
  const kept = questie.filter((o) => o.id == null && !has(o));
  return kept.length ? { ...override, value: [...override.value, ...kept] } : override;
}

const TARGET_KINDS = new Set(["npc", "object"]);
const nameWords = (name) =>
  new Set(
    norm(name ?? "")
      .split(/[^a-z0-9']+/)
      .filter((w) => w.length >= 4)
      .map((w) => w.replace(/'s$/, "").replace(/s$/, "")),
  );
const sharesWord = (a, b) => {
  const words = nameWords(b);
  return [...nameWords(a)].some((w) => words.has(w));
};

function matchMissingIdObjective(o, ctx) {
  const { questie, givers, spawnless, tooltip, free, freeAll, used, copy } = ctx;
  const credited = givers.some(
    (g) => objectiveKey(g) === objectiveKey(o) && g.name && !sharesWord(g.name, o.name),
  )
    ? freeAll((x) => x.id != null && TARGET_KINDS.has(x.kind) && sharesWord(x.name, o.name))
    : [];
  if (credited.length === 1) {
    used.add(credited[0]);
    return copy(questie[credited[0]], o);
  }
  const i = free((x) => x.id == null && sameName(x.name, o.name));
  if (i < 0 || tooltipRows(tooltip, o.name) > 1) return o;
  used.add(i);
  return spawnless.includes(objectiveKey(o)) ? copy(questie[i], o) : o;
}

function resolvePageObjective(o, k, ctx) {
  const { questie, free, used, filled, copy } = ctx;
  if (o.group) {
    const i = free(
      (x) =>
        x.kind === "npc" &&
        x.id != null &&
        (o.group.includes(x.id) || x.group?.some((m) => o.group.includes(m))),
    );
    const { group: _, ...rest } = o;
    if (i >= 0) used.add(i);
    filled.add(k);
    return i >= 0 ? { ...copy(questie[i], o), name: o.name } : { ...rest, kind: "event" };
  }
  if (o.id != null && !questie.some((x) => x.id === o.id && x.kind === o.kind))
    return matchMissingIdObjective(o, ctx);
  return o;
}

export function pageObjectives(
  rows,
  questie = [],
  { spawnless = [], tooltip = null, sourceItems = [], givers = [] } = {},
) {
  const used = new Set();
  const free = (test) => questie.findIndex((x, i) => !used.has(i) && test(x));
  const freeAll = (test = () => true) =>
    questie.map((_, i) => i).filter((i) => !used.has(i) && test(questie[i]));
  const copy = (x, o) => ({
    kind: x.kind,
    id: x.id,
    name: x.name,
    ...(Number.isFinite(o.count) && { count: o.count }),
  });
  const unlisted = (o) =>
    o.kind === "event" && tooltip?.length > 0 && !tooltip.some((r) => sameName(r.name, o.name));
  const page = rows.filter(
    (o) =>
      !unlisted(o) &&
      !(
        o.kind === "item" &&
        sourceItems.includes(o.id) &&
        !questie.some((x) => x.kind === "item" && x.id === o.id)
      ),
  );
  const out = page.map((o) => ({ ...o }));
  const filled = new Set();
  for (const o of out) {
    const i = o.id == null ? -1 : free((x) => x.id === o.id && x.kind === o.kind);
    if (i >= 0) used.add(i);
  }
  const ctx = { questie, givers, spawnless, tooltip, free, freeAll, used, filled, copy };
  for (let k = 0; k < out.length; k++) out[k] = resolvePageObjective(out[k], k, ctx);
  const open = () => out.map((_, k) => k).filter((k) => page[k].id == null && !filled.has(k));
  const pair = (k, i) => {
    used.add(i);
    out[k] = copy(questie[i], out[k]);
    filled.add(k);
  };
  for (const k of open()) {
    const i = free((x) => sameName(x.name, out[k].name));
    if (i >= 0) pair(k, i);
  }
  for (const k of open()) {
    const hits = freeAll((x) => sharesWord(x.name, out[k].name));
    if (hits.length === 1) pair(k, hits[0]);
  }
  const left = freeAll();
  open()
    .slice(0, left.length)
    .forEach((k, j) => {
      pair(k, left[j]);
    });
  return out;
}

function retarget(override, questie, spawnless, questId) {
  if (!questie || !spawnless?.length) return { override, lines: [] };
  const own = new Set(questie.objectives.filter((o) => o.id != null).map(objectiveKey));
  const taken = new Set(override.value.filter((o) => o.id != null).map(objectiveKey));
  const open = questie.objectives.filter(
    (o) =>
      TARGET_KINDS.has(o.kind) &&
      o.id != null &&
      !taken.has(objectiveKey(o)) &&
      questie.locations[objectiveKey(o)]?.length,
  );
  const unmatched = override.value.filter(
    (o) => TARGET_KINDS.has(o.kind) && o.id != null && !own.has(objectiveKey(o)),
  );
  const dummies = unmatched.filter((o) => spawnless.includes(objectiveKey(o)));
  const pairs = new Map();
  for (const d of dummies) {
    const hits = open.filter((o) => sharesWord(d.name, o.name));
    if (
      hits.length === 1 &&
      override.value.filter((x) => TARGET_KINDS.has(x.kind) && sharesWord(x.name, hits[0].name))
        .length === 1
    )
      pairs.set(d, hits[0]);
  }
  if (!pairs.size) return { override, lines: [] };
  const lines = [...pairs].map(
    ([d, o]) =>
      `quest=${questId} field=objectives target ${objectiveKey(d)}->${objectiveKey(o)} reason="no Wowhead spawns; QuestieDB's target has ${questie.locations[objectiveKey(o)].length}"`,
  );
  const value = override.value.map((w) =>
    pairs.has(w)
      ? { ...w, kind: pairs.get(w).kind, id: pairs.get(w).id, wowhead: objectiveKey(w) }
      : w,
  );
  return { override: { ...override, value }, lines };
}

function placedItem(e, itemSpots) {
  const spots = e?.kind === "item" && !e.points?.length ? itemSpots[e.id] : undefined;
  return spots?.points?.length ? { ...e, from: spots.from, points: spots.points } : e;
}

const PLAYERS_FILE = "data/forever/out/eglink/quest.jsonl";

const seenDate = (seenAt) =>
  typeof seenAt === "number"
    ? seenAt > 0
      ? new Date(seenAt * 1000).toISOString()
      : null
    : (seenAt ?? null);

const percent = (p) => ({ uiMapId: p.uiMapId, x: p.x * 100, y: p.y * 100 });
const unit = (p) => ({ uiMapId: p.uiMapId, x: share(p.x), y: share(p.y) });

const NO_EVIDENCE = {
  redrawn: new Map(),
  placesOf: () => [],
  seenAt: () => [],
  guideAt: () => [],
  sourcesOf: () => [],
};

const PART_CHANCE_PERCENT = 5;
const PLACED_BY = { vendor: "npc", drop: "npc", object: "object" };

export function madeAt(itemId, q, evidence) {
  const from = evidence.sourcesOf(itemId);
  if (q.given && from.some((s) => s.kind === "item" && s.id === q.given))
    return q.start?.points ?? null;
  if (!from.length || from.some((s) => s.kind !== "craft")) return null;
  const parts = q.sourceItems
    .filter((id) => id !== q.given)
    .map((id) =>
      evidence
        .sourcesOf(id)
        .filter(
          (s) =>
            PLACED_BY[s.kind] &&
            (s.chance === undefined ? s.kind === "vendor" : s.chance >= PART_CHANCE_PERCENT),
        )
        .flatMap((s) => evidence.placesOf(PLACED_BY[s.kind], s.id)),
    );
  if (!parts.length || parts.some((places) => !places.length)) return null;
  return spotsOnce(parts.flat().map(unit));
}

function onNewMaps(points, others, redrawn) {
  if (!points?.some((p) => redrawn.has(p.uiMapId))) return points;
  return withoutEraCopies(
    points.map((p, i) => ({ ...percent(p), i })),
    others,
    redrawn,
  ).map((p) => points[p.i] ?? unit(p));
}

export function spotsOnce(value) {
  if (Array.isArray(value)) {
    if (!value.length || !value.every((p) => Number.isFinite(p?.x) && Number.isFinite(p?.y)))
      return value.map(spotsOnce);
    return [...new Map(value.map((p) => [`${p.uiMapId}:${p.x}:${p.y}`, p])).values()];
  }
  if (value && typeof value === "object")
    return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, spotsOnce(v)]));
  return value;
}

function inClientOrder(objectives = [], order = []) {
  const key = (o) => (o.id == null ? "event" : objectiveKey(o));
  const left = [...objectives];
  const out = order.map((k) => {
    const i = left.findIndex((o) => key(o) === k);
    return i < 0 ? null : left.splice(i, 1)[0];
  });
  return left.length || out.includes(null) || out.every((o, i) => o === objectives[i]) ? null : out;
}

const byMapOver = (points, baseline = []) => [
  ...points,
  ...baseline.filter((p) => !points.some((w) => w.uiMapId === p.uiMapId)),
];

function wowheadLocationCandidate(key, o, { item, sold, made, ctx }) {
  const spot = ctx.wowhead?.spots?.[key];
  if (spot?.points?.length && !sold) {
    const refs = [o, ...(item?.sources ?? []), ...(o.kind === "item" ? ctx.holders(o.id) : [])];
    return {
      value: ctx.placed(spot.points, refs, ctx.q?.locations[key]),
      url: spot.url,
      checkedAt: spot.checkedAt,
    };
  }
  if (made?.length)
    return { value: made, url: pageUrl("item", o.id), checkedAt: ctx.wowhead.checkedAt };
  return undefined;
}

function buildItemSourceField(id, item, sold, q, qs) {
  return {
    wowhead:
      item?.sources?.length && !sold
        ? { value: item.sources, url: item.url, checkedAt: item.checkedAt }
        : undefined,
    questie: q?.itemSources[id] && { value: q.itemSources[id], ...qs },
  };
}

function addSingleObjectiveField(fields, key, o, { ownPlaced, keyedSize, ctx }) {
  const { q, g, gm, qs, wowhead, players, evidence } = ctx;
  const isItem = o.kind === "item";
  const item = isItem ? wowhead?.items?.[o.id] : undefined;
  const sold = isItem && q?.vendorItems.includes(o.id);
  const sourced = isItem && (item?.sources?.length > 0 || q?.itemSources[o.id]?.length > 0);
  const allowFallback = !ownPlaced && !sold && !sourced;
  const made = isItem && q && wowhead && allowFallback ? madeAt(o.id, q, evidence) : null;
  fields[`location:${key}`] = {
    game: g?.poi && keyedSize === 1 ? { value: g.poi, ...gm } : undefined,
    wowhead: wowheadLocationCandidate(key, o, { item, sold, made, ctx }),
    questie: q?.locations[key] && { value: q.locations[key], ...qs },
    players:
      allowFallback && players?.spots[key]
        ? { value: players.spots[key], file: PLAYERS_FILE, checkedAt: players.checkedAt }
        : undefined,
  };
  if (isItem) fields[`itemSource:${o.id}`] = buildItemSourceField(o.id, item, sold, q, qs);
}

function addObjectiveFields(fields, ctx) {
  const { questie, g, named } = ctx;
  const ownPlaced =
    Boolean(questie?.objectives?.length) && questie.objectives.every((o) => o.points?.length);
  const keyed = new Map();
  for (const o of [...named, ...(g?.objectives ?? [])])
    if (o.id != null) keyed.set(objectiveKey(o), o);
  for (const [key, o] of [...keyed].sort(([a], [b]) => a.localeCompare(b)))
    addSingleObjectiveField(fields, key, o, { ownPlaced, keyedSize: keyed.size, ctx });
}

function formatDecisionLine(questId, field, kind, d, candidates) {
  const values = Object.entries(candidates)
    .filter(([, c]) => c?.value != null)
    .map(([s, c]) => `${s}=${show(kind, c.value)}`)
    .join(" ");
  return `quest=${questId} field=${field} ${d.disagree.length ? "disagree" : "differs"} winner=${d.winner}${d.override ? " override=yes" : ""}${d.tieBreak ? ` tiebreak="${d.tieBreak}"` : ""}${d.unresolved ? " unresolved=yes" : ""}${d.lowConfidence ? " lowConfidence=yes" : ""} ${values}`;
}

function applyFieldDecision(questId, field, candidates, ctx) {
  const { q, wowhead, uiMaps, tooltip, seenAt, lines, overrides } = ctx;
  const d = decide(
    field,
    Object.fromEntries(Object.entries(candidates).filter(([, c]) => c)),
    AUTHORITY,
    uiMaps,
    seenAt(field),
  );
  if (!d) return;
  const kind = fieldKind(field);
  if (d.disagree.length || d.override || d.tieBreak)
    lines.push(formatDecisionLine(questId, field, kind, d, candidates));
  if (!d.override) return;
  if (kind === "objectives" && !d.unresolved) {
    const t = retarget(
      withIdless(d.override, q?.objectives, tooltip),
      q,
      wowhead?.spawnless,
      questId,
    );
    lines.push(...t.lines);
    overrides[field] = t.override;
  } else if (kind === "location" && d.winner === "wowhead" && !d.override.lowConfidence) {
    overrides[field] = {
      ...d.override,
      value: byMapOver(d.override.value, candidates.questie?.value),
    };
  } else overrides[field] = d.override;
}

function addEndFields(fields, { wowhead, q, foreverdb, itemSpots, wh, qs, onMaps }) {
  for (const end of ["start", "end"]) {
    fields[end] = {
      wowhead: wowhead?.[end] && {
        value: onMaps(placedItem(wowhead[end], itemSpots), q?.[end]?.points),
        ...wh,
      },
      questie: q?.[end] && { value: q[end], ...qs },
      foreverdb: foreverdb?.[end] && {
        value: placedItem(foreverdb[end], itemSpots),
        seen: end === "end" && wowhead?.endAdded ? false : foreverdb.seen,
        url: foreverdb.url,
        checkedAt: foreverdb.checkedAt,
      },
    };
  }
}

export function decideQuest({
  questId,
  wowhead,
  game,
  questie,
  foreverdb,
  players = null,
  itemSpots = {},
  uiMaps = null,
  tooltip = null,
  evidence = NO_EVIDENCE,
  observedFile = "data/observed/quests.json",
}) {
  const q = questie ? fromQuestie(questie) : null;
  const named = [...(wowhead?.objectives ?? []), ...(q?.objectives ?? [])];
  const givers = [wowhead?.start, wowhead?.end].filter((e) => e?.id != null);
  const listed = wowhead
    ? pageObjectives(wowhead.objectives, q?.objectives, {
        spawnless: wowhead.spawnless,
        tooltip,
        sourceItems: q?.sourceItems.filter((id) => id === q.given || !players?.wants?.includes(id)),
        givers,
      })
    : [];
  const g = game ? fromGame(game, named) : null;
  const wh = wowhead ? { url: wowhead.url, checkedAt: wowhead.checkedAt } : null;
  const gm = game ? { file: observedFile, checkedAt: seenDate(game.seenAt) } : null;
  const qs = questie ? { file: "data/quests (QuestieDB)", checkedAt: null } : null;
  const placed = (pts, refs, near = []) =>
    onNewMaps(
      pts,
      [
        ...refs.flatMap((e) =>
          e?.id != null && TARGET_KINDS.has(e.kind) ? evidence.placesOf(e.kind, e.id) : [],
        ),
        ...near.map(percent),
      ],
      evidence.redrawn,
    );
  const holders = (itemId) =>
    evidence
      .sourcesOf(itemId)
      .filter((s) => PLACED_BY[s.kind])
      .map((s) => ({ kind: PLACED_BY[s.kind], id: s.id }));
  const onMaps = (e, near) =>
    e?.points?.length
      ? { ...e, points: placed(e.points, e.kind === "item" ? (e.from ?? []) : [e], near) }
      : e;
  const fields = {
    objectives: {
      game: g && { value: g.objectives, ...gm },
      wowhead: listed.length > 0 && { value: listed, ...wh },
      questie: q && { value: q.objectives, ...qs },
    },
  };
  addEndFields(fields, { wowhead, q, foreverdb, itemSpots, wh, qs, onMaps });
  addObjectiveFields(fields, {
    questie,
    q,
    g,
    gm,
    qs,
    wowhead,
    players,
    evidence,
    placed,
    holders,
    named,
  });
  const seenAt = (field) => (e) =>
    [...evidence.seenAt(e.kind, e.id), ...evidence.guideAt(questId, field)].map(unit);
  const lines = [];
  const overrides = {};
  const decisionCtx = { q, wowhead, uiMaps, tooltip, seenAt, lines, overrides };
  for (const [field, candidates] of Object.entries(fields))
    applyFieldDecision(questId, field, candidates, decisionCtx);
  const ordered = overrides.objectives ? null : inClientOrder(q?.objectives, players?.order);
  if (ordered)
    overrides.objectives = {
      value: ordered,
      source: "players",
      file: PLAYERS_FILE,
      checkedAt: players.checkedAt,
      others: { questie: q.objectives },
    };
  return { lines, overrides: spotsOnce(overrides) };
}

const compareJsonKeys = (a, b) =>
  /^\d+$/.test(a) && /^\d+$/.test(b) ? Number(a) - Number(b) : a < b ? -1 : a > b ? 1 : 0;

export function stableJson(value) {
  const sort = (v) => {
    if (Array.isArray(v)) return v.map(sort);
    if (v && typeof v === "object")
      return Object.fromEntries(
        Object.keys(v)
          .sort(compareJsonKeys)
          .map((k) => [k, sort(v[k])]),
      );
    return v;
  };
  return `${JSON.stringify(sort(value), null, 2)}\n`;
}

const questUrl = (id) => `${WOWHEAD}/quest=${id}`;
const pageUrl = (kind, id) => `${WOWHEAD}/${kind}=${id}`;
const headerDate = (text) => /^fetchedAt: (.+)$/m.exec(text)?.[1] ?? null;

function isWaitingOnFailure(recorded, quest, now) {
  const sameInputs =
    recorded &&
    !quest.changed &&
    recorded.tooltipHash === quest.inputs.tooltipHash &&
    recorded.questieVersion === quest.inputs.questieVersion;
  return (
    sameInputs &&
    failureClass(recorded) === "permanent" &&
    Date.parse(now()) - Date.parse(recorded.at) < RETRY_DAYS * DAY
  );
}

function skipIfRecordedFailure(quest, url, run, now) {
  const recorded = run.failedNow.get(url) ?? quest.prior?.failed?.[pageId(url)];
  const waits = isWaitingOnFailure(recorded, quest, now);
  if (!run.failedNow.has(url) && !waits) return false;
  quest.failed[pageId(url)] = recorded;
  quest.unread = true;
  const retryMsg = waits
    ? `tried again after ${RETRY_DAYS} days or when the quest's inputs change`
    : "tried again next run";
  run.lines.push(
    `quest=${quest.questId} skipped source=wowhead page=${url} reason="failed ${recorded.at}: ${recorded.reason}; ${retryMsg}"`,
  );
  return true;
}

function recordPageError(quest, url, error, run, now) {
  quest.unread = true;
  run.lines.push(
    `quest=${quest.questId} skipped source=wowhead page=${url} reason="${error.message}"`,
  );
  if (STOPPED.test(error.message)) return;
  run.failures += 1;
  const record = {
    at: now(),
    reason: portableReason(error.message),
    ...(error.code && { code: error.code }),
    ...(error.transient && { transient: true }),
    ...quest.inputs,
  };
  run.failedNow.set(url, record);
  quest.failed[pageId(url)] = record;
}

function createConsensusFetcher(deps, run) {
  const { read, cached, maxPages, now } = deps;
  const page = async (quest, url, force) => {
    const fresh = force && !run.readPages.has(url);
    if (!fresh && cached(url, true))
      return run.spent(await read(url, { raw: true, maxAgeDays: Number.POSITIVE_INFINITY }));
    if (skipIfRecordedFailure(quest, url, run, now)) return null;
    if (run.pagesRead >= maxPages) {
      quest.unread = true;
      run.lines.push(
        `quest=${quest.questId} skipped source=wowhead page=${url} reason="page budget of ${maxPages} spent"`,
      );
      return null;
    }
    try {
      const got = await read(url, { raw: true, maxAgeDays: 0 });
      if (got.via !== "cache") run.pagesRead += 1;
      run.readPages.add(url);
      return run.spent(got);
    } catch (error) {
      recordPageError(quest, url, error, run, now);
      return null;
    }
  };
  const sourceSpots = async (quest, what, from, force) => {
    if (from.length > MAX_SOURCE_PAGES)
      run.lines.push(
        `quest=${quest.questId} skipped source=wowhead ${what} pages=${from.length - MAX_SOURCE_PAGES} reason="only the first ${MAX_SOURCE_PAGES} source pages are read"`,
      );
    const spots = [];
    for (const s of from.slice(0, MAX_SOURCE_PAGES)) {
      const sp = await page(quest, pageUrl(s.kind, s.id), force);
      if (sp)
        spots.push({
          points: parseMapperData(rawBody(sp.text)),
          url: pageUrl(s.kind, s.id),
          checkedAt: headerDate(sp.text),
        });
    }
    return spots;
  };
  const itemSpots = async (quest, itemId, what, force) => {
    const itemPage = await page(quest, pageUrl("item", itemId), force);
    if (!itemPage) return null;
    const from = itemSources(rawBody(itemPage.text));
    const spots = await sourceSpots(quest, what, from, force);
    return { from: from.slice(0, MAX_SOURCE_PAGES), points: spots.flatMap((s) => s.points) };
  };
  return { page, sourceSpots, itemSpots };
}

async function readQuestTooltip(questId, deps, run) {
  try {
    const t = run.spent(
      await deps.read(`${TOOLTIP}/${questId}`, {
        raw: false,
        maxAgeDays: deps.tooltipFresh?.has(questId) ? 0 : deps.tooltipMaxAgeDays,
      }),
    );
    return { tip: parseTooltip(rawBody(t.text)), absent: false };
  } catch (error) {
    if (error instanceof ParseError) throw error;
    const code =
      error.code === "RECENTLY_FAILED" ? (error.failure?.code ?? "") : (error.code ?? "");
    const absent = error instanceof NotFoundError || NOT_FOUND_CODE.test(code);
    run.lines.push(
      absent
        ? `quest=${questId} skipped source=wowhead reason="Wowhead has no quest ${questId} (${portableReason(error.message)})"`
        : `quest=${questId} skipped source=wowhead-tooltip reason="${error.message}"`,
    );
    return { tip: null, absent };
  }
}

async function enrichObjectiveSpot(wowhead, o, quest, force, fetcher) {
  const key = objectiveKey(o);
  const mapped = wowhead.sources.filter(
    (s) => (o.kind === "item" ? s.item === o.name : s.id === o.id) && s.points.length,
  );
  if (mapped.length)
    wowhead.spots[key] = {
      points: mapped.flatMap((s) => s.points),
      url: wowhead.url,
      checkedAt: wowhead.checkedAt,
    };
  let from = [];
  if (o.kind === "item") {
    const itemPage = await fetcher.page(quest, pageUrl("item", o.id), force);
    if (itemPage) {
      const sources = itemSources(rawBody(itemPage.text));
      wowhead.items[o.id] = {
        sources,
        url: pageUrl("item", o.id),
        checkedAt: headerDate(itemPage.text),
      };
      from = sources;
    }
  } else if ((o.kind === "npc" || o.kind === "object") && o.id != null) from = [o];
  if (mapped.length || !from.length) return;
  const spots = await fetcher.sourceSpots(quest, `objective=${key}`, from, force);
  const found = spots.filter((s) => s.points.length);
  if (found.length)
    wowhead.spots[key] = {
      points: found.flatMap((s) => s.points),
      url: found[0].url,
      checkedAt: found[0].checkedAt,
    };
  else if (TARGET_KINDS.has(o.kind) && spots.length === Math.min(from.length, MAX_SOURCE_PAGES))
    wowhead.spawnless.push(key);
}

async function fetchWowheadQuest(questId, { quest, force, absent, areas }, fetcher) {
  const got = absent ? null : await fetcher.page(quest, questUrl(questId), force);
  if (!got) return { got: null, wowhead: null };
  const wowhead = {
    ...parseQuestPage(rawBody(got.text), areas),
    url: questUrl(questId),
    checkedAt: headerDate(got.text),
    items: {},
    spots: {},
    spawnless: [],
  };
  if (wowhead.id !== questId)
    throw new Error(`quest page ${questUrl(questId)} is quest ${wowhead.id}`);
  for (const o of wowhead.objectives) await enrichObjectiveSpot(wowhead, o, quest, force, fetcher);
  return { got, wowhead };
}

async function readForeverDbQuest(questId, deps, run) {
  if (!deps.foreverdb) return null;
  try {
    const text = await deps.foreverdb(questId);
    return text == null
      ? null
      : { ...parseForeverDb(text), url: `${FOREVERDB}/${questId}`, checkedAt: deps.now() };
  } catch (error) {
    if (error instanceof ParseError) throw error;
    run.lines.push(`quest=${questId} skipped source=foreverdb reason="${error.message}"`);
    return null;
  }
}

async function collectEndItemSpots(quest, wowhead, fdb, forceItemPages, fetcher) {
  const aside = { ...quest };
  const items = {};
  for (const [which, e] of [
    ["start", wowhead?.start],
    ["end", wowhead?.end],
    ["start", fdb?.start],
    ["end", fdb?.end],
  ]) {
    if (e?.kind !== "item" || e.points.length || e.id in items) continue;
    const spots = await fetcher.itemSpots(aside, e.id, `${which}=item:${e.id}`, forceItemPages);
    if (spots) items[e.id] = spots;
  }
  return items;
}

function buildQuestContext(questId, tip, deps) {
  const prior = deps.state[questId];
  const isNew = !deps.cached(questUrl(questId), true);
  const redone = !isNew && tip && prior && prior.tooltipHash !== tip.hash;
  const changed =
    redone || (!isNew && tip && prior && prior.questieVersion !== deps.questieVersion);
  const force = isNew || Boolean(redone);
  const why = isNew ? "new" : redone ? "tooltip-changed" : changed ? "questie-changed" : "cached";
  const quest = {
    questId,
    prior,
    changed: Boolean(changed),
    inputs: { tooltipHash: tip?.hash ?? null, questieVersion: deps.questieVersion },
    failed: {},
    unread: false,
  };
  return { prior, force, why, quest };
}

function saveQuestResult({ questId, quest, prior, got, tip, why, sources, decided }, deps, run) {
  const { failed: _, ...kept } = prior ?? {};
  const entry = got && tip ? { tooltipHash: tip.hash, questieVersion: deps.questieVersion } : kept;
  if (Object.keys(quest.failed).length) entry.failed = quest.failed;
  if (Object.keys(entry).length) run.nextState[questId] = entry;
  else delete run.nextState[questId];
  run.lines.push(...decided.lines);
  const n = Object.keys(decided.overrides).length;
  run.lines.push(
    `quest=${questId} page=${sources.wowhead ? why : "none"} sources=${sources.names || "none"} overrides=${n}`,
  );
  if (quest.unread && deps.existing[questId]) run.overrides[questId] = deps.existing[questId];
  else if (n) run.overrides[questId] = decided.overrides;
  else delete run.overrides[questId];
}

async function processConsensusQuest(questId, deps, run, fetcher) {
  const row = deps.questie.get(questId) ?? null;
  const game = deps.observed[questId] ?? null;
  const { tip, absent } = await readQuestTooltip(questId, deps, run);
  const { prior, force, why, quest } = buildQuestContext(questId, tip, deps);
  const { got, wowhead } = await fetchWowheadQuest(
    questId,
    { quest, force, absent, areas: deps.areas },
    fetcher,
  );
  const fdb = await readForeverDbQuest(questId, deps, run);
  const items = await collectEndItemSpots(quest, wowhead, fdb, got ? force : false, fetcher);
  const decided = decideQuest({
    questId,
    wowhead,
    game,
    questie: row,
    foreverdb: fdb,
    players: deps.players?.get(questId) ?? null,
    itemSpots: items,
    uiMaps: deps.uiMaps,
    tooltip: tip?.requirements ?? null,
    evidence: deps.evidence,
  });
  const names = ["game", "wowhead", "questie", "foreverdb"]
    .filter((_s, i) => [game, wowhead, row, fdb][i])
    .join(",");
  saveQuestResult(
    { questId, quest, prior, got, tip, why, sources: { wowhead, names }, decided },
    deps,
    run,
  );
}

export async function runConsensus(rawDeps) {
  const deps = {
    observed: {},
    state: {},
    existing: {},
    foreverdb: null,
    maxPages: Number.POSITIVE_INFINITY,
    merge: false,
    now: () => null,
    players: null,
    every: PROGRESS_EVERY,
    progress: null,
    checkpoint: null,
    tooltipMaxAgeDays: 1,
    tooltipFresh: null,
    uiMaps: null,
    ...rawDeps,
  };
  const run = {
    lines: [],
    overrides: deps.merge ? { ...deps.existing } : {},
    nextState: { ...deps.state },
    code: 0,
    pagesRead: 0,
    credits: 0,
    failures: 0,
    readPages: new Set(),
    failedNow: new Map(),
    spent(got) {
      if (got.via === "firecrawl") run.credits += 1;
      return got;
    },
  };
  if (!deps.foreverdb)
    run.lines.push(
      'skipped source=foreverdb reason="no ForeverDB quests from tools/forever/foreverdb.mjs"',
    );
  if (!deps.uiMaps)
    run.lines.push(
      'skipped rule=zone-positions reason="no UiMap table from tools/forever/db2.mjs; continent points stand"',
    );
  const fetcher = createConsensusFetcher(deps, run);
  const ids = [...new Set(deps.questIds)].sort((a, b) => a - b);
  let done = 0;
  for (const questId of ids) {
    try {
      await processConsensusQuest(questId, deps, run, fetcher);
    } catch (error) {
      if (deps.existing[questId]) run.overrides[questId] = deps.existing[questId];
      run.code = 1;
      run.lines.push(`quest=${questId} failed reason="${error.message}"`);
    }
    done += 1;
    if (done % deps.every === 0 || done === ids.length) {
      deps.progress?.(
        `progress done=${done}/${ids.length} pages=${run.pagesRead} credits=${run.credits} failed=${run.failures}`,
      );
      deps.checkpoint?.({ overrides: run.overrides, state: run.nextState });
    }
  }
  run.lines.push(
    `done quests=${new Set(deps.questIds).size} overrides=${Object.keys(run.overrides).length} pages=${run.pagesRead} failed=${run.failures} code=${run.code}`,
  );
  return { lines: run.lines, overrides: run.overrides, state: run.nextState, code: run.code };
}

const questieVersionOf = (toc) => /^## Version:\s*(\S+)/m.exec(toc)?.[1] ?? "unknown";

export const routeIds = (addons, maps, tally, compile = compileInstalled) =>
  routeQuestIds(compile(addons, maps, { frames: null }).guides, tally);

export const allQuestIds = ({ questie, route, observed }) =>
  [...new Set([...questie.keys(), ...route, ...Object.keys(observed).map(Number)])].sort(
    (a, b) => a - b,
  );

async function main() {
  const { values: cli } = parseArgs({
    options: {
      quest: { type: "string" },
      all: { type: "boolean" },
      "tooltip-max-age": { type: "string" },
      "tooltip-fresh": { type: "string" },
      "dry-run": { type: "boolean" },
      "cache-only": { type: "boolean" },
      "max-pages": { type: "string" },
      budget: { type: "string" },
      config: { type: "string" },
      data: { type: "string" },
      observed: { type: "string" },
      questie: { type: "string" },
      out: { type: "string" },
      foreverdb: { type: "string" },
      players: { type: "string" },
      "web-cache": { type: "string" },
    },
  });
  if (cli.all) {
    await withRunLock(() => consensusMain(cli));
    return;
  }
  await consensusMain(cli);
}

function findQuestieDir(cli, addons, path) {
  const vendored = join(addonRoot, "Tauracle_QuestieDB");
  const questieDir =
    cli.questie ?? (existsSync(vendored) ? vendored : addons && join(addons, "QuestieDB"));
  if (!questieDir || !existsSync(questieDir))
    throw new Error(
      `no QuestieDB: neither ${vendored} nor the install named by wowRoot in ${path}`,
    );
  return questieDir;
}

async function loadQuestieInputs(cli, addons, path) {
  const questieDir = findQuestieDir(cli, addons, path);
  const toc = ["Tauracle_QuestieDB.toc", "QuestieDB_Forever.toc", "QuestieDB.toc"]
    .map((f) => join(questieDir, f))
    .find((p) => existsSync(p));
  const questieVersion = toc ? questieVersionOf(readFileSync(toc, "utf8")) : "unknown";
  const areas = areaMap(
    readFileSync(join(questieDir, "support", "Forever", "Zones", "areaIdToUiMapId.lua"), "utf8"),
  );
  const maps = readQuestData(cli.data ?? join(repoRoot, "data", "quests"));
  if (!maps.length)
    throw new Error(
      `no QuestieDB quest data in ${cli.data ?? "data/quests"} (node tools/questie.mjs)`,
    );
  const questie = questieRows(maps);
  if (addons && existsSync(join(addons, "QuestieDB"))) {
    for (const [id, items] of await questieSourceItems(addons))
      if (questie.has(id)) questie.set(id, { ...questie.get(id), ...items });
  }
  return { questieVersion, areas, maps, questie };
}

function resolveTargetQuestIds({ cli, addons, path, maps, questie, observed }) {
  if (cli.all && cli.quest !== undefined) throw new Error("--all and --quest exclude each other");
  if (cli.quest !== undefined) return [questIdArg(cli.quest)];
  if (!addons)
    throw new Error(
      `wowRoot missing in ${path}: the route's quest ids come from the installed RXPGuides`,
    );
  const tally = {};
  const route = routeIds(addons, maps, tally);
  if (tally.negative)
    printLine(
      `route ids normalized kind=negative elements=${tally.negative} (skip-if-missing form, read as the positive id)`,
    );
  if (tally.invalid)
    printLine(`route ids dropped kind=invalid elements=${tally.invalid} (no integer quest id)`);
  if (cli.all) {
    const questIds = allQuestIds({ questie, route, observed });
    printLine(
      `inputs all questie=${questie.size} route=${route.length} observed=${Object.keys(observed).length} quests=${questIds.length}`,
    );
    return questIds;
  }
  const questIds = [...new Set([...route, ...Object.keys(observed).map(Number)])];
  printLine(
    `inputs route=${route.length} observed=${Object.keys(observed).length} quests=${questIds.length}`,
  );
  return questIds;
}

function createConsensusWebReader(cli, config) {
  const webCache = cli["web-cache"];
  const live = {
    ...liveOptions(config),
    ...(webCache && { cacheRoot: webCache, rawCacheRoot: join(webCache, ".raw") }),
  };
  const budget = cli.budget ?? "daily";
  const dryRun = Boolean(cli["dry-run"]);
  const cacheOnly = dryRun || Boolean(cli["cache-only"]);
  const cached = (url, raw) => {
    const { host, name } = slug(url, raw ? "html" : "md");
    return existsSync(join(raw ? live.rawCacheRoot : live.cacheRoot, host, name));
  };
  const read = async (url, { raw, maxAgeDays }) => {
    if (cacheOnly && !cached(url, raw))
      throw new Error("not cached (--cache-only or --dry-run reads no network)");
    return fetchPage(url, {
      ...live,
      raw,
      maxAgeDays: cacheOnly ? Number.POSITIVE_INFINITY : maxAgeDays,
      budget,
    });
  };
  return { live, dryRun, cached, read };
}

function loadConsensusEvidence(cli, live) {
  const collected = cli.players ? dirname(cli.players) : join(foreverRoot, "out");
  const placed = placedBySources(collected);
  const evidence = {
    ...loadEvidence(collected, undefined, placed),
    redrawn: installedRedrawn(dirname(collected), live, placed),
  };
  if (!evidence.redrawn.size)
    printLine(
      'skipped rule=old-maps reason="no UiMapAssignment table from tools/forever/db2.mjs; page points on a zone\'s Classic map stand"',
    );
  return evidence;
}

async function consensusMain(cli) {
  const path = cli.config ?? configPath;
  const config = localConfig(path);
  const addons = config.wowRoot ? join(config.wowRoot, "Interface", "AddOns") : null;
  const { questieVersion, areas, maps, questie } = await loadQuestieInputs(cli, addons, path);
  const observedPath = cli.observed ?? join(repoRoot, "data", "observed", "quests.json");
  const observed = readJson(observedPath, {});
  if (!existsSync(observedPath)) printLine(`skipped source=game reason="no ${observedPath}"`);
  const questIds = resolveTargetQuestIds({ cli, addons, path, maps, questie, observed });
  const { live, dryRun, cached, read } = createConsensusWebReader(cli, config);
  const uiMaps = loadUiMapTypes({
    db2Dir: join(foreverRoot, "out", "db2"),
    rawCacheRoot: live.rawCacheRoot,
  });
  const evidence = loadConsensusEvidence(cli, live);
  const answers = questAnswers(cli.foreverdb);
  const foreverdb = answers && (async (id) => answers(id));
  const outDir = cli.out ?? join(repoRoot, "data", "overrides");
  const overridesPath = join(outDir, "quests.json");
  const statePath = join(outDir, "checked.json");
  const write = ({ overrides, state }) => {
    writeAtomic(overridesPath, stableJson(overrides));
    writeAtomic(statePath, stableJson(state));
  };
  const result = await runConsensus({
    questIds,
    questie,
    observed,
    questieVersion,
    areas,
    read,
    cached,
    foreverdb,
    uiMaps,
    evidence,
    players: objectivePlaces(cli.players),
    state: readJson(statePath, {}),
    existing: readJson(overridesPath, {}),
    merge: true,
    progress: (line) => printLine(line),
    checkpoint: dryRun ? null : write,
    maxPages: maxPagesArg(cli["max-pages"]),
    now: () => new Date().toISOString(),
    tooltipMaxAgeDays: cli["tooltip-max-age"] === undefined ? 1 : Number(cli["tooltip-max-age"]),
    tooltipFresh: cli["tooltip-fresh"] ? new Set(readJson(cli["tooltip-fresh"], [])) : null,
  });
  for (const l of result.lines) printLine(l);
  if (dryRun) printLine("dry-run: wrote nothing");
  else {
    if (!questIds.length) write(result);
    printLine(`wrote ${overridesPath}`);
  }
  process.exitCode = result.code;
}

if (import.meta.main) {
  main().catch((error) => {
    console.error(`consensus failed: ${error.stack}`);
    process.exitCode = 1;
  });
}
