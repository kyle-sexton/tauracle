import { createHash } from "node:crypto";
import {
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  renameSync,
  writeFileSync,
} from "node:fs";
import { join } from "node:path";
import { parseArgs } from "node:util";

import { addonRoot, defaultStoreDir, loadConfig, repoRoot, tocInterface } from "./config.mjs";
import { raceSide, SIDE_FACTION } from "./data/quests.mjs";
import { installedFrames } from "./forever/frames.mjs";
import { createEngine, globalAsJson, readGlobals } from "./lua.mjs";
import { byCodeUnit } from "./order.mjs";
import { printLine } from "./print.mjs";
import { laterPhaseQuests } from "./questie-phases.mjs";
import { hasBit, RACES } from "./races.mjs";
import { CONTINENT_MAPS, emptyFacts, readForeverFacts, SIDELINE_SORTS } from "./route-facts.mjs";
import { MODEL } from "./route-model.mjs";
import {
  carryAcross,
  grindCost,
  levelGaps,
  orderTasks,
  questOf,
  questOrderFaults,
  startOfBandQuests,
  tripCost,
  unopened,
} from "./route-planning.mjs";
import { CONTINENTS, FACTIONS, questDataDir, zoneIds } from "./route-zones.mjs";

export { FACTIONS, levelGaps, questDataDir, questOrderFaults, readForeverFacts, unopened, zoneIds };

const QUEST = new Set(["accept", "turnin", "complete"]);
const GUARD = new Set([
  "isOnQuest",
  "isNotOnQuest",
  "isQuestComplete",
  "isQuestNotComplete",
  "isQuestTurnedIn",
  "isQuestAvailable",
]);
const TEXT = new Set([
  "train",
  "trainer",
  "vendor",
  "abandon",
  "usespell",
  "cast",
  "equip",
  "destroy",
  "emote",
  "stable",
]);
const ANY_ID_GUARDS = new Set(["isOnQuest", "isNotOnQuest", "isQuestTurnedIn", "isQuestAvailable"]);
const IGNORED = new Set([
  "mob",
  "itemStat",
  "waypoint",
  "zone",
  "unitscan",
  "subzone",
  "link",
  "cooldown",
  "timer",
  "aura",
  "macro",
  "bankdeposit",
  "bronzetube",
  "showwhiledead",
  "addquestitem",
  "bankwithdraw",
  "clicknext",
  "engrave",
  "countdown",
]);
const FILTER_TYPOS = { Palsadin: "Paladin", Dawrf: "Dwarf", Rogues: "Rogue" };
const fixFilter = (filter) =>
  filter?.replace(/\b(Palsadin|Dawrf|Rogues)\b/g, (word) => FILTER_TYPOS[word]);
const UNCHECKED = new Set(["itemStat"]);
const args = (arg) => arg.split(",").map((s) => s.trim());
const numbers = (arg) =>
  args(arg)
    .map((s) => s.replace(/^\+/, ""))
    .filter(Boolean)
    .map(Number)
    .filter(Number.isFinite);

const oneArticle = (s) => s.replace(/\b(the)\s+the\b/gi, "$1");

const clean = (s) =>
  oneArticle(
    s
      .replace(/\|T[^|]*\|t/g, "")
      .replace(/\|cRXP_[A-Z]+_|\|c[0-9a-fA-F]{8}|\|r/g, "")
      .replace(/::\d+/g, "")
      .replace(/\s+/g, " ")
      .trim(),
  );

export function uncomment(line) {
  const i = line.indexOf("--");
  return i < 0 ? [line, ""] : [line.slice(0, i), line.slice(i)];
}

function splitFilter(line) {
  const code = ` ${uncomment(line)[0]}`;
  const i = code.lastIndexOf(" << ");
  return i < 0
    ? [code.slice(1).trimEnd(), undefined]
    : [code.slice(1, Math.max(i, 1)), fixFilter(code.slice(i + 4).trim()) || undefined];
}

const pct = (s) => Math.round(Number(s) * 100) / 10000;
const leadingNumber = (arg) => Number(/^\s*(-?\d+(?:\.\d+)?)/.exec(arg)?.[1]);
const NUM = "(-?\\d+(?:\\.\\d+)?)";
const WORLD = new RegExp(`^(\\d+)\\/(\\d+),${NUM}[\\d.]*,${NUM}`);

const ZONE_ALIASES = {
  StormwindClassic: "Stormwind City",
  StormwindNew: "Stormwind City",
  EPLClassic: "Eastern Plaguelands",
  EPLNew: "Eastern Plaguelands",
};

const areaIds = (source) =>
  new Map(
    [...source.matchAll(/^\s*\[(\d+)\]\s*=\s*(\d+),/gm)].map((m) => [Number(m[1]), Number(m[2])]),
  );

function resolveZone(name, zones) {
  if (/^\d+$/.test(name)) return Number(name);
  return zones?.get(ZONE_ALIASES[name] ?? name) ?? CONTINENTS[name];
}

const REFRAMED = {
  1412: {
    classic: [2047.917, -272.917, 5137.5, 3425],
    forever: [2479.167, 266.666, 6154.167, 4102.083],
  },
  1433: {
    classic: [-1570.833, -8575, 2170.833, 1447.917],
    forever: [-1681.25, -8575, 2170.834, 1447.916],
  },
  1453: {
    classic: [1380.97, -8278.85, 1344.27, 896.36],
    forever: [1722.92, -7995.83, 1737.504, 1158.34],
  },
};
const round4 = (v) => Math.round(v * 10000) / 10000;

function foreverFrame(uiMapId, name, x, y) {
  const r = REFRAMED[uiMapId];
  if (!r || name === "StormwindNew") return [x, y];
  const [cl, ct, cw, ch] = r.classic;
  const [fl, ft, fw, fh] = r.forever;
  return [round4((fl - (cl - x * cw)) / fw), round4((ft - (ct - y * ch)) / fh)];
}

const OVERLAPPING = {
  1439: { name: "Darkshore", left: 2941.6665, top: 8333.333, w: 6549.9998, h: 4366.6665 },
  1448: { name: "Felwood", left: 1641.6666, top: 7133.333, w: 5749.9996, h: 3833.3333 },
};

const onMap = (r, wx, wy) => {
  const x = (r.left - wx) / r.w;
  const y = (r.top - wy) / r.h;
  return x >= 0 && x <= 1 && y >= 0 && y <= 1 ? [x, y] : null;
};

function worldOf(point) {
  if (point.space === "world") return [point.x, point.y];
  const r = OVERLAPPING[point.uiMapId];
  return point.zx === undefined ? null : [r.left - point.zx * r.w, r.top - point.zy * r.h];
}

function bestOverlappingMap(p, count) {
  if (!OVERLAPPING[p.uiMapId]) return p.uiMapId;
  const w = worldOf(p);
  if (!w) return p.uiMapId;
  let best = p.uiMapId;
  for (const id of Object.keys(OVERLAPPING).map(Number)) {
    if ((count[id] ?? 0) > (count[best] ?? 0) && onMap(OVERLAPPING[id], ...w)) best = id;
  }
  return best;
}

function rehomePoint(p, count) {
  const best = bestOverlappingMap(p, count);
  if (best === p.uiMapId) return;
  if (p.space !== "world") {
    const [x, y] = onMap(OVERLAPPING[best], ...worldOf(p));
    Object.assign(p, { zone: OVERLAPPING[best].name, zx: round4(x), zy: round4(y) });
  }
  p.uiMapId = best;
}

function rehomeGuide(steps) {
  const points = new Set();
  for (const step of steps)
    for (const p of [step.point, ...(step.points ?? [])]) if (p) points.add(p);
  const count = {};
  for (const p of points) count[p.uiMapId] = (count[p.uiMapId] ?? 0) + 1;
  for (const p of points) rehomePoint(p, count);
  return steps;
}

export function checkTypedFrames(frames) {
  const boxes = [
    ...Object.entries(REFRAMED).map(([id, r]) => [id, r.forever]),
    ...Object.entries(OVERLAPPING).map(([id, r]) => [id, [r.left, r.top, r.w, r.h]]),
  ];
  for (const [id, [left, top, w, h]] of boxes) {
    const [from, to] = [frames.toWorld(Number(id), 0, 0), frames.toWorld(Number(id), 1, 1)];
    const client = from && to ? [from.x, from.y, from.x - to.x, from.y - to.y] : [];
    if (![left, top, w, h].every((v, i) => Math.abs(v - client[i]) < 0.1))
      throw new Error(
        `map ${id} is typed as ${[left, top, w, h]} in tools/route.mjs and the client has ${client.map(round4)}`,
      );
  }
}

const RELABEL_YARDS = 40;
const UNANIMOUS = 3;

const POINT_CONTAINERS = new Set(["points", "mobs", "objects", "npcs"]);
const isMapPoint = (v) =>
  typeof v.uiMapId === "number" && typeof v.x === "number" && typeof v.y === "number";

function pointsIn(value, out = []) {
  if (Array.isArray(value)) {
    for (const v of value) pointsIn(v, out);
    return out;
  }
  if (!value || typeof value !== "object") return out;
  if (isMapPoint(value)) {
    out.push(value);
    return out;
  }
  for (const [k, v] of Object.entries(value)) if (POINT_CONTAINERS.has(k)) pointsIn(v, out);
  return out;
}

function elementPlaces(e, q) {
  if (e.kind === "accept") return q.starts ?? [];
  if (e.kind === "turnin") return q.ends ?? [];
  if (e.kind !== "complete") return [];
  return pointsIn(
    [...(q.objectives ?? []), ...(q.extraObjectives ?? [])].filter(
      (o, i) =>
        !e.objective || o.index === e.objective || (o.index === undefined && i + 1 === e.objective),
    ),
  );
}

const CELL = 100;

function tallyCellVotes(cell, w, yards, votes) {
  for (const s of cell ?? []) {
    if (Math.hypot(s.w.x - w.x, s.w.y - w.y) <= yards)
      votes.set(s.uiMapId, (votes.get(s.uiMapId) ?? 0) + 1);
  }
}

function spawnIndex(rows, frames) {
  const cells = new Map();
  for (const r of rows)
    for (const s of r.fields?.spawns ?? []) {
      if (s.x === 0 && s.y === 0) continue;
      const w = frames.toWorld(s.uiMapId, s.x / 100, s.y / 100);
      if (!w) continue;
      const key = `${w.inst}:${Math.floor(w.x / CELL)}:${Math.floor(w.y / CELL)}`;
      (cells.get(key) ?? cells.set(key, []).get(key)).push({ uiMapId: s.uiMapId, w });
    }
  return (w, yards) => {
    const votes = new Map();
    const span = Math.ceil(yards / CELL);
    const cx = Math.floor(w.x / CELL);
    const cy = Math.floor(w.y / CELL);
    for (let i = cx - span; i <= cx + span; i++)
      for (let j = cy - span; j <= cy + span; j++)
        tallyCellVotes(cells.get(`${w.inst}:${i}:${j}`), w, yards, votes);
    return votes;
  };
}

const guideWorld = (p, frames) =>
  p.space === "world"
    ? { x: p.x, y: p.y, inst: p.instance }
    : p.zx === undefined
      ? null
      : frames.toWorld(p.uiMapId, p.zx, p.zy);

const isNearPoint = (a, b) =>
  a.inst === b.inst && Math.hypot(a.x - b.x, a.y - b.y) <= RELABEL_YARDS;

function uniqueTopVote(votes) {
  const [best, n] = [...votes].sort((a, b) => b[1] - a[1])[0] ?? [];
  return best !== undefined && ![...votes].some(([id, k]) => id !== best && k >= n)
    ? best
    : undefined;
}

function stepOwnPlaces(step, quests, frames) {
  const own = [];
  for (const e of step.elements) {
    const q = e.questId && quests.get(e.questId);
    if (!q) continue;
    for (const p of elementPlaces(e, q)) {
      const w = frames.toWorld(p.uiMapId, p.x, p.y);
      if (w) own.push({ uiMapId: p.uiMapId, w });
    }
  }
  return own;
}

function relabelFromStep(p, w, { own, spawnsNear, move, rest }) {
  const votes = new Map();
  for (const o of own)
    if (isNearPoint(o.w, w)) votes.set(o.uiMapId, (votes.get(o.uiMapId) ?? 0) + 1);
  const [best, n] = [...votes].sort((a, b) => b[1] - a[1])[0] ?? [];
  if (best === undefined) {
    rest.push([p, w]);
    return;
  }
  if (best === p.uiMapId || n <= (votes.get(p.uiMapId) ?? 0)) return;
  const store = spawnsNear(w, RELABEL_YARDS);
  if ([...store].some(([id, k]) => id !== best && k >= (store.get(best) ?? 0))) return;
  move(p, w, best);
}

function relabelFallbackPoint(p, w, { moved, spawnsNear, questieNear, move }) {
  const m = moved.find((x) => x.from === p.uiMapId && isNearPoint(x.w, w));
  if (m) {
    move(p, w, m.to);
    return;
  }
  const store = spawnsNear(w, RELABEL_YARDS);
  const only =
    store.size === 1 && [...store.values()][0] >= UNANIMOUS ? [...store.keys()][0] : undefined;
  const best =
    questieNear &&
    (uniqueTopVote(questieNear(w, RELABEL_YARDS)) ??
      (only === undefined ? undefined : uniqueTopVote(questieNear(w, 2 * RELABEL_YARDS))));
  if (best !== undefined && best !== p.uiMapId && uniqueTopVote(store) === best) move(p, w, best);
}

function relabelSteps(steps, quests, frames, spawnsNear, questieNear) {
  const moved = [];
  const rest = [];
  const move = (p, w, to) => {
    const at = frames.toMap(to, w);
    if (!at || at.x < 0 || at.x > 1 || at.y < 0 || at.y > 1) return;
    moved.push({ from: p.uiMapId, to, w });
    if (p.space !== "world" || p.zx !== undefined)
      Object.assign(p, { zone: frames.map(to).name, zx: round4(at.x), zy: round4(at.y) });
    p.uiMapId = to;
  };
  for (const step of steps) {
    const own = stepOwnPlaces(step, quests, frames);
    for (const p of [step.point, ...(step.points ?? [])]) {
      const w = p && guideWorld(p, frames);
      if (w) relabelFromStep(p, w, { own, spawnsNear, move, rest });
    }
  }
  for (const [p, w] of rest) relabelFallbackPoint(p, w, { moved, spawnsNear, questieNear, move });
  return steps;
}

const targetsName = (targets, name) =>
  targets.some((t) => {
    const a = t.toLowerCase();
    const b = name.toLowerCase();
    return a === b || b.startsWith(`${a} `) || a.startsWith(`${b} `);
  });

function dropLostTargets(step, quests, npcs) {
  const kept = step.elements
    .filter((e) => e.kind === "accept" || e.kind === "turnin")
    .map((e) => ({ kind: e.kind, quest: quests.get(e.questId) }));
  const names = kept
    .flatMap(({ kind, quest }) => (kind === "accept" ? quest?.starters : quest?.finishers) ?? [])
    .map((id) => npcs.get(id)?.name)
    .filter(Boolean);
  const gone = step.elements.filter(
    (e) =>
      e.lost &&
      kept.every((k) => k.quest) &&
      !targetsName([e.name], names.find((n) => targetsName([e.name], n)) ?? ""),
  );
  for (const e of step.elements) delete e.lost;
  if (!gone.length) return;
  step.elements = step.elements.filter((e) => !gone.includes(e));
  const object =
    !step.elements.some((e) => e.kind === "target") &&
    kept.find((k) => k.kind === "accept" && k.quest.startObject)?.quest.startObject;
  for (const e of gone)
    step.text = step.text?.replace(`Talk to ${e.name}`, "").replace(/\s+/g, " ").trim();
  step.text = [step.text, object && `Accept at ${object}`].filter(Boolean).join(". ") || undefined;
  if (step.text === undefined) delete step.text;
}

const singular = (word) => word.toLowerCase().replace(/s$/, "");

function splitStepAdvice(step, inGuide, collects) {
  if (!step.text || step.textIf) return;
  const own = new Set(step.elements.map((e) => e.questId));
  const kept = [];
  for (const sentence of step.text.split(/(?<=[.!?])\s+/)) {
    const noun = /\bhave \d+(?:-\d+)? ([a-z]+)\b/i.exec(sentence)?.[1];
    const questIds = noun ? [...inGuide].filter((id) => collects(id, singular(noun))) : [];
    if (questIds.length && !questIds.some((id) => own.has(id))) {
      step.advice ??= [];
      step.advice.push({ text: sentence, questIds });
    } else kept.push(sentence);
  }
  if (step.advice) step.text = kept.join(" ") || undefined;
}

export function adviceForOtherQuests(steps, quests) {
  const inGuide = new Set(steps.flatMap((s) => s.elements.map((e) => e.questId)).filter(Boolean));
  const collects = (id, noun) =>
    (quests.get(id)?.objectives ?? []).some(
      (o) => o.kind === "item" && singular(o.name?.split(" ").at(-1) ?? "") === noun,
    );
  for (const step of steps) splitStepAdvice(step, inGuide, collects);
  return steps;
}

function findMissingTargetName(e, targets, { quests, npcs, ours, standsNear }) {
  const q = (e.kind === "accept" || e.kind === "turnin") && quests.get(e.questId);
  const givers = ((q ? (e.kind === "accept" ? q.starters : q.finishers) : null) ?? [])
    .map((id) => npcs.get(id))
    .filter(ours);
  if (!givers.length || givers.some((n) => targetsName(targets, n.name))) return null;
  return givers.find(standsNear)?.name ?? null;
}

function addMissingStepTargets(step, { quests, npcs, ours, frames }) {
  if (step.elements.some((e) => e.lost)) dropLostTargets(step, quests, npcs);
  const targets = step.elements.filter((e) => e.kind === "target" && e.name).map((e) => e.name);
  if (!targets.length) return;
  const at = [step.point, ...(step.points ?? [])]
    .filter(Boolean)
    .map((p) => guideWorld(p, frames))
    .filter(Boolean);
  const standsNear = (n) =>
    (n.points ?? []).some((p) => {
      const w = frames.toWorld(p.uiMapId, p.x, p.y);
      return (
        w && at.some((a) => a.inst === w.inst && Math.hypot(a.x - w.x, a.y - w.y) <= RELABEL_YARDS)
      );
    });
  for (const e of step.elements) {
    const name = findMissingTargetName(e, targets, { quests, npcs, ours, standsNear });
    if (!name) continue;
    targets.push(name);
    step.elements.push({ kind: "target", name });
  }
}

export function completeTargets(steps, quests, npcs, faction, frames) {
  const side = FACTION_LETTER[faction];
  const ours = (n) => n && (!side || !n.friendly || n.friendly.includes(side));
  for (const step of steps) addMissingStepTargets(step, { quests, npcs, ours, frames });
  return steps;
}

function parsePoint(arg, zones) {
  const comment = /--c:([^,]+),([\d.]+),([\d.]+)/.exec(arg);
  const world = WORLD.exec(arg);
  const zone = {};
  if (comment) {
    const name = comment[1].trim();
    const [zx, zy] = foreverFrame(
      world ? Number(world[1]) : resolveZone(name, zones),
      name,
      pct(comment[2]),
      pct(comment[3]),
    );
    Object.assign(zone, { zone: name, zx, zy });
  }
  if (world)
    return {
      kind: "world",
      point: {
        uiMapId: Number(world[1]),
        instance: Number(world[2]),
        x: Number(world[3]),
        y: Number(world[4]),
        ...zone,
        space: "world",
      },
    };
  const named = /^([^,]+),([\d.]+),([\d.]+)/.exec(arg);
  if (named) {
    const name = named[1].trim();
    const uiMapId = resolveZone(name, zones);
    const [zx, zy] = foreverFrame(uiMapId, name, pct(named[2]), pct(named[3]));
    return {
      kind: "zone",
      name,
      resolved: uiMapId !== undefined,
      point: { zone: name, zx, zy, uiMapId, space: "map" },
    };
  }
  return { kind: "unresolved" };
}

const ignore = (report, what) => {
  report.ignored[what] = (report.ignored[what] ?? 0) + 1;
};

function parseLine(arg, zones) {
  const [zone, ...rest] = args(arg);
  const numbers = rest.map(Number);
  if (numbers.length < 4 || numbers.length % 2 || !numbers.every(Number.isFinite)) return null;
  const pairs = [];
  for (let i = 0; i < numbers.length; i += 2) pairs.push([numbers[i], numbers[i + 1]]);
  const world = /^\+?(\d+)\/(\d+)$/.exec(zone);
  if (world)
    return { uiMapId: Number(world[1]), instance: Number(world[2]), space: "world", points: pairs };
  const name = zone.replace(/^\+/, "");
  const uiMapId = resolveZone(name, zones);
  if (uiMapId === undefined) return null;
  return { uiMapId, points: pairs.map(([x, y]) => foreverFrame(uiMapId, name, pct(x), pct(y))) };
}

function parsePin(arg, zones) {
  const [zone, x, y, ...label] = args(arg);
  const uiMapId = resolveZone(zone ?? "", zones);
  if (
    uiMapId === undefined ||
    !Number.isFinite(Number(x)) ||
    !Number.isFinite(Number(y)) ||
    x === "" ||
    y === ""
  )
    return null;
  const text = clean(label.join(","));
  const [fx, fy] = foreverFrame(uiMapId, zone, pct(x), pct(y));
  return { uiMapId, x: fx, y: fy, ...(text ? { label: text } : {}) };
}

function xpRateKeeps(value) {
  const m = /^([<>]?)\s*(\d+\.?\d*)-?(\d*\.?\d*)/.exec(value.trim());
  if (!m) return true;
  let min = Number(m[2]);
  let max = m[3] ? Number(m[3]) : 0xfff;
  if (m[1] === "<") [min, max] = [0, Number(m[2]) - 1e-4];
  else if (m[1] === ">") [min, max] = [Number(m[2]) + 1e-4, 0xfff];
  return 1 >= min && 1 <= max;
}

const GATES = {
  season: (value) =>
    value
      .split(/[,;\s]+/)
      .filter(Boolean)
      .some((s) => Number(s) === 0),
  som: () => false,
  ssf: () => false,
  hardcore: (_value, variant) => variant === "survival",
  softcore: (_value, variant) => variant !== "survival",
  xprate: (value) => xpRateKeeps(value),
};

const anyOf = (a, rest) => (typeof rest === "string" ? `${a}/(${rest})` : rest || a);
const allOf = (a, rest) => (typeof rest === "string" ? `${a} (${rest})` : rest && a);

function keepForVariant(tagLines, variant) {
  const hides = [];
  for (const [tag, keeps] of Object.entries(GATES)) {
    let hide = false;
    const lines = tagLines.filter((l) => l.tag === tag);
    for (let i = lines.length - 1; i >= 0; i -= 1) {
      const drop = !keeps(lines[i].value, variant);
      const filter = lines[i].filter;
      if (filter) hide = drop ? anyOf(`(${filter})`, hide) : allOf(`!(${filter})`, hide);
      else hide = drop;
    }
    if (typeof hide === "string") hides.push(hide);
    else if (hide) return { keep: false };
  }
  return { keep: true, ...(hides.length ? { hide: hides.map((h) => `(${h})`).join("/") } : {}) };
}

function xpText({ level, xp }) {
  if (!xp) return `Grind to level ${level}`;
  if (xp < 0) return `Grind until you are ${-xp} xp away from level ${level}`;
  if (xp >= 1) return `Grind until you are ${xp} xp into level ${level}`;
  return `Grind until you are ${Math.round(xp * 100)}% into level ${level}`;
}

const STANDING = {
  hated: 1,
  hostile: 2,
  unfriendly: 3,
  neutral: 4,
  friendly: 5,
  honored: 6,
  revered: 7,
  exalted: 8,
};

function parseReputation(arg) {
  const [faction, str = "", value, skip] = args(arg);
  const factionId = Number(faction);
  const m = /(<?)\s*([\da-z]+)([+.-]?\d*)/i.exec(str.replace(/ /g, ""));
  const standing = m ? (STANDING[m[2].toLowerCase()] ?? Number(m[2])) : Number.NaN;
  if (!factionId || !Number.isInteger(standing) || standing < 1) return null;
  const v = value === undefined ? undefined : /(<?)\s*(-?\d+\.?\d*)/.exec(value);
  const below = value === undefined ? m[1] === "<" : v?.[1] === "<";
  const amount = Number(value) || Number(value === undefined ? m[3] : v?.[2]) || 0;
  return {
    factionId,
    standing,
    ...(amount ? { value: amount } : {}),
    ...(skip ? { guard: below ? "minreputation" : "belowreputation" } : {}),
  };
}

const CAUTION = /^(be careful|careful|beware|watch out|avoid)\b/i;

export function splitCautions(line) {
  const sentences = line.split(/(?<=[.!?])\s+/).filter((s) => s !== "");
  const cautions = sentences.filter((s) => CAUTION.test(s));
  const rest = sentences.filter((s) => !CAUTION.test(s));
  return { text: rest.length > 0 ? rest.join(" ") : line, cautions };
}

function parseTagLine(line, { step, tagLines, filtered }) {
  const [, tag, value = ""] = /^#(\w+)\s*(.*)$/.exec(uncomment(line)[0]) ?? [];
  if (!tag) return;
  const [, word, rawFilter] = /^(.*?)\s*<<\s*(.*)$/.exec(value.trim()) ?? [null, value.trim()];
  const filter = fixFilter(rawFilter?.trim()) || undefined;
  const entry = filter ? { value: word, filter } : { value: word };
  tagLines.push({ tag, ...entry });
  if (filtered[tag]) filtered[tag].push(entry);
  if (tag === "level" && Number(word) > 0)
    step.guards.push({ kind: "minlevel", level: Number(word), ...(filter ? { filter } : {}) });
}

function parseTextLine(line, { step, texts }) {
  const [body, filter] = splitFilter(line.replace(/^(>>|\+|\*)/, ""));
  const text = clean(body);
  if (/cRXP_WARN_/.test(body)) {
    step.warnings.push(filter ? { text, filter } : text);
    return;
  }
  const split = splitCautions(text);
  for (const caution of split.cautions)
    step.warnings.push(filter ? { text: caution, filter } : caution);
  if (split.text) texts.push(filter ? { value: split.text, filter } : { value: split.text });
}

function handleQuestDirective({ directive, arg, words, withFilter, step }) {
  const [questId, second, objMax] = args(arg).map(Number);
  let id = questId;
  let extra =
    directive === "complete" && second
      ? { objective: second, ...(objMax > 0 ? { objMax } : {}) }
      : directive === "turnin" && second > 0
        ? { reward: second }
        : {};
  if (directive === "turnin" && questId < 0) {
    id = -questId;
    extra = { skipIfMissing: true, ...(second > 0 ? { skipIfIncomplete: true } : {}) };
  } else if (directive === "complete" && questId < 0) {
    id = -questId;
    extra = { ...extra, skipIfMissing: true };
  }
  step.elements.push(
    withFilter({ kind: directive, questId: id, ...extra, ...(words ? { text: words } : {}) }),
  );
}

function handleXpDirective({ directive, arg, words, withFilter, step, report }) {
  const x = /^([<>]?)\s*(\d+)(?:([+-])(\d+)|(\.\d+))?\s*(,\s*-?\d+)?/.exec(arg.trim());
  if (!x) {
    ignore(report, directive);
    return;
  }
  const [, op, level, sign, amount, fraction, skip] = x;
  const xp = amount
    ? sign === "-"
      ? -Number(amount)
      : Number(amount)
    : fraction
      ? Number(fraction)
      : undefined;
  const reached = { level: Number(level), ...(xp ? { xp } : {}) };
  if (skip)
    step.guards.push(withFilter({ kind: op === "<" ? "minlevel" : "belowlevel", ...reached }));
  else step.elements.push(withFilter({ kind: "xp", ...reached, text: words ?? xpText(reached) }));
}

const DIRECTIVE_HANDLERS = {
  goto({ arg, rest, withFilter, step, report, zones, gotos }) {
    const p = parsePoint(`${arg.trim()} ${uncomment(rest)[1]}`, zones);
    report[p.kind] += 1;
    if (p.kind === "zone" && !p.resolved) {
      step.unresolvedZone = p.name;
      report.unresolved += 1;
      report.unresolvedZones[p.name] = (report.unresolvedZones[p.name] ?? 0) + 1;
    }
    if (p.point) gotos.push(withFilter({ point: p.point }));
    const [, , , radius, optional] = args(arg);
    if (Number(radius) > 0 && !optional) step.arrive = true;
  },
  line({ arg, withFilter, step, report, zones }) {
    const line = parseLine(arg, zones);
    if (!line) return ignore(report, "line");
    step.lines ??= [];
    step.lines.push(withFilter(line));
  },
  pin({ arg, withFilter, step, report, zones }) {
    const pin = parsePin(arg, zones);
    if (!pin) return ignore(report, "pin");
    step.pins ??= [];
    step.pins.push(withFilter(pin));
  },
  fp({ arg, words, withFilter, step }) {
    const [location, flags] = args(arg);
    const text = words ?? oneArticle(`Get the ${location} flight path`);
    if (location && !(Number(flags) % 2 === 1))
      step.elements.push(withFilter({ kind: "fp", location, text }));
    else step.elements.push(withFilter({ kind: "text", text }));
  },
  deathskip({ withFilter, step }) {
    step.elements.push(withFilter({ kind: "deathskip" }));
  },
  acceptmultiple({ directive, arg, words, withFilter, step, report }) {
    const questIds = numbers(arg);
    if (questIds.length)
      step.elements.push(
        withFilter({ kind: "acceptany", questIds, ...(words ? { text: words } : {}) }),
      );
    else ignore(report, directive);
  },
  reputation({ directive, arg, words, withFilter, step, report }) {
    const rep = parseReputation(arg);
    if (!rep) ignore(report, directive);
    else if (rep.guard)
      step.guards.push(
        withFilter({
          kind: rep.guard,
          factionId: rep.factionId,
          standing: rep.standing,
          ...(rep.value ? { value: rep.value } : {}),
        }),
      );
    else step.elements.push(withFilter({ kind: "text", text: words ?? directive }));
  },
  fly({ arg, words, withFilter, step }) {
    const location = arg.trim();
    step.elements.push(withFilter({ kind: "fly", location, text: words ?? `Fly to ${location}` }));
  },
  hs({ directive, words, withFilter, step }) {
    step.elements.push(withFilter({ kind: directive, text: words ?? directive }));
  },
  home({ directive, arg, words, withFilter, step }) {
    const [areaId] = numbers(arg);
    step.elements.push(
      withFilter({ kind: directive, ...(areaId ? { areaId } : {}), text: words ?? directive }),
    );
  },
  bindlocation({ arg, withFilter, step }) {
    const [areaId, flags = 0] = numbers(arg);
    step.guards.push(
      withFilter({ kind: "bindlocation", areaId, ...(flags % 2 === 1 ? { reverse: true } : {}) }),
    );
  },
  gossipoption({ arg, words, withFilter, step }) {
    step.elements.push(
      withFilter({ kind: "gossip", options: numbers(arg), ...(words ? { text: words } : {}) }),
    );
  },
  skipgossipid({ arg, words, withFilter, step }) {
    step.elements.push(
      withFilter({ kind: "gossip", options: numbers(arg), ...(words ? { text: words } : {}) }),
    );
  },
  skipgossip({ arg, withFilter, step }) {
    const choices = numbers(arg);
    step.elements.push(withFilter({ kind: "skipgossip", ...(choices.length ? { choices } : {}) }));
  },
  use({ directive, arg, words, withFilter, step, report }) {
    const [itemId] = numbers(arg);
    if (itemId)
      step.elements.push(withFilter({ kind: "use", itemId, ...(words ? { text: words } : {}) }));
    else ignore(report, directive);
  },
  target({ arg, withFilter, step }) {
    for (const name of args(arg)
      .map((s) => s.replace(/^\+/, "").replace(/::\d+$/, ""))
      .filter(Boolean)) {
      step.elements.push(withFilter({ kind: "target", name }));
    }
  },
  collect({ directive, arg, withFilter, step, report }) {
    const [item, count, questId, objFlags = 0, flags = 0] = args(arg).map(Number);
    const held = item > 0 ? { item, count: count > 0 ? count : 1 } : {};
    if (!(questId > 0)) ignore(report, directive);
    else if (flags < 0 || (flags & 1) === 1)
      step.elements.push(withFilter({ kind: "collect", questId, ...held }));
    else
      step.elements.push(
        withFilter({ kind: "complete", questId, ...held, objFlags: Math.max(objFlags, 0) }),
      );
  },
  disablecheckbox({ withFilter, step }) {
    step.elements.push(withFilter({ kind: "nocount" }));
  },
  xp: handleXpDirective,
  maxlevel({ arg, withFilter, step }) {
    step.guards.push(withFilter({ kind: "maxlevel", level: leadingNumber(arg) }));
  },
  money({ directive, arg, withFilter, step, report }) {
    const [amount] = arg.split(",");
    const m = /^\s*([<>])\s*(\d+\.?\d*)/.exec(amount);
    if (m)
      step.guards.push(
        withFilter({ kind: "money", op: m[1], copper: Math.round(Number(m[2]) * 1e4) }),
      );
    else ignore(report, directive);
  },
  itemcount({ directive, arg, withFilter, step, report }) {
    const [ids = "", count = ""] = arg.split(",");
    const items = (ids.match(/\d+/g) ?? []).map(Number);
    const m = /([<>]?)(=?)\s*(\d+)/.exec(count.replace(/ /g, ""));
    if (!items.length || !m) return ignore(report, directive);
    step.guards.push(
      withFilter({
        kind: "itemcount",
        items,
        count: Number(m[3]),
        ...(m[1] ? { op: m[1] } : {}),
        ...(m[2] ? { eq: true } : {}),
      }),
    );
  },
  skill({ directive, arg, withFilter, step, report }) {
    const [name, level = "", skipstep] = args(arg);
    const m = /(<?)\s*(\d+)/.exec(level.replace(/ /g, ""));
    if (
      !name ||
      !m ||
      skipstep === undefined ||
      skipstep === "" ||
      !Number.isFinite(Number(skipstep))
    )
      return ignore(report, directive);
    step.guards.push(
      withFilter({
        kind: "skill",
        skill: name.toLowerCase(),
        level: Number(m[2]),
        ...(m[1] ? { below: true } : {}),
      }),
    );
  },
  dungeon({ arg, withFilter, step }) {
    const name = arg.trim();
    step.guards.push(
      withFilter({
        kind: "dungeon",
        name: name.replace(/^!/, ""),
        ...(name.startsWith("!") ? { without: true } : {}),
      }),
    );
  },
  group({ arg, withFilter, step }) {
    const [size] = numbers(arg);
    step.guards.push(withFilter({ kind: "group", ...(size ? { size } : {}) }));
  },
  solo({ withFilter, step }) {
    step.guards.push(withFilter({ kind: "solo" }));
  },
  zoneskip({ directive, arg, withFilter, step, report, zones }) {
    const [names = "", flags = ""] = args(arg);
    const maps = names.split(/[+/]/).map((n) => resolveZone(n.trim(), zones));
    if (!maps.length || !maps.every((m) => m !== undefined)) return ignore(report, directive);
    step.guards.push(
      withFilter({ kind: "zoneskip", maps, ...(Number(flags) & 1 ? { reverse: true } : {}) }),
    );
  },
  subzoneskip({ directive, arg, withFilter, step, report }) {
    const [areaId, flags = 0] = numbers(arg);
    if (!areaId) return ignore(report, directive);
    step.guards.push(
      withFilter({
        kind: "subzoneskip",
        areaId,
        ...(flags & 1 ? { reverse: true } : {}),
        ...(flags & 2 ? { mapless: true } : {}),
      }),
    );
  },
};

function handleTextDirective({ directive, arg, words, withFilter, step }) {
  if (directive === "train") {
    const [spellId, flags = 0] = numbers(arg);
    if (spellId && flags % 2 === 1)
      step.guards.push(
        withFilter({ kind: "train", spellId, ...(flags & 2 ? { reverse: true } : {}) }),
      );
  }
  step.elements.push(withFilter({ kind: "text", text: words ?? directive }));
}

function handleFallbackDirective({ directive, arg, words, withFilter, step, report }) {
  if (GUARD.has(directive)) {
    const ids = ANY_ID_GUARDS.has(directive) ? numbers(arg) : [leadingNumber(arg)];
    step.guards.push(
      withFilter({
        kind: directive,
        questId: ids[0],
        ...(ids.length > 1 ? { questIds: ids } : {}),
      }),
    );
    return;
  }
  if (TEXT.has(directive)) return handleTextDirective({ directive, arg, words, withFilter, step });
  if (IGNORED.has(directive)) {
    ignore(report, directive);
    if (UNCHECKED.has(directive)) step.unchecked = true;
    return;
  }
  report.unknown[directive] = (report.unknown[directive] ?? 0) + 1;
}

function parseDirectiveLine(line, ctx) {
  const m = /^\.(\w+)\s*(.*)$/.exec(line);
  if (!m) return;
  const [, directive, rest] = m;
  const [body, filter] = splitFilter(rest);
  const [arg, say] = body.split(/\s*>>\s*/);
  const words = say ? clean(say) : undefined;
  const withFilter = (e) => (filter ? { ...e, filter } : e);
  const payload = { ...ctx, directive, rest, arg, words, withFilter };
  if (Object.hasOwn(DIRECTIVE_HANDLERS, directive)) return DIRECTIVE_HANDLERS[directive](payload);
  if (QUEST.has(directive)) return handleQuestDirective(payload);
  return handleFallbackDirective(payload);
}

function finalizeStepTags(step, tagLines, filtered) {
  const optional = tagLines.filter((l) => l.tag === "optional");
  if (optional.some((l) => !l.filter)) step.optional = true;
  else if (optional.length) step.optionalIf = optional.map(({ filter }) => ({ filter }));
  for (const [tag, lines] of Object.entries(filtered)) {
    if (!lines.length) continue;
    if (lines[0].filter) step[`${tag}If`] = lines;
    else step[tag] = lines[0].value;
  }
  if (tagLines.some((l) => l.tag === "sticky")) step.sticky = true;
  const requires = tagLines.find((l) => l.tag === "requires" && !l.filter)?.value;
  if (requires) step.requires = requires;
}

function finalizeStep({ step, tagLines, filtered, texts, gotos }) {
  if (gotos.length) {
    step.point = gotos[0].point;
    if (gotos.length > 1) step.points = gotos.slice(1).map(({ point: { zone, ...p } }) => p);
    if (gotos.some((g) => g.filter)) step.gotoIf = gotos;
  }
  const plain = texts
    .filter((t) => !t.filter)
    .map((t) => t.value)
    .join(" ");
  if (plain) step.text = plain;
  if (texts.some((t) => t.filter)) step.textIf = texts;
  finalizeStepTags(step, tagLines, filtered);
  coverRewardSplits(step);
}

function parseStep(lines, report, zones) {
  const step = { elements: [], guards: [], warnings: [] };
  const tagLines = [];
  const filtered = { completewith: [], label: [] };
  const texts = [];
  const gotos = [];
  for (const raw of lines) {
    const line = raw.trim();
    if (!line || line.startsWith("--")) continue;
    if (line.startsWith("#")) parseTagLine(line, { step, tagLines, filtered });
    else if (line.startsWith(">>") || line.startsWith("+") || line.startsWith("*"))
      parseTextLine(line, { step, texts });
    else parseDirectiveLine(line, { step, report, zones, gotos });
  }
  finalizeStep({ step, tagLines, filtered, texts, gotos });
  return { step, tagLines };
}

function coverRewardSplits(step) {
  const splits = new Map();
  for (const e of step.elements) {
    if (e.kind === "turnin") {
      if (!splits.has(e.questId)) splits.set(e.questId, []);
      splits.get(e.questId).push(e);
    }
  }
  for (const [questId, list] of splits) {
    if (list.length < 2 || list.some((e) => !e.filter) || !list.some((e) => e.reward)) continue;
    const last = list[list.length - 1];
    const text = list.find((e) => e.text)?.text;
    step.elements.splice(step.elements.indexOf(last) + 1, 0, {
      kind: "turnin",
      questId,
      filter: `!(${list.map((e) => `(${e.filter})`).join("/")})`,
      ...(text ? { text } : {}),
    });
  }
}

const GUIDE_TEXT_TAGS = new Set(["name", "group", "defaultfor", "subgroup"]);

function parseGuideHeaderLine(raw, guide, next) {
  const line = uncomment(raw)[0].trim();
  const tag = /^#(\w+)\s*(.*)$/.exec(line);
  if (tag?.[1] === "next") {
    const [names, filter] = tag[2].split(/\s*<<\s*/);
    for (const name of names
      .split(";")
      .map((s) => s.trim())
      .filter(Boolean))
      next.push(filter ? `${name} << ${filter.trim()}` : name);
  } else if (tag && GUIDE_TEXT_TAGS.has(tag[1])) guide[tag[1]] = tag[2].trim();
  else if (tag?.[1] === "maxlevel") guide.maxlevel = leadingNumber(tag[2]);
  else if (tag?.[1] === "hardcore") guide.variant = "survival";
  else if (line.startsWith("<<")) guide.filter = line.slice(2).trim();
}

function parseGuideHeader(header, guide) {
  const next = [];
  for (const raw of header.split(/\r?\n/)) parseGuideHeaderLine(raw, guide, next);
  if (next.length) guide.next = next.join(";");
}

function parseGuide(text, variant, faction, report, zones) {
  const [header, ...chunks] = text.split(/^\s*step\b/m);
  const guide = { variant, faction, steps: [] };
  parseGuideHeader(header, guide);
  const parsed = chunks.map((chunk) => {
    const [first, ...lines] = chunk.split(/\r?\n/);
    const { step, tagLines } = parseStep(lines, report, zones);
    const filter = fixFilter(/<<\s*(.+)$/.exec(uncomment(first)[0])?.[1]?.trim());
    const { keep, hide } = keepForVariant(tagLines, guide.variant);
    if (filter && hide) step.filter = `(${filter}) !(${hide})`;
    else if (filter || hide) step.filter = filter ?? `!(${hide})`;
    return { step, keep };
  });
  const keep = new Set(parsed.filter((p) => p.keep).map((p) => p.step));
  guide.steps = rehomeGuide(
    keepSteps(
      parsed.map((p) => p.step),
      (step) => keep.has(step),
    ),
  );
  return guide;
}

const emptyReport = () => ({
  listed: 0,
  skipped: 0,
  parsed: 0,
  world: 0,
  zone: 0,
  unresolved: 0,
  unresolvedZones: {},
  ignored: {},
  unknown: {},
});

function mergeCounts(report, own) {
  report.world += own.world;
  report.zone += own.zone;
  for (const key of ["ignored", "unknown"])
    for (const [k, n] of Object.entries(own[key])) report[key][k] = (report[key][k] ?? 0) + n;
}

export function compileGuideText(text, { variant = "standard", faction, zones } = {}) {
  const report = emptyReport();
  return { guide: parseGuide(text, variant, faction, report, zones), report };
}

const guideKind = (text) => /^\s*#guideKind\s+(\S+)/m.exec(text.split(/^\s*step\b/m)[0])?.[1];

export const EXTRA_GUIDES = [
  "Guides/RestedXP Horde 20-30.lua",
  "Guides/RestedXP Alliance 23-30.lua",
];

function routeFiles(rxpDir) {
  const read = (file) => () => readFileSync(join(rxpDir, ...file.split("/")), "utf8");
  const list = readFileSync(join(rxpDir, "Guides", "GuideList-forever.xml"), "utf8");
  const listed = [...list.matchAll(/<Script file="([^"]+)"/g)].map((m) => {
    const file = m[1];
    const variant =
      file.startsWith("Guides/forever/") && !file.includes("/dungeon/")
        ? "standard"
        : file.startsWith("Guides/SurvivalGuide/")
          ? "survival"
          : null;
    return { file, variant, read: read(file) };
  });
  const extra = EXTRA_GUIDES.filter((file) => existsSync(join(rxpDir, ...file.split("/")))).map(
    (file) => ({ file, variant: "standard", extra: true, read: read(file) }),
  );
  return [...listed, ...extra];
}

function keepSteps(steps, keep) {
  const kept = [];
  let pending = [];
  const own = (step) => [
    ...(step.label ? [[{ value: step.label }]] : step.labelIf ? [step.labelIf] : []),
    ...(step.labels ?? []),
  ];
  const give = (step, labels) => {
    if (labels.length) step.labels = [...(step.labels ?? []), ...labels];
  };
  for (const step of steps) {
    if (keep(step)) {
      give(step, pending);
      pending = [];
      kept.push(step);
    } else pending.push(...own(step));
  }
  if (pending.length && kept.length) give(kept[kept.length - 1], pending);
  return kept;
}

export function keepKnownQuests(guide, questIds) {
  const before = guide.steps.length;
  guide.steps = keepSteps(guide.steps, (step) => {
    const quests = step.elements.filter((e) => QUEST.has(e.kind));
    if (!quests.length) return true;
    step.elements.forEach((e, i) => {
      const next =
        e.kind === "target" &&
        step.elements.slice(i + 1).find((x) => x.kind === "target" || QUEST.has(x.kind));
      if (next && (next.kind === "accept" || next.kind === "turnin") && !questIds.has(next.questId))
        e.lost = true;
    });
    step.elements = step.elements.filter((e) => !QUEST.has(e.kind) || questIds.has(e.questId));
    return step.elements.some((e) => QUEST.has(e.kind));
  });
  return before - guide.steps.length;
}

const nextNames = (next) =>
  (next ?? "")
    .split(";")
    .map((entry) => {
      const name = entry.split("<<")[0].trim();
      return name.slice(name.lastIndexOf("\\") + 1);
    })
    .filter(Boolean);

function linkExtraGuides(guides) {
  const extra = guides.filter((g) => g.extra);
  for (const guide of guides) {
    if (!guide.next) continue;
    const peers = guides.filter(
      (g) =>
        g.variant === guide.variant &&
        (g.faction === undefined || guide.faction === undefined || g.faction === guide.faction),
    );
    if (nextNames(guide.next).some((name) => peers.some((g) => g.name === name))) continue;
    const ahead = extra.filter((g) => peers.includes(g));
    const from = firstLevel(guide.name) ?? 0;
    const top = topLevel(guide.name) ?? 0;
    if (guide.extra && top >= Math.max(...ahead.map((g) => topLevel(g.name) ?? 0))) continue;
    const onward = ahead
      .filter(
        (g) =>
          (firstLevel(g.name) ?? 0) > from &&
          (!guide.extra || (firstLevel(g.name) ?? 0) <= top + 1),
      )
      .sort((a, b) => (firstLevel(a.name) ?? 99) - (firstLevel(b.name) ?? 99));
    if (onward.length) guide.next = [guide.next, ...onward.map((g) => g.name)].join(";");
  }
}

const firstLevel = (name) => Number(/^(\d+)/.exec(name ?? "")?.[1] ?? Number.NaN) || undefined;
const topLevel = (name) => Number(/^\d+-(\d+)/.exec(name ?? "")?.[1] ?? Number.NaN) || undefined;

export function guideHash(rxpDir) {
  const hash = createHash("sha256");
  for (const f of routeFiles(rxpDir)) if (f.variant) hash.update(f.read());
  return { version: rxpVersion(rxpDir), hash: hash.digest("hex").slice(0, 16) };
}

const rxpVersion = (rxpDir) =>
  /^## Version:\s*(\S+)/m.exec(readFileSync(join(rxpDir, "RXPGuides.toc"), "utf8"))?.[1] ??
  "unknown";

function postprocessGuide(guide, opts) {
  const { quests, sides, frames, spawnsNear, questieNear, npcs } = opts;
  if (quests) arrivalQuests(guide, quests);
  if (quests && sides) sideQuests(guide, quests, sides);
  if (quests && frames && spawnsNear)
    relabelSteps(guide.steps, quests, frames, spawnsNear, questieNear);
  if (quests && npcs && frames) completeTargets(guide.steps, quests, npcs, guide.faction, frames);
  if (quests) adviceForOtherQuests(guide.steps, quests);
  guide.steps = placeSticky(guide.steps);
  guide.steps.forEach((s, i) => {
    delete s.unresolvedZone;
    delete s.arrive;
    for (const e of s.elements) delete e.lost;
    if (s.n === i + 1) delete s.n;
  });
}

function compileRouteSource(source, { variant, extra, report, opts }) {
  const faction = /if faction == "Alliance" then return end/.test(source)
    ? "Horde"
    : /if faction == "Horde" then return end/.test(source)
      ? "Alliance"
      : undefined;
  const compiled = [];
  for (const m of source.matchAll(/RXPGuides\.RegisterGuide\(\s*\[\[([\s\S]*?)\]\]\s*\)/g)) {
    const kind = guideKind(m[1]);
    if (kind) {
      report.notLeveling[kind] = (report.notLeveling[kind] ?? 0) + 1;
      continue;
    }
    const own = extra ? emptyReport() : report;
    const guide = parseGuide(m[1], variant, faction, own, opts.zones);
    guide.steps.forEach((s, i) => {
      s.n = i + 1;
    });
    if (extra) {
      const before = guide.steps.length;
      guide.steps = keepSteps(guide.steps, (s) => s.unresolvedZone === undefined);
      guide.extra = true;
      guide.dropped = before - guide.steps.length + keepKnownQuests(guide, opts.questIds);
      report.dropped += guide.dropped;
      mergeCounts(report, own);
    }
    postprocessGuide(guide, opts);
    compiled.push(guide);
  }
  return compiled;
}

export function compileRoutes(rxpDir, opts = {}) {
  const files = routeFiles(rxpDir);
  const report = {
    ...emptyReport(),
    listed: files.filter((f) => !f.extra).length,
    extra: 0,
    extraSkipped: 0,
    dropped: 0,
    notLeveling: {},
  };
  const guides = [];
  for (const { variant, extra, read } of files) {
    if (!variant) {
      report.skipped += 1;
      continue;
    }
    if (extra && !opts.questIds) {
      report.extraSkipped += 1;
      continue;
    }
    if (extra) report.extra += 1;
    else report.parsed += 1;
    guides.push(...compileRouteSource(read(), { variant, extra, report, opts }));
  }
  if (report.extra) linkExtraGuides(guides);
  Object.assign(report, guideHash(rxpDir));
  return { guides, report };
}

const COUNTED = new Set(["accept", "acceptany", "turnin", "complete", "collect", "xp", "fp"]);

export function arrivalQuests(guide, quests) {
  const completes = new Set(
    guide.steps.flatMap((s) =>
      s.elements.filter((e) => e.kind === "complete").map((e) => e.questId),
    ),
  );
  for (const s of guide.steps) {
    const onQuest = s.guards.filter((g) => g.kind === "isOnQuest");
    if (!s.arrive || onQuest.length !== 1 || s.elements.some((e) => COUNTED.has(e.kind))) continue;
    const q = onQuest[0].questId;
    const info = quests.get(q);
    if (info && !completes.has(q) && (info.special & 2) === 2 && !info.objectives?.length)
      s.elements.push({ kind: "complete", questId: q, objective: 1 });
  }
}

const memoRule = (seed, rule) => {
  const seen = new Map();
  return (id) => {
    if (!seen.has(id)) {
      seen.set(id, seed);
      seen.set(id, rule(id));
    }
    return seen.get(id);
  };
};

const toSide = (filter, side) =>
  filter ? `${SIDE_FACTION[side]} (${filter})` : SIDE_FACTION[side];
const namesSide = (filter, side) =>
  Boolean(filter) && !filter.includes("/") && filter.split(/\s+/).includes(SIDE_FACTION[side]);

export function sideQuests(guide, quests, sides) {
  const sideOf = (id) => {
    const side = raceSide(quests.get(id)?.races);
    return side && sides.get(id) === side ? side : null;
  };
  const used = new Set(guide.steps.flatMap((s) => s.elements.map((e) => e.questId)));
  const same = (a, b) => a?.length > 0 && String(a) === String(b);
  const twinOf = memoRule(undefined, (id) => {
    const own = quests.get(id);
    return [...quests.values()].find(
      (q) =>
        q.name === own.name &&
        sideOf(q.id) &&
        sideOf(q.id) !== sideOf(id) &&
        !used.has(q.id) &&
        same(q.starters, own.starters) &&
        same(q.finishers, own.finishers),
    )?.id;
  });
  for (const step of guide.steps) {
    const sideFor = (e) => {
      const side = e.questIds ? null : sideOf(e.questId);
      return side &&
        guide.faction !== SIDE_FACTION[side] &&
        ![guide.filter, step.filter, e.filter].some((f) => namesSide(f, side))
        ? side
        : null;
    };
    const both = (e) => {
      const side = sideFor(e);
      const twin = side && twinOf(e.questId);
      return [
        side ? { ...e, filter: toSide(e.filter, side) } : e,
        ...(twin ? [{ ...e, questId: twin, filter: toSide(e.filter, sideOf(twin)) }] : []),
      ];
    };
    const counted = step.elements.filter((e) => COUNTED.has(e.kind));
    const side = counted.length ? sideFor(counted[0]) : null;
    if (side && counted.every((e) => sideFor(e) === side && !twinOf(e.questId)))
      step.filter = toSide(step.filter, side);
    else {
      step.elements = step.elements.flatMap(both);
      step.guards = step.guards.flatMap((g) => (sideFor(g) && twinOf(g.questId) ? both(g) : [g]));
    }
  }
}

const requiredLabels = (step) =>
  (step.requires ?? "")
    .split("<<")[0]
    .split(";")
    .map((s) => s.trim())
    .filter(Boolean);

export function placeSticky(steps) {
  const out = [...steps];
  for (const s of steps) {
    if (!s.sticky || s.completewith || s.completewithIf || s.labelIf) continue;
    const from = steps.indexOf(s);
    const quests = new Set(s.elements.map((e) => e.questId).filter(Boolean));
    let to = from + 1;
    while (
      to < steps.length &&
      !(
        !steps[to].sticky &&
        s.label !== undefined &&
        requiredLabels(steps[to]).includes(s.label)
      ) &&
      !steps[to].elements.some((e) => quests.has(e.questId))
    )
      to += 1;
    out.splice(out.indexOf(s), 1);
    out.splice(to < steps.length ? out.indexOf(steps[to]) : out.length, 0, s);
  }
  return out;
}

export function compileInstalled(
  addons,
  maps,
  { frames = installedFrames(), store = defaultStoreDir } = {},
) {
  const zones = zoneIds(
    readFileSync(
      join(addons, "QuestieDB", "support", "Forever", "Zones", "areaIdToUiMapId.lua"),
      "utf8",
    ),
  );
  const quests = new Map(maps.flatMap((m) => (m.quests ?? []).map((q) => [q.id, q])));
  const questIds = maps.length ? new Set(quests.keys()) : undefined;
  if (!questIds)
    console.error(
      "no quest data in data/quests: the 20-30 guides are skipped (node tools/questie.mjs)",
    );
  const files = ["npc.jsonl", "object.jsonl"].map((f) => join(store, f));
  const records = (f) =>
    readFileSync(f, "utf8")
      .split("\n")
      .filter(Boolean)
      .map((line) => JSON.parse(line));
  const spawnsNear =
    frames && files.every((f) => existsSync(f))
      ? spawnIndex(files.flatMap(records), frames)
      : undefined;
  if (frames) checkTypedFrames(frames);
  const questStore = join(store, "quest.jsonl");
  const sides = existsSync(questStore)
    ? new Map(records(questStore).map((r) => [r.id, r.fields?.faction]))
    : undefined;
  if (!spawnsNear)
    console.error(
      "no client map frames or Forever store: guide points keep the maps RestedXP wrote",
    );
  const npcs = new Map(maps.flatMap((m) => (m.npcs ?? []).map((n) => [n.id, n])));
  const questieNear = frames
    ? spawnIndex(
        [...npcs.values()].map((n) => ({
          fields: {
            spawns: (n.points ?? []).map((p) => ({
              uiMapId: p.uiMapId,
              x: p.x * 100,
              y: p.y * 100,
            })),
          },
        })),
        frames,
      )
    : undefined;
  return compileRoutes(join(addons, "RXPGuides"), {
    zones,
    questIds,
    quests: quests.size ? quests : undefined,
    sides,
    frames: frames ?? undefined,
    spawnsNear,
    questieNear,
    npcs: npcs.size ? npcs : undefined,
  });
}

function recordQuestElement(e, ids, tally) {
  if (!QUEST.has(e.kind)) return;
  const id = e.questId;
  if (!Number.isInteger(id) || id === 0) {
    tally.invalid = (tally.invalid ?? 0) + 1;
    return;
  }
  if (id < 0 || e.skipIfMissing) tally.negative = (tally.negative ?? 0) + 1;
  ids.add(Math.abs(id));
}

export function routeQuestIds(guides, tally = {}) {
  const ids = new Set();
  for (const g of guides)
    for (const s of g.steps) for (const e of s.elements) recordQuestElement(e, ids, tally);
  return [...ids].sort((a, b) => a - b);
}

export function factionSummary(guides) {
  const out = {};
  for (const g of guides) {
    if (g.variant !== "standard") continue;
    const factionKey = g.faction ?? "any";
    out[factionKey] ??= { guides: 0, maxLevel: 0, dropped: 0 };
    const f = out[factionKey];
    f.guides += 1;
    f.maxLevel = Math.max(f.maxLevel, topLevel(g.name) ?? 0);
    f.dropped += g.dropped ?? 0;
  }
  return out;
}

const lua = (v) => {
  if (Array.isArray(v)) return `{${v.map(lua).join(",")}}`;
  if (v && typeof v === "object")
    return `{${Object.entries(v)
      .filter(([, x]) => x !== undefined)
      .map(([k, x]) => `${/^[A-Za-z_]\w*$/.test(k) ? k : `[${JSON.stringify(k)}]`}=${lua(x)}`)
      .join(",")}}`;
  if (typeof v === "number" && !Number.isFinite(v)) throw new Error(`not a finite number: ${v}`);
  return typeof v === "string" ? JSON.stringify(v) : String(v);
};

export function renderRouteLua({ guides, report }) {
  return [
    "-- Generated by tools/route.mjs from RXPGuides guide text. Do not edit; rerun the tool.",
    "local _, ns = ...",
    `ns.GeneratedRoute = ${lua({ guides, rxp: { version: report.version, hash: report.hash } })}`,
    "",
  ].join("\n");
}

export const guidesFor = (guides, faction) =>
  guides.filter((g) => g.faction === undefined || g.faction === faction);

export const factionRouteLua = ({ guides, report }, faction) =>
  renderRouteLua({ guides: guidesFor(guides, faction), report });

const factionAddon = (faction) => `Tauracle_Route${faction}`;

const DATA_FILES = ["Route.lua", "Aggregate.lua"];

const EXPORT_LUA = [
  "-- Generated by tools/route.mjs. Hands this addon's route data to Tauracle (Features/Route/Data.lua).",
  "local _, ns = ...",
  "Tauracle.RouteData:Receive({ route = ns.GeneratedRoute, aggregate = ns.GeneratedAggregate })",
  "",
].join("\n");

function factionToc(faction, files) {
  return [
    `## Interface: ${tocInterface()}`,
    `## Title: Tauracle route data (${faction})`,
    `## Notes: The ${faction} leveling route, loaded by Tauracle after login. Generated by tools/route.mjs.`,
    "## LoadOnDemand: 1",
    "## Dependencies: Tauracle",
    "",
    ...files,
    "",
  ].join("\n");
}

export function writeFactionData(root, faction, file, text) {
  if (!DATA_FILES.includes(file)) throw new Error(`not a route data file: ${file}`);
  const name = factionAddon(faction);
  const dir = join(root, name);
  mkdirSync(dir, { recursive: true });
  const write = (f, body) => {
    writeFileSync(join(dir, `${f}.tmp`), body);
    renameSync(join(dir, `${f}.tmp`), join(dir, f));
  };
  write(file, text);
  write("Export.lua", EXPORT_LUA);
  const files = [...DATA_FILES.filter((f) => existsSync(join(dir, f))), "Export.lua"];
  write(`${name}.toc`, factionToc(faction, files));
  return files;
}

const CLASSES = [
  [1, "Warrior"],
  [2, "Paladin"],
  [4, "Hunter"],
  [8, "Rogue"],
  [16, "Priest"],
  [64, "Shaman"],
  [128, "Mage"],
  [256, "Warlock"],
  [1024, "Druid"],
];
const FACTION_LETTER = { Horde: "H", Alliance: "A" };
const QUEST_FLAG = { raid: 64, periodic: [4096, 32768, 65536] };
const VERB = {
  creature: "Kill",
  killcredit: "Kill",
  object: "Use",
  item: "Collect",
  spell: "Cast",
  reputation: "Gain reputation with",
};
const CAPITAL_SIDE = { 1453: "A", 1455: "A", 1457: "A", 1454: "H", 1456: "H", 1458: "H" };
const CAPITALS = new Set(Object.keys(CAPITAL_SIDE).map(Number));
const STANDING_FLOOR = [
  [8, 42000],
  [7, 21000],
  [6, 9000],
  [5, 3000],
  [4, 0],
  [3, -3000],
  [2, -6000],
  [1, -42000],
];
const standingOf = ([factionId, value]) => {
  const [standing, floor] = STANDING_FLOOR.find(([, f]) => value >= f) ?? STANDING_FLOOR.at(-1);
  return { factionId, standing, ...(value > floor ? { value: value - floor } : {}) };
};

function questFilter(quest, faction) {
  const parts = [];
  if (quest.races) {
    const races = RACES.filter(([bit, , f]) => f === faction && hasBit(quest.races, bit)).map(
      ([, name]) => name,
    );
    if (!races.length) return null;
    const classic = races.filter((name) => name !== "Skyborne").length;
    if (classic < 4) parts.push(races.join("/"));
  }
  if (quest.classes) {
    const classes = CLASSES.filter(([bit]) => hasBit(quest.classes, bit)).map(([, name]) => name);
    if (classes.length && classes.length < CLASSES.length) parts.push(classes.join("/"));
  }
  return parts.map((p) => (p.includes("/") ? `(${p})` : p)).join(" ");
}

const onRoute = (points, routable) => (points ?? []).some((p) => routable.has(p.uiMapId));

const groupKind = (quest) =>
  hasBit(quest.flags, QUEST_FLAG.raid)
    ? "raid"
    : quest.dungeon
      ? "dungeon"
      : quest.elite || (quest.objectives ?? []).some((o) => o.elite)
        ? "elite"
        : null;

const targetInside = (quest, fact) =>
  fact?.dungeonTargets !== undefined &&
  (quest.objectives ?? []).some(
    (o) =>
      o.kind === "creature" &&
      o.npcs?.length &&
      !o.npcs.some((id) => fact.dungeonTargets.includes(id)),
  );

function staticExclusion(quest, xp, facts) {
  const fact = facts.quests.get(quest.id);
  if (quest.skill) return { why: "profession" };
  if (
    (hasBit(quest.special, 1) && !fact?.handsStartItem) ||
    QUEST_FLAG.periodic.some((bit) => hasBit(quest.flags, bit))
  )
    return { why: "repeatable" };
  const known = xp.get(quest.id);
  if (known && known[1] <= 0) return { why: "noxp" };
  if (fact?.seasonal) return { why: "event" };
  if (fact?.sideline || SIDELINE_SORTS.has(quest.sort)) return { why: "sideline" };
  if (fact?.absent) return { why: "absent" };
  if (fact?.later) return { why: "later" };
  if (facts.battlegrounds.has(quest.sort)) return { why: "pvp" };
  return null;
}

function exclusion(quest, xp, routable, facts, near = false) {
  const blocked = staticExclusion(quest, xp, facts);
  if (blocked) return blocked;
  const ends = [
    onRoute(quest.starts, routable) ? null : "start",
    onRoute(quest.ends, routable) ? null : "end",
  ].filter(Boolean);
  const placedAt = (points) => (points ?? []).some((p) => !instanceSpot(p));
  const nowhere = !placedAt(quest.starts) || !quest.ends?.length;
  if (ends.length && (nowhere || (!groupKind(quest) && !near)))
    return { why: "unroutable", reason: ends.join("+") };
  return null;
}

const instanceSpot = (p) => p.x < 0 || p.y < 0;

function isAutoMetReputation(o, rep) {
  return Boolean(
    rep?.min &&
      rep.goal &&
      rep.min[0] === o.id &&
      rep.goal[0] === o.id &&
      rep.min[1] >= rep.goal[1],
  );
}

function classifyObjective(o, { reachable, rep, open, inside, markUnplaced }) {
  if (reachable(o.points)) return o;
  if (o.points?.length && o.points.every(instanceSpot)) {
    inside();
    return { ...o, points: [] };
  }
  if (o.kind === "reputation" && isAutoMetReputation(o, rep)) return { ...o, onAccept: true };
  if (!open) return null;
  if (o.points?.length) inside();
  else markUnplaced();
  return o;
}

function countPlacedVia(objectives) {
  const placed = {};
  for (const o of objectives) if (o.via) placed[o.via] = (placed[o.via] ?? 0) + 1;
  return placed;
}

function routableQuest(quest, routable, reputation, near = false) {
  const reachable = (points) =>
    onRoute(points, routable) || (points ?? []).some((p) => CONTINENT_MAPS.has(p.uiMapId));
  const objectives = [];
  let group = groupKind(quest);
  const open = Boolean(group) || near;
  const inside = () => {
    if (group !== "raid") group = "dungeon";
  };
  const markUnplaced = () => {
    group ??= "unplaced";
  };
  if (open && !(reachable(quest.starts) && reachable(quest.ends))) inside();
  const rep = reputation?.get(quest.id);
  for (const o of quest.objectives ?? []) {
    const next = classifyObjective(o, { reachable, rep, open, inside, markUnplaced });
    if (!next) return [null, { why: "unroutable", reason: `objective:${o.kind || "text"}` }, {}];
    objectives.push(next);
  }
  const ends = open && quest.ends?.length && quest.ends.every(instanceSpot) ? [] : quest.ends;
  return [
    { ...quest, objectives, ends, ...(group ? { group } : {}) },
    null,
    countPlacedVia(objectives),
  ];
}

const ITEM_FROM = { object: "in", quest: "reward of" };

function startItemText({ name, from }) {
  const s = from.find((f) => f.name);
  const where = s ? ` (${ITEM_FROM[s.kind] ?? "drops from"} ${s.name})` : "";
  return `Starts from ${name ?? "an item"}${where}`;
}

const CREDIT_ORDER =
  /^(?:Kill Credit:\s*)?(?=(?:Discover|Find|Light|Place|Relieve|Rescue|Speak)\s)/;

const STEP_FRAME_ASK_LETTERS = 240;
const sameText = (a, b) =>
  typeof a === "string" &&
  typeof b === "string" &&
  a.trim().toLowerCase() === b.trim().toLowerCase();

function askText(ask = "") {
  let text = "";
  for (const sentence of ask
    .replace(/\s+/g, " ")
    .trim()
    .match(/[^.!?]+(?:[.!?]+|$)/g) ?? []) {
    if (text.length + sentence.length > STEP_FRAME_ASK_LETTERS) break;
    text += sentence;
  }
  return text.trim();
}

function rewardItemWorkText(label, o, fact, from) {
  const times = fact.asks?.find((a) => sameText(a.text, o.name))?.count ?? 1;
  const brings = (from.asks ?? []).map((a) => `${a.count * times} ${a.text}`).join(", ");
  const suffix = brings ? ` (bring ${brings}${from.holder ? `, in ${from.holder}` : ""})` : "";
  return `Collect ${label}: the reward of ${from.name}${suffix}`;
}

function baseObjectiveText(o, label, kill) {
  if (o.kind === "event") return label;
  if (kill && CREDIT_ORDER.test(label)) return label.replace(CREDIT_ORDER, "");
  return `${o.via === "vendor" ? "Buy" : (VERB[o.kind] ?? "Complete")} ${label}`;
}

function shouldUseAskText(o, needs, kill) {
  return (
    o.kind === "event" ||
    (kill && needs.length > 0 && !needs.some((n) => sameText(n, o.name))) ||
    (o.kind === "item" && !o.via && !o.npcs?.length && !o.objects?.length)
  );
}

function formatWorkSuffix(o, ask, text, fact) {
  const holder =
    o.kind === "item" && !ask
      ? o.objects?.find((x) => x.name && !sameText(x.name, o.name))?.name
      : undefined;
  const uses = (fact.uses ?? []).filter((name) => !text.includes(name) && !sameText(name, o.name));
  const story = holder && uses.length ? askText(fact.ask) : "";
  return `${holder ? ` (in ${holder})` : ""}${uses.length ? ` (use ${uses.join(", ")})` : ""}${story ? `. ${story}` : ""}`;
}

function workText(o, q, label, fact = {}, rewards = new Map()) {
  const from = o.kind === "item" ? rewards.get(o.id) : undefined;
  if (from && from.questId !== q.id) return rewardItemWorkText(label, o, fact, from);
  const kill = o.kind === "creature" || o.kind === "killcredit";
  const ask = shouldUseAskText(o, fact.needs ?? [], kill) ? askText(fact.ask) : "";
  const text = ask
    ? q.objectives.length > 1
      ? `${label.replace(CREDIT_ORDER, "").replace(/[.!]+$/, "")}. ${ask}`
      : ask
    : baseObjectiveText(o, label, kill);
  return `${text}${formatWorkSuffix(o, ask, text, fact)}`;
}

function populateAcceptStep(step, element, q, { xp, facts, faction }) {
  step.text = q.startItem
    ? startItemText(q.startItem)
    : q.startObject
      ? `Accept at ${q.startObject}`
      : "Accept";
  const reward = xp.get(q.id)?.[1];
  if (reward) element.text = `${q.name} (${reward} xp)`;
  if (q.requiredLevel) step.guards.push({ kind: "minlevel", level: q.requiredLevel });
  for (const p of q.preQuestGroup ?? []) step.guards.push({ kind: "isQuestTurnedIn", questId: p });
  if (q.heldItem) step.guards.push({ kind: "itemcount", items: [q.heldItem], count: 1 });
  else if (q.preQuestSingle?.length)
    step.guards.push({ kind: "anyTurnedIn", questIds: q.preQuestSingle });
  if (q.exclusiveTo?.length) step.guards.push({ kind: "noneTaken", questIds: q.exclusiveTo });
  const rep = facts.reputation[faction]?.get(q.id);
  if (rep?.min) step.guards.push({ kind: "minreputation", ...standingOf(rep.min) });
  if (rep?.max) step.guards.push({ kind: "belowreputation", ...standingOf(rep.max) });
}

function toStep({ task, point }, filter, xp, { facts, faction, group }) {
  const q = task.quest;
  const element = { kind: task.kind, questId: q.id, text: q.name };
  const step = { elements: [element], guards: group ? [{ kind: "group" }] : [], warnings: [] };
  if (point) step.point = { uiMapId: point.uiMapId, zx: point.x, zy: point.y, space: "map" };
  if (task.kind === "accept") {
    populateAcceptStep(step, element, q, { xp, facts, faction });
  } else if (task.kind === "complete") {
    const o = task.objective;
    element.objective = task.index;
    const named = o.kind === "reputation" ? facts.factions.get(o.id) : undefined;
    step.text = workText(
      o,
      q,
      named ?? o.text ?? o.name ?? q.name,
      facts.quests.get(q.id),
      facts.rewards,
    );
  } else {
    step.text = "Turn in";
  }
  if (filter) step.filter = filter;
  return step;
}

const consensusKey = (o) =>
  `${o.kind === "creature" || o.kind === "killcredit" ? "npc" : o.kind}:${o.id}`;

const everyPlaced = (list) => Boolean(list?.length) && list.every((o) => o.points?.length);

function overrideObjectives(existing, overrideList) {
  const known = new Map(
    (existing ?? []).filter((o) => o.id != null).map((o) => [consensusKey(o), o]),
  );
  const byText = new Map(
    (existing ?? []).filter((o) => o.id == null && o.text).map((o) => [`${o.kind}:${o.text}`, o]),
  );
  return overrideList.map((w) => {
    if (w.id == null) {
      const key = `${w.kind}:${w.name}`;
      const o = byText.get(key);
      byText.delete(key);
      return o ?? { kind: w.kind, text: w.name, elite: false, points: [] };
    }
    const o = known.get(`${w.kind}:${w.id}`);
    return o
      ? { ...o, name: w.name ?? o.name }
      : {
          kind: w.kind === "npc" ? "creature" : w.kind,
          id: w.id,
          name: w.name,
          elite: false,
          points: [],
        };
  });
}

function overrideItemSources(objectives, itemSource) {
  return (objectives ?? []).map((o) => {
    const sources = o.kind === "item" && itemSource[o.id];
    if (!sources) return o;
    const objects = sources
      .filter((s) => s.kind === "object")
      .map((s) => ({ id: s.id, name: s.name }));
    return {
      ...o,
      npcs: sources.filter((s) => s.kind !== "object").map((s) => s.id),
      objects: objects.length ? objects : undefined,
    };
  });
}

function applyEndpointOverrides(q, fields, npcs) {
  for (const [kind, key, givers] of [
    ["start", "starts", "starters"],
    ["end", "ends", "finishers"],
  ]) {
    const e = fields[kind];
    if (!e) continue;
    q[givers] = e.kind === "npc" && e.id ? [e.id] : [];
    if (e.points?.length) q[key] = e.points;
    else if (e.kind === "item") q[key] = q[key] ?? [];
    else q[key] = (e.kind === "npc" && npcs.get(e.id)?.points) || [];
  }
}

export function withOverrides(quest, fields, npcs = new Map()) {
  if (!fields) return quest;
  const q = { ...quest };
  const own = fields.objectives && everyPlaced(q.objectives) ? q.objectives : null;
  if (fields.objectives) q.objectives = overrideObjectives(q.objectives, fields.objectives);
  if (fields.itemSource) q.objectives = overrideItemSources(q.objectives, fields.itemSource);
  const located = (list) =>
    fields.location
      ? list.map((o) => {
          const points = o.id != null && fields.location[consensusKey(o)];
          return points ? { ...o, points } : o;
        })
      : list;
  if (q.objectives) q.objectives = located(q.objectives);
  if (own && !everyPlaced(q.objectives)) q.objectives = located(own);
  applyEndpointOverrides(q, fields, npcs);
  if (fields.start?.kind === "item")
    q.startItem = { name: fields.start.name, from: fields.start.from ?? [] };
  return q;
}

const walkPoints = (npc) =>
  (npc?.paths ?? []).flatMap((p) => p.points.map(([x, y]) => ({ uiMapId: p.uiMapId, x, y })));
const placesOf = (npc) => (npc.paths?.length ? walkPoints(npc) : (npc.points ?? []));

const CARAVAN = 0.1;
const SCRIPTED = 2;

function caravanStop(quest, npcs) {
  const stop = quest.starts?.[0];
  if (!stop || !hasBit(quest.special, SCRIPTED)) return null;
  const path = (quest.starters ?? []).flatMap((id) => walkPoints(npcs.get(id)));
  return path.some(
    (p) => p.uiMapId === stop.uiMapId && Math.hypot(p.x - stop.x, p.y - stop.y) > CARAVAN,
  )
    ? [stop]
    : null;
}

const REALIGN_RED_LEVELS_ABOVE = 3;
const spot = (p) => `${p.uiMapId}:${p.x.toFixed(4)}:${p.y.toFixed(4)}`;

function withinReach(points, droppers, level) {
  if (!(level > 0)) return points;
  const above = (n) => n.friendly === undefined && n.minLevel > level + REALIGN_RED_LEVELS_ABOVE;
  const held = new Set(
    droppers
      .filter((n) => !above(n))
      .flatMap((n) => n.points ?? [])
      .map(spot),
  );
  const shut = new Set(
    droppers
      .filter(above)
      .flatMap((n) => n.points ?? [])
      .map(spot)
      .filter((k) => !held.has(k)),
  );
  const open = points.filter((p) => !shut.has(spot(p)));
  return open.length ? open : points;
}

function singleDropperPoints(o, dropper, store) {
  const places = placesOf(dropper);
  const zones = new Set(o.points.map((p) => p.uiMapId));
  const lost = [...zones].filter((z) => !places.some((p) => p.uiMapId === z));
  const others = [...(store.droppers.get(o.id) ?? [])].filter((id) => id !== o.npcs[0]);
  const elsewhere = others.some((id) => lost.some((z) => store.spawnZones.get(id)?.has(z)));
  return places.some((p) => zones.has(p.uiMapId)) && !elsewhere ? { ...o, points: places } : o;
}

function placeItemObjective(o, { npcs, objects, level, store }) {
  if (o.kind !== "item" || !o.points?.length) return o;
  const npcIds = o.npcs ?? [];
  const droppers = npcIds.map((id) => npcs.get(id)).filter(Boolean);
  if (npcIds.length === 1 && droppers.length === 1 && !(o.objects ?? []).length)
    return singleDropperPoints(o, droppers[0], store);
  const holders = (o.objects ?? []).map((x) => (x.points ? x : objects.get(x.id))).filter(Boolean);
  if (!npcIds.length && holders.length)
    return { ...o, points: holders.flatMap((x) => x.points ?? []) };
  return droppers.length > 1 ? { ...o, points: withinReach(o.points, droppers, level) } : o;
}

export function onGivers(
  quest,
  npcs,
  objects = new Map(),
  home = undefined,
  store = { droppers: new Map(), spawnZones: new Map() },
) {
  const at = (points, ids) => {
    const givers = (ids ?? []).map((id) => npcs.get(id)).filter((n) => n?.points?.length);
    if (!givers.length) return points;
    const places = givers.flatMap(placesOf);
    return places.some((p) => p.uiMapId === home)
      ? places.filter((p) => p.uiMapId === home)
      : places;
  };
  const objectives = (quest.objectives ?? []).map((o) =>
    placeItemObjective(o, { npcs, objects, level: quest.level, store }),
  );
  return {
    ...quest,
    starts: caravanStop(quest, npcs) ?? at(quest.starts, quest.starters),
    ends: at(quest.ends, quest.finishers),
    objectives,
  };
}

const bought = (quest) =>
  quest.objectives?.some((o) => o.vendors)
    ? {
        ...quest,
        objectives: quest.objectives.map(({ vendors, ...o }) =>
          vendors ? { ...o, via: "vendor" } : o,
        ),
      }
    : quest;

const emptyTally = () => ({
  excluded: {},
  unroutable: {},
  unroutableQuests: [],
  placedObjectives: {},
  grouped: {},
});

function tally(report, { quest, out, placed, group }) {
  if (!out) {
    for (const [via, n] of Object.entries(placed ?? {}))
      report.placedObjectives[via] = (report.placedObjectives[via] ?? 0) + n;
    if (group) report.grouped[group] = (report.grouped[group] ?? 0) + 1;
    return;
  }
  report.excluded[out.why] = (report.excluded[out.why] ?? 0) + 1;
  if (out.reason) {
    report.unroutable[out.reason] = (report.unroutable[out.reason] ?? 0) + 1;
    report.unroutableQuests.push({ id: quest.id, name: quest.name, reason: out.reason });
  }
}

function mergePointedEntities(target, list) {
  for (const item of list ?? [])
    target.set(item.id, {
      ...item,
      points: [...(target.get(item.id)?.points ?? []), ...(item.points ?? [])],
    });
}

function collectMapEntities(maps) {
  const quests = new Map();
  const npcs = new Map();
  const objects = new Map();
  for (const map of maps) {
    for (const q of map.quests ?? []) if (!quests.has(q.id)) quests.set(q.id, q);
    mergePointedEntities(npcs, map.npcs);
    mergePointedEntities(objects, map.objects);
  }
  return { quests, npcs, objects };
}

function attachStartItemOpeners(quests) {
  const cycles = [];
  for (const [id, q] of quests) {
    const rewards = q.startItem?.rewardOf ?? [];
    if (!rewards.length || prerequisites(q).length) continue;
    const openers = rewards.filter((r) => {
      const loops = prerequisites(quests.get(r) ?? {}).includes(id);
      if (loops) cycles.push({ questId: id, reward: r });
      return !loops;
    });
    if (openers.length) quests.set(id, { ...q, preQuestSingle: openers, heldItem: q.startItem.id });
  }
  return cycles;
}

function findInstanceChainQuests(quests) {
  const followers = new Map();
  for (const q of quests.values())
    for (const p of prerequisites(q)) followers.set(p, [...(followers.get(p) ?? []), q.id]);
  const near = new Set();
  const spread = (id, next) => {
    for (const n of next(id)) {
      if (near.has(n)) continue;
      near.add(n);
      spread(n, next);
    }
  };
  for (const q of quests.values()) {
    if (
      !groupKind(q) &&
      !(q.objectives ?? []).some((o) => o.points?.length && o.points.every(instanceSpot))
    )
      continue;
    spread(q.id, (id) => prerequisites(quests.get(id) ?? {}));
    spread(q.id, (id) => followers.get(id) ?? []);
  }
  return near;
}

function routableQuests(maps, { overrides, xp, routable, facts, areas, faction }) {
  const { quests, npcs, objects } = collectMapEntities(maps);
  for (const [id, q] of quests)
    quests.set(
      id,
      bought(
        onGivers(withOverrides(q, overrides[id], npcs), npcs, objects, areas.get(q.sort), facts),
      ),
    );
  for (const [id, q] of quests) {
    if (targetInside(q, facts.quests.get(id)))
      quests.set(id, {
        ...q,
        dungeon: true,
        objectives: q.objectives.map((o) => (o.kind === "creature" ? { ...o, points: [] } : o)),
      });
  }
  for (const r of facts.rewards.values())
    r.holder = quests
      .get(r.questId)
      ?.objectives?.flatMap((o) => o.objects ?? [])
      .find((o) => o.name)?.name;
  for (const [id, q] of quests)
    if (facts.quests.get(id)?.elite && q.objectives?.length) quests.set(id, { ...q, elite: true });
  const cycles = attachStartItemOpeners(quests);
  const near = findInstanceChainQuests(quests);
  const usable = [];
  const outcomes = [];
  for (const quest of [...quests.values()].sort((a, b) => a.id - b.id)) {
    const out = exclusion(quest, xp, routable, facts, near.has(quest.id));
    if (out) {
      outcomes.push({ quest, out });
      continue;
    }
    const [kept, unplaced, placed] = routableQuest(
      quest,
      routable,
      facts.reputation?.[faction],
      near.has(quest.id),
    );
    outcomes.push({ quest, out: unplaced, placed, group: kept?.group });
    if (kept) usable.push(kept);
  }
  return { usable, outcomes, cycles };
}

function initialHomeOf(q, band, { mapsOf, researched, continentOf }) {
  const local = (o) =>
    new Set(
      mapsOf(o.points)
        .map(continentOf)
        .filter((c) => c !== undefined),
    ).size <= 1;
  const work = [
    ...(q.objectives ?? []).filter((o) => !o.via && local(o)).flatMap((o) => mapsOf(o.points)),
    ...mapsOf(q.ends),
  ];
  const votes = new Map();
  for (const m of work)
    if (continentOf(m) !== undefined)
      votes.set(continentOf(m), (votes.get(continentOf(m)) ?? 0) + 1);
  const side = [...votes].sort((a, b) => b[1] - a[1])[0]?.[0];
  const starts = mapsOf(q.starts);
  const near = starts.filter((m) => continentOf(m) === side);
  const options = near.length ? near : starts;
  const home =
    researched(band).find((m) => options.includes(m)) ??
    options.find((m) => !CAPITALS.has(m)) ??
    work.find((m) => !CAPITALS.has(m) && (side === undefined || continentOf(m) === side));
  return { home, fallback: options[0] };
}

function propagatePendingHomes(quests, homes, pending) {
  const linked = new Map();
  const link = (a, b) => linked.set(a, [...(linked.get(a) ?? []), b]);
  for (const q of quests)
    for (const p of [...(q.preQuestSingle ?? []), ...(q.preQuestGroup ?? [])]) {
      link(p, q.id);
      link(q.id, p);
    }
  for (let changed = true; changed; ) {
    changed = false;
    for (const [q] of pending) {
      const via = homes.has(q.id)
        ? undefined
        : (linked.get(q.id) ?? []).find((id) => homes.has(id));
      if (via !== undefined) {
        homes.set(q.id, homes.get(via));
        changed = true;
      }
    }
  }
}

function homesOf(quests, { bandOf, researched, routable, continentOf }) {
  const mapsOf = (points) => [
    ...new Set((points ?? []).map((p) => p.uiMapId).filter((id) => routable.has(id))),
  ];
  const homes = new Map();
  const pending = [];
  for (const q of quests) {
    const band = bandOf(q);
    if (!band) continue;
    const { home, fallback } = initialHomeOf(q, band, { mapsOf, researched, continentOf });
    if (home === undefined) pending.push([q, fallback]);
    else homes.set(q.id, home);
  }
  propagatePendingHomes(quests, homes, pending);
  for (const [q, fallback] of pending)
    if (!homes.has(q.id) && fallback !== undefined) homes.set(q.id, fallback);
  return homes;
}

const VALUED_TO = 40;
const VALUED_FROM = 55;
const TRIPS_TO = 30;
const prerequisites = (q) => [...(q.preQuestGroup ?? []), ...(q.preQuestSingle ?? [])];

async function readQuestieReputation(addonsDir, faction) {
  const { loadQuestieDB } = await import("./questie.mjs");
  const { lua } = await loadQuestieDB(addonsDir, { faction });
  try {
    await lua.doString(`__rep = {} local Q = LibQuestieDB.Quest
for _, id in ipairs(Q.GetAllIds()) do
  local min, max, goal = Q.Get(id, "requiredMinRep"), Q.Get(id, "requiredMaxRep"), (Q.Get(id, "objectives") or {})[4]
  if min or max or goal then __rep[tostring(id)] = { min = min, max = max, goal = goal } end
end`);
    const rows = await globalAsJson(lua, "__rep");
    return new Map(Object.entries(rows ?? {}).map(([id, r]) => [Number(id), r]));
  } finally {
    lua.global.close();
  }
}

function filterFactionQuests(usable, { faction, facts, leveling, bandZones, routable }) {
  const letter = FACTION_LETTER[faction];
  const sideOf = (q) => facts.quests.get(q.id)?.faction;
  const otherSide = (q) => ["A", "H"].includes(sideOf(q)) && sideOf(q) !== letter;
  const enemy = (p) => CAPITALS.has(p.uiMapId) && CAPITAL_SIDE[p.uiMapId] !== letter;
  const friendly = (points) =>
    points?.some((p) => !enemy(p)) ? points.filter((p) => !enemy(p)) : points;
  const researchedBy = (f) =>
    new Set(leveling.factions[f].flatMap((b) => bandZones(b).map(([, id]) => id)));
  const ours = researchedBy(faction);
  const hubs = new Set(
    usable
      .filter(
        (q) => !q.group && !q.classes && sideOf(q) === letter && questFilter(q, faction) !== null,
      )
      .flatMap((q) =>
        (q.starts ?? [])
          .map((p) => p.uiMapId)
          .filter((id) => (q.ends ?? []).some((e) => e.uiMapId === id)),
      ),
  );
  const theirs = new Set(
    Object.keys(leveling.factions)
      .filter((f) => f !== faction)
      .flatMap((f) => [...researchedBy(f)])
      .filter((id) => !ours.has(id) && !hubs.has(id)),
  );
  const ourSide = (points, keep = new Set()) => {
    const near = points?.filter((p) => !theirs.has(p.uiMapId) || keep.has(p.uiMapId));
    return near?.length * 2 >= points?.length && near.some((p) => routable.has(p.uiMapId))
      ? near
      : points;
  };
  const fits = usable
    .filter((q) => questFilter(q, faction) !== null && !otherSide(q) && !q.starts.every(enemy))
    .map((q) => {
      const starts = ourSide(friendly(q.starts));
      const ends = ourSide(friendly(q.ends));
      const given = new Set([...(starts ?? []), ...(ends ?? [])].map((p) => p.uiMapId));
      const objectives = q.objectives?.map((o) =>
        o.points?.length ? { ...o, points: ourSide(o.points, given) } : o,
      );
      return { ...q, starts, ends, ...(objectives ? { objectives } : {}) };
    });
  return { letter, sideOf, otherSide, theirs, fits };
}

function audienceOf(q, faction) {
  return RACES.filter(([bit, , f]) => f === faction && (!q?.races || hasBit(q.races, bit))).flatMap(
    ([race]) =>
      CLASSES.filter(([bit]) => !q?.classes || hasBit(q.classes, bit)).map(
        ([bit]) => `${race}:${bit}`,
      ),
  );
}

function keepQuestWithPrereqs(id, { byId, kept, reach, faction }) {
  if (id === undefined || kept.has(id)) return;
  kept.add(id);
  const q = byId.get(id);
  for (const p of q?.preQuestGroup ?? []) keepQuestWithPrereqs(p, { byId, kept, reach, faction });
  if (!q?.preQuestSingle?.length) return;
  const open = new Set(audienceOf(q, faction));
  const cover = (p) => {
    for (const who of audienceOf(byId.get(p), faction)) open.delete(who);
  };
  q.preQuestSingle.filter((p) => kept.has(p)).forEach(cover);
  const solo = [...q.preQuestSingle].sort(
    (a, b) => Number(Boolean(byId.get(a)?.group)) - Number(Boolean(byId.get(b)?.group)),
  );
  for (const p of solo) {
    if (kept.has(p) || !reach(p) || !audienceOf(byId.get(p), faction).some((who) => open.has(who)))
      continue;
    keepQuestWithPrereqs(p, { byId, kept, reach, faction });
    cover(p);
  }
  if (!q.preQuestSingle.some((p) => kept.has(p)))
    keepQuestWithPrereqs(solo.find(reach), { byId, kept, reach, faction });
}

function findSoleAbilityQuests(abilityQuests, { chainOf, byId, facts, faction }) {
  const teachesOf = (q) => facts.quests.get(q.id).teaches ?? [];
  const soleQuests = new Set();
  for (const q of abilityQuests) {
    const who = new Set(audienceOf(q, faction));
    const chain = [...chainOf.get(q.id)].map((id) => byId.get(id));
    if (
      new Set(chain.flatMap((c) => audienceOf(c, faction)).map((w) => w.split(":")[0])).size !== 1
    )
      continue;
    if (
      new Set(chain.flatMap((c) => [...(c.starts ?? []), ...(c.ends ?? [])]).map((p) => p.uiMapId))
        .size !== 1
    )
      continue;
    const elsewhere = abilityQuests.some(
      (o) =>
        o.id !== q.id &&
        teachesOf(o).some((t) => teachesOf(q).includes(t)) &&
        audienceOf(o, faction).some((w) => who.has(w)),
    );
    if (teachesOf(q).length && !elsewhere) for (const id of chainOf.get(q.id)) soleQuests.add(id);
  }
  return soleQuests;
}

function findGroupQuests(fits, { byId, isAbility, facts, opening, members }) {
  const hard = memoRule(false, (id) => {
    const q = byId.get(id);
    const single = q?.preQuestSingle ?? [];
    return (
      Boolean(q) &&
      (["raid", "dungeon", "unplaced"].includes(q.group) ||
        (q.preQuestGroup ?? []).some(hard) ||
        (single.length > 0 && single.every(hard)))
    );
  });
  const soloChain = new Set();
  const groupChain = new Set();
  for (const q of fits) {
    if (!(isAbility(q) || facts.quests.get(q.id)?.mount)) continue;
    const chain = opening.get(q.id) ?? members(q.id, new Set());
    for (const id of chain)
      if (!hard(q.id) && !hard(id)) soloChain.add(id);
      else if (hard(q.id)) groupChain.add(id);
  }
  const needsGroup = memoRule(false, (id) => {
    const q = byId.get(id);
    const single = q?.preQuestSingle ?? [];
    return (
      Boolean(q) &&
      !soloChain.has(id) &&
      (Boolean(q.group) ||
        groupChain.has(id) ||
        (q.preQuestGroup ?? []).some(needsGroup) ||
        (single.length > 0 && single.every(needsGroup)))
    );
  });
  return new Set(fits.filter((q) => needsGroup(q.id)).map((q) => q.id));
}

function analyzeAbilityAndGroupChains(fits, { outcomes, facts, faction, otherSide }) {
  const byId = new Map(fits.map((q) => [q.id, q]));
  const reach = memoRule(false, (id) => {
    const q = byId.get(id);
    return (
      Boolean(q) &&
      (q.preQuestGroup ?? []).every(reach) &&
      (!q.preQuestSingle?.length || q.preQuestSingle.some(reach))
    );
  });
  const kept = new Set();
  const isAbility = (q) => q.classes && facts.quests.get(q.id)?.ability && reach(q.id);
  for (const q of fits)
    if (isAbility(q) || facts.quests.get(q.id)?.mount)
      keepQuestWithPrereqs(q.id, { byId, kept, reach, faction });
  const members = (id, into) => {
    if (into.has(id)) return into;
    into.add(id);
    for (const p of prerequisites(byId.get(id) ?? {})) if (kept.has(p)) members(p, into);
    return into;
  };
  const abilityQuests = fits.filter(isAbility);
  const chainOf = new Map();
  const opening = new Map();
  for (const q of abilityQuests) {
    const chain = members(q.id, new Set());
    opening.set(q.id, chain);
    const classQuests = [...chain].filter((id) => byId.get(id)?.classes);
    for (const id of chain) chainOf.set(id, new Set([...(chainOf.get(id) ?? []), ...classQuests]));
  }
  const soleQuests = findSoleAbilityQuests(abilityQuests, { chainOf, byId, facts, faction });
  const teachers = outcomes
    .map((o) => o.quest)
    .filter(
      (q) => facts.quests.get(q.id)?.teaches && questFilter(q, faction) !== null && !otherSide(q),
    );
  const teachesOf = (q) => facts.quests.get(q.id).teaches ?? [];
  const lessonsOf = (c) => {
    const who = new Set(audienceOf(c, faction));
    const shared = (q) => audienceOf(q, faction).some((w) => who.has(w));
    const lists = abilityQuests
      .filter((q) => opening.get(q.id).has(c.id) && shared(q))
      .flatMap((q) =>
        teachesOf(q).map((t) => {
          const others = teachers.filter(
            (o) => o.id !== q.id && facts.quests.get(o.id).teaches.includes(t) && shared(o),
          );
          return others.length ? [q.id, ...others.map((o) => o.id)].sort((a, b) => a - b) : [];
        }),
      );
    return lists.length && lists.every((l) => l.length)
      ? [...new Map(lists.map((l) => [l.join(), l])).values()]
      : null;
  };
  const group = findGroupQuests(fits, { byId, isAbility, facts, opening, members });
  return { byId, reach, kept, chainOf, soleQuests, lessonsOf, group };
}

function buildZonesByBand(
  fits,
  { bands, bandZones, routable, continentOf, zoneNames, group, levelOf },
) {
  const bandOf = (q) => bands.find((b) => levelOf(q) >= b.from && levelOf(q) <= b.to);
  const homing = {
    bandOf,
    researched: (b) => bandZones(b).map(([, id]) => id),
    routable,
    continentOf,
  };
  const homes = homesOf(
    fits.filter((q) => !q.group),
    homing,
  );
  for (const [id, home] of homesOf(fits, homing)) if (!homes.has(id)) homes.set(id, home);
  const countHomes = (list) => {
    const counts = new Map();
    for (const q of list) counts.set(homes.get(q.id), (counts.get(homes.get(q.id)) ?? 0) + 1);
    return counts;
  };
  const zonesOf = (band) => {
    const inBand = fits.filter((q) => bandOf(q) === band && homes.has(q.id));
    const researched = bandZones(band);
    const lead = continentOf(researched[0]?.[1]);
    const solo = countHomes(inBand.filter((q) => !group.has(q.id)));
    const party = countHomes(inBand.filter((q) => group.has(q.id)));
    const extra = (counts, skip) =>
      [...counts.keys()]
        .filter((id) => !researched.some(([, r]) => r === id) && !skip.has(id))
        .sort(
          (a, b) =>
            (continentOf(a) === lead ? 0 : 1) - (continentOf(b) === lead ? 0 : 1) ||
            counts.get(b) - counts.get(a) ||
            a - b,
        )
        .map((id) => [zoneNames.get(id) ?? `${id}`, id]);
    return [...researched, ...extra(solo, new Set()), ...extra(party, solo)].map(
      ([zone, uiMapId]) => [zone, uiMapId, inBand.filter((q) => homes.get(q.id) === uiMapId)],
    );
  };
  return new Map(bands.map((band) => [band, zonesOf(band)]));
}

function computeBandCosts(
  valued,
  { zonesByBand, left, group, continentOf, frames, model, levelOf },
  costed,
) {
  const cost = new Map();
  for (const band of valued) {
    for (const [, uiMapId, all] of zonesByBand.get(band)) {
      const quests = all.filter((q) => !left.has(q.id) && !group.has(q.id));
      if (!quests.length) continue;
      if (costed.get(all)?.count !== quests.length) {
        const tasks = orderTasks(quests, startOfBandQuests(quests, uiMapId), uiMapId, continentOf);
        costed.set(all, {
          count: quests.length,
          costs: grindCost(tasks, { frames, model, levelOf, band }),
        });
      }
      for (const [id, xpCost] of costed.get(all).costs) cost.set(id, xpCost);
    }
  }
  return cost;
}

function pruneBelowGrind(valued, ctx) {
  const { left, opens, experience, kept, reach } = ctx;
  let worthOf = () => 0;
  const costed = new Map();
  for (let size = -1; size !== left.size; ) {
    size = left.size;
    const cost = computeBandCosts(valued, ctx, costed);
    worthOf = memoRule(0, (id) => {
      const opened = (opens.get(id) ?? [])
        .filter((f) => !left.has(f))
        .reduce((n, f) => n + Math.max(0, worthOf(f)), 0);
      return experience(id) - (cost.get(id) ?? 0) + opened;
    });
    for (const id of cost.keys())
      if (!kept.has(id) && (worthOf(id) < 0 || !reach(id))) left.add(id);
  }
  return worthOf;
}

function pruneFarZones(
  bands,
  {
    bandZones,
    zonesByBand,
    left,
    far,
    group,
    kept,
    continentOf,
    opens,
    experience,
    worthOf,
    theirs,
    sideOf,
    letter,
    frames,
    model,
  },
) {
  for (const band of bands.filter((b) => b.from <= TRIPS_TO)) {
    const researched = new Set(bandZones(band).map(([, id]) => id));
    for (const [, uiMapId, all] of zonesByBand.get(band)) {
      const quests = all.filter((q) => !left.has(q.id) && !group.has(q.id));
      const shared = quests.filter((q) => !(kept.has(q.id) && q.classes));
      if (!shared.length || researched.has(uiMapId)) continue;
      const tasks = orderTasks(shared, startOfBandQuests(shared, uiMapId), uiMapId, continentOf);
      const here = new Set(quests.map((q) => q.id));
      const opened = quests.flatMap((q) =>
        (opens.get(q.id) ?? []).filter((f) => !here.has(f) && !left.has(f) && !kept.has(f)),
      );
      const pays =
        shared.reduce((n, q) => n + experience(q.id), 0) +
        opened.reduce((n, f) => n + Math.max(0, worthOf(f)), 0);
      const foreign = theirs.has(uiMapId) && !quests.some((q) => sideOf(q) === letter);
      if (!foreign && pays >= tripCost(tasks, { frames, model, level: band.from })) continue;
      for (const q of quests.filter((x) => !kept.has(x.id))) {
        left.add(q.id);
        far.add(q.id);
      }
    }
  }
}

function pruneOrphanedFollowups(fits, { left, kept, reach }) {
  const opensFor = (q) => q.preQuestSingle.some((p) => !left.has(p) && reach(p));
  const blocked = (q) =>
    (q.preQuestGroup ?? []).some((p) => left.has(p)) ||
    (q.preQuestSingle?.length > 0 && q.preQuestSingle.some((p) => left.has(p)) && !opensFor(q));
  const pending = () => fits.filter((q) => !left.has(q.id) && !kept.has(q.id) && blocked(q));
  for (let open = pending(); open.length; open = pending()) {
    for (const q of open) left.add(q.id);
  }
}

function pruneLowValueQuests(fits, ctx) {
  const { bands, group, kept, reach, model, frames } = ctx;
  const left = new Set();
  const far = new Set();
  for (const q of fits) if (group.has(q.id) && !reach(q.id)) left.add(q.id);
  if (!model || !frames) return { left, far };
  const opens = new Map();
  for (const q of fits)
    if (!group.has(q.id))
      for (const p of prerequisites(q)) opens.set(p, [...(opens.get(p) ?? []), q.id]);
  const valued = bands.filter((b) => b.from <= VALUED_TO || b.from >= VALUED_FROM);
  const worthOf = pruneBelowGrind(valued, { ...ctx, left, opens });
  pruneFarZones(bands, { ...ctx, left, far, opens, worthOf });
  pruneOrphanedFollowups(fits, { left, kept, reach });
  return { left, far };
}

function buildBandZoneGuide({
  band,
  zone,
  uiMapId,
  quests,
  pendingFrom,
  placed,
  left,
  group,
  continentOf,
  faction,
  xp,
  facts,
}) {
  const here = quests.filter((q) => !placed.has(q.id) && !left.has(q.id));
  if (!here.length) return null;
  for (const q of here) placed.add(q.id);
  const solo = here.filter((q) => !group.has(q.id));
  const party = here.filter((q) => group.has(q.id));
  const tasks = solo.length
    ? orderTasks(solo, startOfBandQuests(solo, uiMapId), uiMapId, continentOf)
    : [];
  const last = tasks.findLast((t) => t.point)?.point;
  if (party.length)
    tasks.push(
      ...orderTasks(party, last ?? startOfBandQuests(party, uiMapId), uiMapId, continentOf),
    );
  const steps = tasks.map((t) =>
    toStep(t, questFilter(t.task.quest, faction), xp, {
      facts,
      faction,
      group: group.has(t.task.quest.id),
    }),
  );
  return {
    name: "",
    faction,
    from: pendingFrom ?? band.from,
    to: band.to,
    zone,
    uiMapId,
    source: `Tauracle_Data;leveling-zones ${band.source ?? ""}`.trim(),
    steps,
  };
}

function annotateStep(step, { facts, chainOf, soleQuests, group, byId, lessonsOf }) {
  const qid = questOf(step);
  if (facts.quests.get(qid)?.mount) step.mount = true;
  if (!chainOf.has(qid)) return;
  step.ability = true;
  step.chain = [...chainOf.get(qid)].sort((a, b) => a - b);
  if (soleQuests.has(qid) && !group.has(qid)) step.sole = true;
  const c = byId.get(qid);
  const lists = step.elements[0].kind === "accept" && c.classes ? lessonsOf(c) : null;
  if (lists) step.guards.push({ kind: "lesson", taught: lists });
}

function annotateAndCheckGuides(guides, ctx) {
  for (const g of guides) for (const step of g.steps) annotateStep(step, ctx);
  const faults = questOrderFaults(guides);
  if (faults.length)
    throw new Error(
      `${ctx.faction} aggregate puts ${faults.length} quest steps before the step their quest needs first: ${faults
        .slice(0, 5)
        .map(
          (f) =>
            `${f.questId} ${f.element} at ${f.guide}#${f.step} before its ${f.after.element} at ${f.after.guide}#${f.after.step}`,
        )
        .join("; ")}`,
    );
}

function assembleFactionGuides(ctx) {
  const { bands, zonesByBand, continentOf, byId } = ctx;
  const guides = [];
  let previous = null;
  let pendingFrom = null;
  for (const band of bands) {
    const bandGuides = [];
    for (const [zone, uiMapId, quests] of zonesByBand.get(band)) {
      const g = buildBandZoneGuide({ ...ctx, band, zone, uiMapId, quests, pendingFrom });
      if (g) bandGuides.push(g);
    }
    if (bandGuides.length) {
      pendingFrom = null;
      previous = bandGuides;
      guides.push(...bandGuides);
    } else if (previous) {
      for (const g of previous) g.to = band.to;
    } else {
      pendingFrom ??= band.from;
    }
  }
  for (const g of guides) g.name = `${g.from}-${g.to} ${g.zone}`;
  const rank = new Map(guides.flatMap((g) => g.steps).map((step, i) => [step, i]));
  const carried = carryAcross(guides, continentOf, rank, (step) =>
    Boolean(byId.get(questOf(step))?.group),
  );
  annotateAndCheckGuides(guides, ctx);
  return { guides, carried };
}

function findUnreachableAbility({ outcomes, facts, faction, otherSide, placed, byId, reach }) {
  const excludedWhy = new Map(
    outcomes
      .filter((o) => o.out)
      .map((o) => [o.quest.id, o.out.reason ? `${o.out.why}:${o.out.reason}` : o.out.why]),
  );
  const anyQuest = new Map(outcomes.map((o) => [o.quest.id, o.quest]));
  const blockers = (id, seen = new Set()) => {
    if (seen.has(id)) return [];
    seen.add(id);
    if (!byId.has(id))
      return [
        `${id} ${excludedWhy.get(id) ?? (anyQuest.has(id) ? "not for this faction" : "not in the quest data")}`,
      ];
    return prerequisites(byId.get(id))
      .filter((p) => !reach(p))
      .flatMap((p) => blockers(p, seen));
  };
  return outcomes
    .map((o) => o.quest)
    .filter(
      (q) =>
        q.classes &&
        facts.quests.get(q.id)?.ability &&
        questFilter(q, faction) !== null &&
        !otherSide(q) &&
        !placed.has(q.id),
    )
    .map((q) => ({
      id: q.id,
      name: q.name,
      blocked: byId.has(q.id)
        ? blockers(q.id)
        : [`${q.id} ${excludedWhy.get(q.id) ?? "not routed"}`],
    }));
}

function buildFactionAggregate(faction, bands, shared) {
  const {
    maps,
    overrides,
    xp,
    routable,
    facts,
    areas,
    leveling,
    bandZones,
    continentOf,
    zoneNames,
    experience,
    model,
    frames,
    report,
    counted,
  } = shared;
  const { usable, outcomes, cycles } = routableQuests(
    Array.isArray(maps) ? maps : (maps[faction] ?? []),
    { overrides, xp, routable, facts, areas, faction },
  );
  const own = emptyTally();
  for (const o of outcomes) {
    tally(own, o);
    if (!counted.has(o.quest.id)) tally(report, o);
    counted.add(o.quest.id);
  }
  const { letter, sideOf, otherSide, theirs, fits } = filterFactionQuests(usable, {
    faction,
    facts,
    leveling,
    bandZones,
    routable,
  });
  const chains = analyzeAbilityAndGroupChains(fits, { outcomes, facts, faction, otherSide });
  const levelOf = (q) => (q.level > 0 ? q.level : q.requiredLevel);
  const zonesByBand = buildZonesByBand(fits, {
    bands,
    bandZones,
    routable,
    continentOf,
    zoneNames,
    group: chains.group,
    levelOf,
  });
  const { left, far } = pruneLowValueQuests(fits, {
    bands,
    bandZones,
    zonesByBand,
    group: chains.group,
    kept: chains.kept,
    reach: chains.reach,
    continentOf,
    frames,
    model,
    levelOf,
    experience,
    theirs,
    sideOf,
    letter,
  });
  const placed = new Set();
  const { guides, carried } = assembleFactionGuides({
    bands,
    zonesByBand,
    placed,
    left,
    continentOf,
    faction,
    xp,
    facts,
    ...chains,
  });
  const offband = fits.filter((q) => !placed.has(q.id) && !left.has(q.id)).length;
  const unreachableAbility = findUnreachableAbility({
    outcomes,
    facts,
    faction,
    otherSide,
    placed,
    byId: chains.byId,
    reach: chains.reach,
  });
  return {
    guides: guides.filter((g) => g.steps.length),
    report: {
      ...own,
      otherFaction: usable.filter((q) => questFilter(q, faction) !== null && otherSide(q)).length,
      carried,
      bands: bands.length,
      maxLevel: Math.max(...bands.map((b) => b.to)),
      guides: guides.length,
      quests: placed.size,
      group: [...chains.group].filter((id) => placed.has(id)).length,
      steps: guides.reduce((n, g) => n + g.steps.length, 0),
      offband,
      belowGrind: left.size - far.size,
      farZone: far.size,
      left: [...left]
        .sort((a, b) => a - b)
        .map((id) => ({
          id,
          name: chains.byId.get(id)?.name,
          level: levelOf(chains.byId.get(id)),
          far: far.has(id),
        })),
      orphans: unopened(guides),
      unreachableAbility,
      itemCycles: cycles,
      gaps: levelGaps(
        guides,
        Math.min(...bands.map((b) => b.from)),
        Math.max(...bands.map((b) => b.to)),
      ),
    },
  };
}

export function buildAggregate({
  maps,
  leveling,
  zones,
  areas = new Map(),
  xp,
  overrides = {},
  forever = {},
  model = null,
  frames = null,
}) {
  const facts = { ...emptyFacts(), ...forever };
  const unresolved = new Set();
  const zoneNames = new Map();
  for (const [name, id] of zones) if (!zoneNames.has(id)) zoneNames.set(id, name);
  const bandZones = (band) =>
    band.zones.flatMap((name) => {
      const uiMapId = zones.get(name);
      if (uiMapId === undefined) unresolved.add(name);
      return uiMapId === undefined ? [] : [[name, uiMapId]];
    });
  const routable = new Set(
    Object.values(leveling.factions).flatMap((bands) =>
      bands.flatMap((b) => bandZones(b).map(([, id]) => id)),
    ),
  );
  for (const id of facts.continents.keys()) routable.add(id);
  const continentOf = (uiMapId) => facts.continents.get(uiMapId);
  const experience = (id) => facts.quests.get(id)?.xp ?? xp.get(id)?.[1] ?? 0;
  const report = emptyTally();
  const counted = new Set();
  const factions = {};
  const shared = {
    maps,
    overrides,
    xp,
    routable,
    facts,
    areas,
    leveling,
    bandZones,
    continentOf,
    zoneNames,
    experience,
    model,
    frames,
    report,
    counted,
  };
  for (const [faction, bands] of Object.entries(leveling.factions)) {
    const built = buildFactionAggregate(faction, bands, shared);
    factions[faction] = built.guides;
    report[faction] = built.report;
  }
  report.unresolvedZones = [...unresolved].sort(byCodeUnit);
  return { factions, asOf: leveling.asOf, sources: leveling.sources, report };
}

export function readQuestData(dir, faction) {
  if (!existsSync(dir)) return [];
  const read = (d) =>
    readdirSync(d)
      .filter((f) => f.endsWith(".json"))
      .sort()
      .map((f) => JSON.parse(readFileSync(join(d, f), "utf8")));
  const folders = (faction ? [faction] : FACTIONS)
    .map((f) => questDataDir(dir, f))
    .filter((d) => existsSync(d));
  return folders.length ? folders.flatMap(read) : read(dir);
}

export async function readQuestXp(dir) {
  const files = ["xpDB-classic.lua", "xpDB-traces.lua"]
    .map((f) => join(dir, f))
    .filter((f) => existsSync(f));
  const source = [
    "__qxp = {}",
    "QuestieLoader = { ImportModule = function() return __qxp end }",
    ...files.map((f) => `do\n${readFileSync(f, "utf8")}\nend`),
  ].join("\n");
  const { __qxp } = await readGlobals(source, ["__qxp"]);
  return new Map(Object.entries(__qxp.db ?? {}).map(([id, v]) => [Number(id), v]));
}

export function renderAggregateLua({ factions, asOf, sources }) {
  return [
    "-- Generated by tools/route.mjs --aggregate from Tauracle_Data quest data and data/research/leveling-zones.json. Do not edit; rerun the tool.",
    "local _, ns = ...",
    `ns.GeneratedAggregate = ${lua({ asOf, sources, factions })}`,
    "",
  ].join("\n");
}

export const factionAggregateLua = ({ factions, asOf, sources }, faction) =>
  renderAggregateLua({ factions: { [faction]: factions[faction] }, asOf, sources });

export async function readArrowQuestData(
  dataAddon,
  faction,
  tauracleDir = join(dataAddon, "..", "Tauracle"),
) {
  const { tauracleDataRows } = await import("./questie.mjs");
  return tauracleDataRows({ dataAddon, faction, tauracleDir });
}

export async function aggregateModel(tauracleDir = join(addonRoot, "Tauracle")) {
  const lua = await createEngine();
  try {
    await lua.doString(`local stub
stub = setmetatable({}, { __index = function() return stub end, __call = function() return stub end })
__ns = setmetatable({ Facade = { Register = function(self, name, t) self[name] = t end } }, { __index = function() return stub end })`);
    for (const f of ["Fill.lua", "Port.lua", "Walk.lua", "State.lua", "Trips.lua"]) {
      lua.global.set("__src", readFileSync(join(tauracleDir, "Features", "Route", f), "utf8"));
      await lua.doString(
        `assert(load(__src, ${JSON.stringify(`@Features/Route/${f}`)}))(nil, __ns); __src = nil`,
      );
    }
    await lua.doString(`local F = __ns.RouteFill
__model = { grind = {}, walkSpeed = __ns.Facade.Route.WALK_SPEED, entrySeconds = __ns.RoutePort.REALIGN_FAR }
for level = 1, 60 do __model.grind[level] = F.MobXp(level, level, "normal") * 3600 / F.KillSeconds(level, level) end`);
    const m = await globalAsJson(lua, "__model");
    return {
      grind: new Map(m.grind.map((v, i) => [i + 1, v])),
      walkSpeed: m.walkSpeed,
      entrySeconds: m.entrySeconds,
      talkSeconds: MODEL.talkSeconds.value,
      crossingSeconds: MODEL.crossingSeconds.value,
    };
  } finally {
    lua.global.close();
  }
}

export function installedAddons() {
  try {
    return join(loadConfig().wowRoot, "Interface", "AddOns");
  } catch {
    return null;
  }
}

export async function foreverWithReputation(store, factions = FACTIONS) {
  const forever = await readForeverFacts(store);
  const addons = installedAddons();
  if (!addons || !existsSync(join(addons, "QuestieDB"))) {
    console.error(
      "no installed QuestieDB: quest reputation requirements are left off the aggregate route",
    );
    return forever;
  }
  for (const faction of factions)
    forever.reputation[faction] = await readQuestieReputation(addons, faction);
  for (const id of await laterPhaseQuests(join(addons, "Questie"))) {
    if (!forever.quests.get(id)?.seen)
      forever.quests.set(id, { ...forever.quests.get(id), later: true });
  }
  return forever;
}

export async function aggregateTables(addons = addonRoot) {
  const questie = join(addons, "Tauracle_QuestieDB", "support", "Forever");
  const leveling = JSON.parse(
    readFileSync(join(repoRoot, "data", "research", "leveling-zones.json"), "utf8"),
  );
  const areaSource = readFileSync(join(questie, "Zones", "areaIdToUiMapId.lua"), "utf8");
  return {
    leveling,
    zones: zoneIds(areaSource),
    areas: areaIds(areaSource),
    xp: await readQuestXp(join(questie, "QuestXP")),
  };
}

export async function aggregateInputs({
  dataAddon = join(addonRoot, "Tauracle_Data"),
  store = defaultStoreDir,
} = {}) {
  const maps = {};
  for (const faction of FACTIONS) maps[faction] = await readArrowQuestData(dataAddon, faction);
  return {
    maps,
    ...(await aggregateTables()),
    forever: await foreverWithReputation(store),
  };
}

const counts = (o) =>
  Object.entries(o)
    .map(([k, n]) => `${k}:${n}`)
    .join(",");

function printFactionAggregateReport(faction, { f, mapsCount, text, listLeft }) {
  if (listLeft) {
    for (const q of f.left)
      printLine(
        `left faction=${faction} quest=${q.id} level=${q.level} why=${q.far ? "farZone" : "belowGrind"} name="${q.name}"`,
      );
    for (const o of f.orphans)
      printLine(`orphan faction=${faction} quest=${o.questId} needs=${o.needs.join(",")}`);
  }
  for (const c of f.itemCycles)
    printLine(`item-cycle faction=${faction} quest=${c.questId} reward=${c.reward}`);
  for (const q of f.unreachableAbility)
    printLine(
      `unreachable-ability faction=${faction} quest=${q.id} name="${q.name}" blocked=${q.blocked.join("; ") || "none"}`,
    );
  printLine(
    `faction=${faction} maps=${mapsCount} bands=${f.bands} maxLevel=${f.maxLevel} guides=${f.guides} quests=${f.quests} group=${f.group} steps=${f.steps} offband=${f.offband} belowGrind=${f.belowGrind} farZone=${f.farZone} orphans=${f.orphans.length} otherFaction=${f.otherFaction} carried=${f.carried} gaps=${f.gaps} addon=${factionAddon(faction)} bytes=${Buffer.byteLength(text)}`,
  );
}

async function aggregateMain({ dataAddon, out, listUnroutable, listLeft, store }) {
  const inputs = await aggregateInputs({ dataAddon, store });
  const { maps } = inputs;
  const built = buildAggregate({
    ...inputs,
    model: await aggregateModel(),
    frames: installedFrames(),
  });
  const r = built.report;
  for (const faction of Object.keys(built.factions)) {
    const text = factionAggregateLua(built, faction);
    writeFactionData(out, faction, "Aggregate.lua", text);
    printFactionAggregateReport(faction, {
      f: r[faction],
      mapsCount: maps[faction].length,
      text,
      listLeft,
    });
  }
  printLine(`excluded=${counts(r.excluded)}`);
  printLine(`grouped=${counts(r.grouped) || "none"}`);
  printLine(
    `unroutable=${r.unroutableQuests.length} by=${counts(r.unroutable) || "none"} placed=${counts(r.placedObjectives) || "none"}`,
  );
  if (listUnroutable)
    for (const q of r.unroutableQuests)
      printLine(`unroutable quest=${q.id} reason=${q.reason} name="${q.name}"`);
  if (r.unresolvedZones.length) console.error(`unresolved zones: ${r.unresolvedZones.join(", ")}`);
}

const { values: cli } = import.meta.main
  ? parseArgs({
      options: {
        aggregate: { type: "boolean" },
        "data-addon": { type: "string" },
        out: { type: "string" },
        unroutable: { type: "boolean" },
        left: { type: "boolean" },
        store: { type: "string" },
      },
    })
  : { values: {} };

if (import.meta.main && cli.aggregate) {
  aggregateMain({
    dataAddon: cli["data-addon"] ?? join(addonRoot, "Tauracle_Data"),
    out: cli.out ?? addonRoot,
    listUnroutable: cli.unroutable,
    listLeft: cli.left,
    store: cli.store ?? defaultStoreDir,
  }).catch((error) => {
    console.error(error.code === "NO_DATA" ? error.message : error);
    process.exitCode = 1;
  });
} else if (import.meta.main) {
  const addons = join(loadConfig().wowRoot, "Interface", "AddOns");
  const compiled = compileInstalled(addons, readQuestData(join(repoRoot, "data", "quests")));
  const r = compiled.report;
  const steps = compiled.guides.reduce((n, g) => n + g.steps.length, 0);
  for (const g of compiled.guides.filter((x) => x.extra))
    printLine(
      `guide="${g.name}" faction=${g.faction} steps=${g.steps.length} dropped=${g.dropped}`,
    );
  for (const [faction, f] of Object.entries(factionSummary(compiled.guides)))
    printLine(`faction=${faction} guides=${f.guides} maxLevel=${f.maxLevel} dropped=${f.dropped}`);
  for (const faction of FACTIONS) {
    const text = factionRouteLua(compiled, faction);
    writeFactionData(addonRoot, faction, "Route.lua", text);
    printLine(
      `faction=${faction} addon=${factionAddon(faction)} file=Route.lua bytes=${Buffer.byteLength(text)}`,
    );
  }
  printLine(
    `listed=${r.listed} skipped=${r.skipped} parsed=${r.parsed} extra=${r.extra} dropped=${r.dropped} guides=${compiled.guides.length} steps=${steps} world=${r.world} zone=${r.zone} unresolved=${r.unresolved} unknown=${Object.keys(r.unknown).length} version=${r.version} hash=${r.hash}`,
  );
  printLine(`notLeveling=${counts(r.notLeveling) || "none"}`);
  printLine(`ignored=${counts(r.ignored)}`);
  if (r.unresolved) console.error(`unresolved zones: ${JSON.stringify(r.unresolvedZones)}`);
  if (Object.keys(r.unknown).length || r.unresolved) {
    console.error(`unknown directives: ${JSON.stringify(r.unknown)}`);
    process.exitCode = 1;
  }
}
