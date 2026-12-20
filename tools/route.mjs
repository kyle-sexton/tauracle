// Compiles RestedXP's Forever guides (plain step text in RXPGuides/Guides) into Tauracle's route data, one
// LoadOnDemand addon per faction: addon/Tauracle_RouteHorde/Route.lua and addon/Tauracle_RouteAlliance/Route.lua.
// RXPGuides' own code never loads; only its guide text is read.
// Usage: node tools/route.mjs        (reads the installed RXPGuides, writes each faction's Route.lua)
//        node tools/route.mjs --aggregate [--data-addon addon/Tauracle_Data] [--out <addon folder root, default addon/>] [--store data/forever/store]
//          (each faction's quests as the arrow reads them, Tauracle_Data with Generated/Plan.lua laid over it, per level
//          band, into that faction's Aggregate.lua)
// Compile settings are fixed per variant: standard = softcore, no season, auction house, normal XP rate;
// survival (Guides/SurvivalGuide) = hardcore. Every directive is either used, counted as ignored, or
// counted as unknown; the CLI fails on any unknown directive.
import { createHash } from 'node:crypto';
import {
  createReadStream,
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  renameSync,
  writeFileSync,
} from 'node:fs';
import { createInterface } from 'node:readline';
import { join } from 'node:path';
import { parseArgs } from 'node:util';
import { addonRoot, loadConfig, repoRoot, tocInterface } from './config.mjs';
import { readJsonl } from './forever/lib/jsonl.mjs';
import { createEngine, globalAsJson, readGlobals } from './lua.mjs';
import { loadUiMapFrames } from './forever/maps.mjs';
import { MODEL } from './route-model.mjs';
import { laterPhaseQuests } from './questie-phases.mjs';
import { SIDE_FACTION, handedStartItem, raceSide } from './data/quests.mjs';
import { RACES, hasBit } from './races.mjs';
import { liveOptions } from './web.mjs';

const clientFrames = () =>
  loadUiMapFrames({
    db2Dir: join(repoRoot, 'data', 'forever', 'out', 'db2'),
    rawCacheRoot: liveOptions().rawCacheRoot,
  });

const QUEST = new Set(['accept', 'turnin', 'complete']);
const GUARD = new Set([
  'isOnQuest',
  'isNotOnQuest',
  'isQuestComplete',
  'isQuestNotComplete',
  'isQuestTurnedIn',
  'isQuestAvailable',
]);
const TEXT = new Set([
  'train',
  'trainer',
  'vendor',
  'abandon',
  'usespell',
  'cast',
  'equip',
  'destroy',
  'emote',
  'stable',
]);
const ANY_ID_GUARDS = new Set(['isOnQuest', 'isNotOnQuest', 'isQuestTurnedIn', 'isQuestAvailable']);
export const IGNORED = new Set([
  'mob',
  'itemStat',
  'waypoint',
  'zone',
  'unitscan',
  'subzone',
  'link',
  'cooldown',
  'timer',
  'aura',
  'macro',
  'bankdeposit',
  'bronzetube',
  'showwhiledead',
  'addquestitem',
  'bankwithdraw',
  'clicknext',
  'engrave',
  'countdown',
]);
const FILTER_TYPOS = { Palsadin: 'Paladin', Dawrf: 'Dwarf', Rogues: 'Rogue' };
const fixFilter = (filter) =>
  filter?.replace(/\b(Palsadin|Dawrf|Rogues)\b/g, (word) => FILTER_TYPOS[word]);
const UNCHECKED = new Set(['itemStat']);
/** The numbers of a directive argument list ("141556", "+98031,98032", "1,2 --comment"). */
const numbers = (arg) =>
  arg
    .replace(/--.*/, '')
    .split(',')
    .map((s) => s.trim().replace(/^\+/, ''))
    .filter(Boolean)
    .map(Number)
    .filter(Number.isFinite);

/** "the" once before a place whose name starts with it: "Get the The Sepulcher flight path" -> "Get the Sepulcher flight path". */
const oneArticle = (s) => s.replace(/\b(the)\s+the\b/gi, '$1');

/** Plain text from a guide line: colour codes, textures, links and the NPC ids RestedXP writes after a name (`Kaya::3438`, which it shows as the name: functions.lua) removed. */
const clean = (s) =>
  oneArticle(
    s
      .replace(/\|T[^|]*\|t/g, '')
      .replace(/\|cRXP_[A-Z]+_|\|c[0-9a-fA-F]{8}|\|r/g, '')
      .replace(/::\d+/g, '')
      .replace(/\s+/g, ' ')
      .trim(),
  );

/**
 * A guide line as [code, comment]: RXPGuides drops everything from `--` to the end of the line before it reads a guide
 * (GuideLoader.lua), filters and text included. The comment is kept apart: a `.goto`'s `--c:zone,x,y` lives there.
 */
export function uncomment(line) {
  const i = line.indexOf('--');
  return i < 0 ? [line, ''] : [line.slice(0, i), line.slice(i)];
}

/** [body, filter] of a line's code (its `--` comment gone): the `<< filter` it ends with, if any. */
function splitFilter(line) {
  const code = ` ${uncomment(line)[0]}`;
  const i = code.lastIndexOf(' << ');
  return i < 0
    ? [code.slice(1).trimEnd(), undefined]
    : [code.slice(1, Math.max(i, 1)), fixFilter(code.slice(i + 4).trim()) || undefined];
}

const pct = (s) => Math.round(Number(s) * 100) / 10000;
/** The leading number of a directive argument, before any comma, label or `--` comment. */
const leadingNumber = (arg) => Number(/^\s*(-?\d+(?:\.\d+)?)/.exec(arg)?.[1]);
const NUM = '(-?\\d+(?:\\.\\d+)?)';
const WORLD = new RegExp(`^(\\d+)\\/(\\d+),${NUM}[\\d.]*,${NUM}`);

const ZONE_ALIASES = {
  StormwindClassic: 'Stormwind City',
  StormwindNew: 'Stormwind City',
  EPLClassic: 'Eastern Plaguelands',
  EPLNew: 'Eastern Plaguelands',
};
const CONTINENTS = { Kalimdor: 1414, 'Eastern Kingdoms': 1415 };

/** Zone name -> uiMapId from QuestieDB's areaIdToUiMapId.lua, whose zone rows end in `-- <Name>` (subzones in `-- A -> B`). */
export function zoneIds(source) {
  const ids = new Map(Object.entries(CONTINENTS));
  for (const m of source.matchAll(/^\s*\[\d+\]\s*=\s*(\d+),\s*--\s*([^\r\n]+?)\s*$/gm)) {
    if (!m[2].includes('->') && Number(m[1]) !== 0 && !ids.has(m[2])) ids.set(m[2], Number(m[1]));
  }
  return ids;
}

/** AreaTable id -> uiMapId from QuestieDB's areaIdToUiMapId.lua. */
export const areaIds = (source) =>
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

export function foreverFrame(uiMapId, name, x, y) {
  const r = REFRAMED[uiMapId];
  if (!r || name === 'StormwindNew') return [x, y];
  const [cl, ct, cw, ch] = r.classic,
    [fl, ft, fw, fh] = r.forever;
  return [round4((fl - (cl - x * cw)) / fw), round4((ft - (ct - y * ch)) / fh)];
}

const OVERLAPPING = {
  1439: { name: 'Darkshore', left: 2941.6665, top: 8333.333, w: 6549.9998, h: 4366.6665 },
  1448: { name: 'Felwood', left: 1641.6666, top: 7133.333, w: 5749.9996, h: 3833.3333 },
};

const onMap = (r, wx, wy) => {
  const x = (r.left - wx) / r.w,
    y = (r.top - wy) / r.h;
  return x >= 0 && x <= 1 && y >= 0 && y <= 1 ? [x, y] : null;
};

function worldOf(point) {
  if (point.space === 'world') return [point.x, point.y];
  const r = OVERLAPPING[point.uiMapId];
  return point.zx === undefined ? null : [r.left - point.zx * r.w, r.top - point.zy * r.h];
}

export function rehomeGuide(steps) {
  const points = new Set();
  for (const step of steps)
    for (const p of [step.point, ...(step.points ?? [])]) if (p) points.add(p);
  const count = {};
  for (const p of points) count[p.uiMapId] = (count[p.uiMapId] ?? 0) + 1;
  for (const p of points) {
    if (!OVERLAPPING[p.uiMapId]) continue;
    const w = worldOf(p);
    if (!w) continue;
    let best = p.uiMapId;
    for (const id of Object.keys(OVERLAPPING).map(Number)) {
      if ((count[id] ?? 0) > (count[best] ?? 0) && onMap(OVERLAPPING[id], ...w)) best = id;
    }
    if (best === p.uiMapId) continue;
    if (p.space !== 'world') {
      const [x, y] = onMap(OVERLAPPING[best], ...w);
      Object.assign(p, { zone: OVERLAPPING[best].name, zx: round4(x), zy: round4(y) });
    }
    p.uiMapId = best;
  }
  return steps;
}

/** Throws when a box of REFRAMED.forever or OVERLAPPING is not the client's (`frames`): a patch moved that map. */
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

export const RELABEL_YARDS = 40;
const UNANIMOUS = 3;

function pointsIn(value, out = []) {
  if (Array.isArray(value)) for (const v of value) pointsIn(v, out);
  else if (value && typeof value === 'object') {
    if (
      typeof value.uiMapId === 'number' &&
      typeof value.x === 'number' &&
      typeof value.y === 'number'
    )
      out.push(value);
    else
      for (const [k, v] of Object.entries(value))
        if (k === 'points' || k === 'mobs' || k === 'objects' || k === 'npcs') pointsIn(v, out);
  }
  return out;
}

function elementPlaces(e, q) {
  if (e.kind === 'accept') return q.starts ?? [];
  if (e.kind === 'turnin') return q.ends ?? [];
  if (e.kind !== 'complete') return [];
  return pointsIn(
    [...(q.objectives ?? []), ...(q.extraObjectives ?? [])].filter(
      (o, i) =>
        !e.objective || o.index === e.objective || (o.index === undefined && i + 1 === e.objective),
    ),
  );
}

const CELL = 100;

export function spawnIndex(rows, frames) {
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
    const cx = Math.floor(w.x / CELL),
      cy = Math.floor(w.y / CELL);
    for (let i = cx - span; i <= cx + span; i++)
      for (let j = cy - span; j <= cy + span; j++) {
        for (const s of cells.get(`${w.inst}:${i}:${j}`) ?? []) {
          if (Math.hypot(s.w.x - w.x, s.w.y - w.y) <= yards)
            votes.set(s.uiMapId, (votes.get(s.uiMapId) ?? 0) + 1);
        }
      }
    return votes;
  };
}

export function relabelSteps(steps, quests, frames, spawnsNear, questieNear) {
  const worldOf = (p) =>
    p.space === 'world'
      ? { x: p.x, y: p.y, inst: p.instance }
      : p.zx === undefined
        ? null
        : frames.toWorld(p.uiMapId, p.zx, p.zy);
  const near = (a, b) => a.inst === b.inst && Math.hypot(a.x - b.x, a.y - b.y) <= RELABEL_YARDS;
  const moved = [],
    rest = [];
  const move = (p, w, to) => {
    const at = frames.toMap(to, w);
    if (!at || at.x < 0 || at.x > 1 || at.y < 0 || at.y > 1) return;
    moved.push({ from: p.uiMapId, to, w });
    if (p.space !== 'world' || p.zx !== undefined)
      Object.assign(p, { zone: frames.map(to).name, zx: round4(at.x), zy: round4(at.y) });
    p.uiMapId = to;
  };
  for (const step of steps) {
    const own = [];
    for (const e of step.elements) {
      const q = e.questId && quests.get(e.questId);
      if (!q) continue;
      for (const p of elementPlaces(e, q)) {
        const w = frames.toWorld(p.uiMapId, p.x, p.y);
        if (w) own.push({ uiMapId: p.uiMapId, w });
      }
    }
    for (const p of [step.point, ...(step.points ?? [])]) {
      const w = p && worldOf(p);
      if (!w) continue;
      const votes = new Map();
      for (const o of own) if (near(o.w, w)) votes.set(o.uiMapId, (votes.get(o.uiMapId) ?? 0) + 1);
      const [best, n] = [...votes].sort((a, b) => b[1] - a[1])[0] ?? [];
      if (best === undefined) {
        rest.push([p, w]);
        continue;
      }
      if (best === p.uiMapId || n <= (votes.get(p.uiMapId) ?? 0)) continue;
      const store = spawnsNear(w, RELABEL_YARDS);
      if ([...store].some(([id, k]) => id !== best && k >= (store.get(best) ?? 0))) continue;
      move(p, w, best);
    }
  }
  const top = (votes) => {
    const [best, n] = [...votes].sort((a, b) => b[1] - a[1])[0] ?? [];
    return best !== undefined && ![...votes].some(([id, k]) => id !== best && k >= n)
      ? best
      : undefined;
  };
  for (const [p, w] of rest) {
    const m = moved.find((x) => x.from === p.uiMapId && near(x.w, w));
    if (m) {
      move(p, w, m.to);
      continue;
    }
    const store = spawnsNear(w, RELABEL_YARDS);
    const only =
      store.size === 1 && [...store.values()][0] >= UNANIMOUS ? [...store.keys()][0] : undefined;
    const best =
      questieNear &&
      (top(questieNear(w, RELABEL_YARDS)) ??
        (only !== undefined ? top(questieNear(w, 2 * RELABEL_YARDS)) : undefined));
    if (best !== undefined && best !== p.uiMapId && top(store) === best) move(p, w, best);
  }
  return steps;
}

const targetsName = (targets, name) =>
  targets.some((t) => {
    const a = t.toLowerCase(),
      b = name.toLowerCase();
    return a === b || b.startsWith(`${a} `) || a.startsWith(`${b} `);
  });

function dropLostTargets(step, quests, npcs) {
  const kept = step.elements
    .filter((e) => e.kind === 'accept' || e.kind === 'turnin')
    .map((e) => ({ kind: e.kind, quest: quests.get(e.questId) }));
  const names = kept
    .flatMap(({ kind, quest }) => (kind === 'accept' ? quest?.starters : quest?.finishers) ?? [])
    .map((id) => npcs.get(id)?.name)
    .filter(Boolean);
  const gone = step.elements.filter(
    (e) =>
      e.lost &&
      kept.every((k) => k.quest) &&
      !targetsName([e.name], names.find((n) => targetsName([e.name], n)) ?? ''),
  );
  for (const e of step.elements) delete e.lost;
  if (!gone.length) return;
  step.elements = step.elements.filter((e) => !gone.includes(e));
  const object =
    !step.elements.some((e) => e.kind === 'target') &&
    kept.find((k) => k.kind === 'accept' && k.quest.startObject)?.quest.startObject;
  for (const e of gone)
    step.text = step.text?.replace(`Talk to ${e.name}`, '').replace(/\s+/g, ' ').trim();
  step.text = [step.text, object && `Accept at ${object}`].filter(Boolean).join('. ') || undefined;
  if (step.text === undefined) delete step.text;
}

const singular = (word) => word.toLowerCase().replace(/s$/, '');

export function adviceForOtherQuests(steps, quests) {
  const inGuide = new Set(steps.flatMap((s) => s.elements.map((e) => e.questId)).filter(Boolean));
  const collects = (id, noun) =>
    (quests.get(id)?.objectives ?? []).some(
      (o) => o.kind === 'item' && singular(o.name?.split(' ').at(-1) ?? '') === noun,
    );
  for (const step of steps) {
    if (!step.text || step.textIf) continue;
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
    if (step.advice) step.text = kept.join(' ') || undefined;
  }
  return steps;
}

export function completeTargets(steps, quests, npcs, faction, frames) {
  const side = { Horde: 'H', Alliance: 'A' }[faction];
  const ours = (n) => n && (!side || !n.friendly || n.friendly.includes(side));
  const worldOf = (p) =>
    p.space === 'world'
      ? { x: p.x, y: p.y, inst: p.instance }
      : p.zx === undefined
        ? null
        : frames.toWorld(p.uiMapId, p.zx, p.zy);
  for (const step of steps) {
    if (step.elements.some((e) => e.lost)) dropLostTargets(step, quests, npcs);
    const targets = step.elements.filter((e) => e.kind === 'target' && e.name).map((e) => e.name);
    if (!targets.length) continue;
    const at = [step.point, ...(step.points ?? [])].filter(Boolean).map(worldOf).filter(Boolean);
    const standsNear = (n) =>
      (n.points ?? []).some((p) => {
        const w = frames.toWorld(p.uiMapId, p.x, p.y);
        return (
          w &&
          at.some((a) => a.inst === w.inst && Math.hypot(a.x - w.x, a.y - w.y) <= RELABEL_YARDS)
        );
      });
    for (const e of step.elements) {
      const q = (e.kind === 'accept' || e.kind === 'turnin') && quests.get(e.questId);
      const givers = ((q ? (e.kind === 'accept' ? q.starters : q.finishers) : null) ?? [])
        .map((id) => npcs.get(id))
        .filter(ours);
      if (!givers.length || givers.some((n) => targetsName(targets, n.name))) continue;
      const name = givers.find(standsNear)?.name;
      if (!name) continue;
      targets.push(name);
      step.elements.push({ kind: 'target', name });
    }
  }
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
      kind: 'world',
      point: {
        uiMapId: Number(world[1]),
        instance: Number(world[2]),
        x: Number(world[3]),
        y: Number(world[4]),
        ...zone,
        space: 'world',
      },
    };
  const named = /^([^,]+),([\d.]+),([\d.]+)/.exec(arg);
  if (named) {
    const name = named[1].trim();
    const uiMapId = resolveZone(name, zones);
    const [zx, zy] = foreverFrame(uiMapId, name, pct(named[2]), pct(named[3]));
    return {
      kind: 'zone',
      name,
      resolved: uiMapId !== undefined,
      point: { zone: name, zx, zy, uiMapId, space: 'map' },
    };
  }
  return { kind: 'unresolved' };
}

const ignore = (report, what) => {
  report.ignored[what] = (report.ignored[what] ?? 0) + 1;
};

/**
 * `.line Zone,x1,y1,x2,y2,...` (RXPGuides functions.lua line): a path drawn on the zone's map, as
 * { uiMapId, points: [[x, y], ...] } in 0..1, or, for `uiMapId/instance` world yards, { uiMapId, instance, space: 'world',
 * points } the addon converts. null without a known zone or two points.
 */
function parseLine(arg, zones) {
  const [zone, ...rest] = arg
    .replace(/--.*/, '')
    .split(',')
    .map((s) => s.trim());
  const numbers = rest.map(Number);
  if (numbers.length < 4 || numbers.length % 2 || !numbers.every(Number.isFinite)) return null;
  const pairs = [];
  for (let i = 0; i < numbers.length; i += 2) pairs.push([numbers[i], numbers[i + 1]]);
  const world = /^\+?(\d+)\/(\d+)$/.exec(zone);
  if (world)
    return { uiMapId: Number(world[1]), instance: Number(world[2]), space: 'world', points: pairs };
  const name = zone.replace(/^\+/, '');
  const uiMapId = resolveZone(name, zones);
  if (uiMapId === undefined) return null;
  return { uiMapId, points: pairs.map(([x, y]) => foreverFrame(uiMapId, name, pct(x), pct(y))) };
}

/** `.pin Zone,x,y[,label]`: one marked place on the zone's map, { uiMapId, x, y, label? } in 0..1; null when unknown. */
function parsePin(arg, zones) {
  const [zone, x, y, ...label] = arg
    .replace(/--.*/, '')
    .split(',')
    .map((s) => s.trim());
  const uiMapId = resolveZone(zone ?? '', zones);
  if (
    uiMapId === undefined ||
    !Number.isFinite(Number(x)) ||
    !Number.isFinite(Number(y)) ||
    x === '' ||
    y === ''
  )
    return null;
  const text = clean(label.join(','));
  const [fx, fy] = foreverFrame(uiMapId, zone, pct(x), pct(y));
  return { uiMapId, x: fx, y: fy, ...(text ? { label: text } : {}) };
}

function xpRateKeeps(value) {
  const m = /^([<>]?)\s*(\d+\.?\d*)-?(\d*\.?\d*)/.exec(value.trim());
  if (!m) return true;
  let min = Number(m[2]),
    max = m[3] ? Number(m[3]) : 0xfff;
  if (m[1] === '<') [min, max] = [0, Number(m[2]) - 1e-4];
  else if (m[1] === '>') [min, max] = [Number(m[2]) + 1e-4, 0xfff];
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
  hardcore: (_value, variant) => variant === 'survival',
  softcore: (_value, variant) => variant !== 'survival',
  xprate: (value) => xpRateKeeps(value),
};

const anyOf = (a, rest) => (rest === true ? true : rest === false ? a : `${a}/(${rest})`);
const allOf = (a, rest) => (rest === false ? false : rest === true ? a : `${a} (${rest})`);

function keepForVariant(tagLines, variant) {
  const hides = [];
  for (const [tag, keeps] of Object.entries(GATES)) {
    let hide = false;
    const lines = tagLines.filter((l) => l.tag === tag);
    for (let i = lines.length - 1; i >= 0; i -= 1) {
      const drop = !keeps(lines[i].value, variant);
      const filter = lines[i].filter;
      if (!filter) hide = drop;
      else hide = drop ? anyOf(`(${filter})`, hide) : allOf(`!(${filter})`, hide);
    }
    if (hide === true) return { keep: false };
    if (hide) hides.push(hide);
  }
  return { keep: true, ...(hides.length ? { hide: hides.map((h) => `(${h})`).join('/') } : {}) };
}

/** An `.xp` line's text when the guide gives none, as RXPGuides functions.lua writes it. */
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

/**
 * `.reputation faction,standing[,value[,skip]]` as RXPGuides functions.lua addon.functions.reputation parses it:
 * { factionId, standing (1 hated .. 8 exalted), value?, guard? }, or null without a faction or standing. The condition
 * is "standing reached" (`value` short of it when negative, into it when 1 or more, that fraction into it when 0..1).
 * Without `skip` the line is a goal to reach. With it the step is hidden: once the condition holds (guard
 * 'belowreputation'), or, with a `<` before the value (or before the standing when there is no value), until it holds
 * (guard 'minreputation').
 */
function parseReputation(arg) {
  const [faction, str = '', value, skip] = arg
    .replace(/--.*/, '')
    .split(',')
    .map((s) => s.trim());
  const factionId = Number(faction);
  const m = /(<?)\s*([\da-z]+)([+.-]?\d*)/i.exec(str.replace(/ /g, ''));
  const standing = m ? (STANDING[m[2].toLowerCase()] ?? Number(m[2])) : NaN;
  if (!factionId || !Number.isInteger(standing) || standing < 1) return null;
  const v = value === undefined ? undefined : /(<?)\s*(-?\d+\.?\d*)/.exec(value);
  const below = value === undefined ? m[1] === '<' : v?.[1] === '<';
  const amount = Number(value) || Number(value === undefined ? m[3] : v?.[2]) || 0;
  return {
    factionId,
    standing,
    ...(amount ? { value: amount } : {}),
    ...(skip ? { guard: below ? 'minreputation' : 'belowreputation' } : {}),
  };
}

const CAUTION = /^(be careful|careful|beware|watch out|avoid)\b/i;

/**
 * A step text line split into what to do and its caution sentences (those starting "Be careful", "Careful",
 * "Beware", "Watch out" or "Avoid"): { text, cautions }. `text` keeps the other sentences, or the whole line when
 * every sentence is a caution.
 */
export function splitCautions(line) {
  const sentences = line.split(/(?<=[.!?])\s+/).filter((s) => s !== '');
  const cautions = sentences.filter((s) => CAUTION.test(s));
  const rest = sentences.filter((s) => !CAUTION.test(s));
  return { text: rest.length > 0 ? rest.join(' ') : line, cautions };
}

function parseStep(lines, report, zones) {
  const step = { elements: [], guards: [], warnings: [] };
  const tagLines = [];
  const filtered = { completewith: [], label: [] };
  const texts = [],
    gotos = [];
  for (const raw of lines) {
    const line = raw.trim();
    if (!line || line.startsWith('--')) continue;
    if (line.startsWith('#')) {
      const [, tag, value = ''] = /^#(\w+)\s*(.*)$/.exec(uncomment(line)[0]) ?? [];
      if (!tag) continue;
      const [, word, rawFilter] = /^(.*?)\s*<<\s*(.*)$/.exec(value.trim()) ?? [null, value.trim()];
      const filter = fixFilter(rawFilter?.trim()) || undefined;
      const entry = filter ? { value: word, filter } : { value: word };
      tagLines.push({ tag, ...entry });
      if (filtered[tag]) filtered[tag].push(entry);
      if (tag === 'level' && Number(word) > 0)
        step.guards.push({ kind: 'minlevel', level: Number(word), ...(filter ? { filter } : {}) });
      continue;
    }
    if (line.startsWith('>>') || line.startsWith('+') || line.startsWith('*')) {
      const [body, filter] = splitFilter(line.replace(/^(>>|\+|\*)/, ''));
      const text = clean(body);
      if (/cRXP_WARN_/.test(body)) {
        step.warnings.push(filter ? { text, filter } : text);
        continue;
      }
      const split = splitCautions(text);
      for (const caution of split.cautions)
        step.warnings.push(filter ? { text: caution, filter } : caution);
      if (split.text) texts.push(filter ? { value: split.text, filter } : { value: split.text });
      continue;
    }
    const m = /^\.(\w+)\s*(.*)$/.exec(line);
    if (!m) continue;
    const [, directive, rest] = m;
    const [body, filter] = splitFilter(rest.startsWith('<<') ? ` ${rest}` : rest);
    const [arg, say] = body.split(/\s*>>\s*/);
    const words = say ? clean(say) : undefined;
    const withFilter = (e) => (filter ? { ...e, filter } : e);
    if (directive === 'goto') {
      const p = parsePoint(`${arg.trim()} ${uncomment(rest)[1]}`, zones);
      report[p.kind] += 1;
      if (p.kind === 'zone' && !p.resolved) {
        step.unresolvedZone = p.name;
        report.unresolved += 1;
        report.unresolvedZones[p.name] = (report.unresolvedZones[p.name] ?? 0) + 1;
      }
      if (p.point) gotos.push(filter ? { point: p.point, filter } : { point: p.point });
      const [, , , radius, optional] = arg
        .replace(/--.*/, '')
        .split(',')
        .map((s) => s.trim());
      if (Number(radius) > 0 && !optional) step.arrive = true;
    } else if (directive === 'line') {
      const line = parseLine(arg, zones);
      if (line) {
        step.lines ??= [];
        step.lines.push(withFilter(line));
      } else ignore(report, 'line');
    } else if (directive === 'pin') {
      const pin = parsePin(arg, zones);
      if (pin) {
        step.pins ??= [];
        step.pins.push(withFilter(pin));
      } else ignore(report, 'pin');
    } else if (directive === 'fp') {
      const [location, flags] = arg
        .replace(/--.*/, '')
        .split(',')
        .map((s) => s.trim());
      const text = words ?? oneArticle(`Get the ${location} flight path`);
      if (location && !(Number(flags) % 2 === 1))
        step.elements.push(withFilter({ kind: 'fp', location, text }));
      else step.elements.push(withFilter({ kind: 'text', text }));
    } else if (directive === 'deathskip') {
      step.elements.push(withFilter({ kind: 'deathskip' }));
    } else if (directive === 'acceptmultiple') {
      // RXPGuides functions.lua addon.functions.acceptmultiple = addon.functions.daily: one accept element, done once
      // any one of the listed quests is taken or turned in (the variants a quest giver offers different characters).
      const questIds = numbers(arg);
      if (questIds.length)
        step.elements.push(
          withFilter({ kind: 'acceptany', questIds, ...(words ? { text: words } : {}) }),
        );
      else ignore(report, directive);
    } else if (directive === 'reputation') {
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
      else step.elements.push(withFilter({ kind: 'text', text: words ?? directive }));
    } else if (QUEST.has(directive)) {
      const [questId, second, objMax] = arg
        .replace(/--.*/, '')
        .split(',')
        .map((x) => Number(x.trim()));
      let id = questId,
        extra =
          directive === 'complete' && second
            ? { objective: second, ...(objMax > 0 ? { objMax } : {}) }
            : directive === 'turnin' && second > 0
              ? { reward: second }
              : {};
      if (directive === 'turnin' && questId < 0) {
        id = -questId;
        extra = { skipIfMissing: true, ...(second > 0 ? { skipIfIncomplete: true } : {}) };
      } else if (directive === 'complete' && questId < 0) {
        id = -questId;
        extra = { ...extra, skipIfMissing: true };
      }
      step.elements.push(
        withFilter({ kind: directive, questId: id, ...extra, ...(words ? { text: words } : {}) }),
      );
    } else if (directive === 'fly') {
      const location = arg.replace(/--.*/, '').trim();
      step.elements.push(
        withFilter({ kind: 'fly', location, text: words ?? `Fly to ${location}` }),
      );
    } else if (directive === 'hs' || directive === 'home') {
      const [areaId] = numbers(arg);
      step.elements.push(
        withFilter({
          kind: directive,
          ...(directive === 'home' && areaId ? { areaId } : {}),
          text: words ?? directive,
        }),
      );
    } else if (directive === 'bindlocation') {
      const [areaId, flags = 0] = numbers(arg);
      step.guards.push(
        withFilter({ kind: 'bindlocation', areaId, ...(flags % 2 === 1 ? { reverse: true } : {}) }),
      );
    } else if (directive === 'gossipoption' || directive === 'skipgossipid') {
      step.elements.push(
        withFilter({ kind: 'gossip', options: numbers(arg), ...(words ? { text: words } : {}) }),
      );
    } else if (directive === 'skipgossip') {
      const choices = numbers(arg);
      step.elements.push(
        withFilter({ kind: 'skipgossip', ...(choices.length ? { choices } : {}) }),
      );
    } else if (directive === 'use') {
      const [itemId] = numbers(arg);
      if (itemId)
        step.elements.push(withFilter({ kind: 'use', itemId, ...(words ? { text: words } : {}) }));
      else report.ignored.use = (report.ignored.use ?? 0) + 1;
    } else if (directive === 'target') {
      for (const name of arg
        .replace(/--.*/, '')
        .split(',')
        .map((s) =>
          s
            .trim()
            .replace(/^\+/, '')
            .replace(/::\d+$/, ''),
        )
        .filter(Boolean)) {
        step.elements.push(withFilter({ kind: 'target', name }));
      }
    } else if (directive === 'collect') {
      const [item, count, questId, objFlags = 0, flags = 0] = arg
        .replace(/--.*/, '')
        .split(',')
        .map((x) => Number(x.trim()));
      const held = item > 0 ? { item, count: count > 0 ? count : 1 } : {};
      if (!(questId > 0)) report.ignored.collect = (report.ignored.collect ?? 0) + 1;
      else if (flags < 0 || (flags & 1) === 1)
        step.elements.push(withFilter({ kind: 'collect', questId, ...held }));
      else
        step.elements.push(
          withFilter({ kind: 'complete', questId, ...held, objFlags: Math.max(objFlags, 0) }),
        );
    } else if (directive === 'disablecheckbox') {
      step.elements.push(withFilter({ kind: 'nocount' }));
    } else if (directive === 'xp') {
      // RXPGuides functions.lua addon.functions.xp: "<N,skip" hides the step until level N is reached;
      // "N,skip" or ">N,skip" hides it once reached; "N-M" means M xp short of level N, "N+M" M xp into it, "N.F" the
      // fraction F of the way into it (0.75: 75%).
      const x = /^([<>]?)\s*(\d+)(?:([+-])(\d+)|(\.\d+))?\s*(,\s*-?\d+)?/.exec(
        arg.replace(/--.*/, '').trim(),
      );
      if (!x) report.ignored.xp = (report.ignored.xp ?? 0) + 1;
      else {
        const [, op, level, sign, amount, fraction, skip] = x;
        const xp = amount
          ? sign === '-'
            ? -Number(amount)
            : Number(amount)
          : fraction
            ? Number(fraction)
            : undefined;
        const reached = { level: Number(level), ...(xp ? { xp } : {}) };
        if (skip)
          step.guards.push(
            withFilter({ kind: op === '<' ? 'minlevel' : 'belowlevel', ...reached }),
          );
        else
          step.elements.push(
            withFilter({ kind: 'xp', ...reached, text: words ?? xpText(reached) }),
          );
      }
    } else if (GUARD.has(directive)) {
      const ids = ANY_ID_GUARDS.has(directive) ? numbers(arg) : [leadingNumber(arg)];
      step.guards.push(
        withFilter({
          kind: directive,
          questId: ids[0],
          ...(ids.length > 1 ? { questIds: ids } : {}),
        }),
      );
    } else if (directive === 'maxlevel') {
      step.guards.push(withFilter({ kind: 'maxlevel', level: leadingNumber(arg) }));
    } else if (directive === 'money') {
      const [amount] = arg.replace(/--.*/, '').split(',');
      const m = /^\s*([<>])\s*(\d+\.?\d*)/.exec(amount);
      if (m)
        step.guards.push(
          withFilter({ kind: 'money', op: m[1], copper: Math.round(Number(m[2]) * 1e4) }),
        );
      else ignore(report, directive);
    } else if (directive === 'itemcount') {
      const [ids = '', count = ''] = arg.replace(/--.*/, '').split(',');
      const items = (ids.match(/\d+/g) ?? []).map(Number);
      const m = /([<>]?)(=?)\s*(\d+)/.exec(count.replace(/ /g, ''));
      if (items.length && m) {
        step.guards.push(
          withFilter({
            kind: 'itemcount',
            items,
            count: Number(m[3]),
            ...(m[1] ? { op: m[1] } : {}),
            ...(m[2] ? { eq: true } : {}),
          }),
        );
      } else ignore(report, directive);
    } else if (directive === 'skill') {
      const [name, level = '', skipstep] = arg
        .replace(/--.*/, '')
        .split(',')
        .map((s) => s.trim());
      const m = /(<?)\s*(\d+)/.exec(level.replace(/ /g, ''));
      if (
        name &&
        m &&
        skipstep !== undefined &&
        skipstep !== '' &&
        Number.isFinite(Number(skipstep))
      ) {
        step.guards.push(
          withFilter({
            kind: 'skill',
            skill: name.toLowerCase(),
            level: Number(m[2]),
            ...(m[1] ? { below: true } : {}),
          }),
        );
      } else ignore(report, directive);
    } else if (directive === 'dungeon') {
      const name = arg.replace(/--.*/, '').trim();
      step.guards.push(
        withFilter({
          kind: 'dungeon',
          name: name.replace(/^!/, ''),
          ...(name.startsWith('!') ? { without: true } : {}),
        }),
      );
    } else if (directive === 'group') {
      const [size] = numbers(arg);
      step.guards.push(withFilter({ kind: 'group', ...(size ? { size } : {}) }));
    } else if (directive === 'solo') {
      step.guards.push(withFilter({ kind: 'solo' }));
    } else if (directive === 'zoneskip') {
      const [names = '', flags = ''] = arg
        .replace(/--.*/, '')
        .split(',')
        .map((s) => s.trim());
      const maps = names.split(/[+/]/).map((n) => resolveZone(n.trim(), zones));
      if (maps.length && maps.every((m) => m !== undefined)) {
        step.guards.push(
          withFilter({ kind: 'zoneskip', maps, ...(Number(flags) & 1 ? { reverse: true } : {}) }),
        );
      } else ignore(report, directive);
    } else if (directive === 'subzoneskip') {
      const [areaId, flags = 0] = numbers(arg);
      if (areaId) {
        step.guards.push(
          withFilter({
            kind: 'subzoneskip',
            areaId,
            ...(flags & 1 ? { reverse: true } : {}),
            ...(flags & 2 ? { mapless: true } : {}),
          }),
        );
      } else ignore(report, directive);
    } else if (TEXT.has(directive)) {
      if (directive === 'train') {
        const [spellId, flags = 0] = numbers(arg);
        if (spellId && flags % 2 === 1)
          step.guards.push(
            withFilter({ kind: 'train', spellId, ...(flags & 2 ? { reverse: true } : {}) }),
          );
      }
      step.elements.push(withFilter({ kind: 'text', text: words ?? directive }));
    } else if (IGNORED.has(directive)) {
      report.ignored[directive] = (report.ignored[directive] ?? 0) + 1;
      if (UNCHECKED.has(directive)) step.unchecked = true;
    } else {
      report.unknown[directive] = (report.unknown[directive] ?? 0) + 1;
    }
  }
  if (gotos.length) {
    step.point = gotos[0].point;
    if (gotos.length > 1) step.points = gotos.slice(1).map(({ point: { zone, ...p } }) => p);
    if (gotos.some((g) => g.filter)) step.gotoIf = gotos;
  }
  const plain = texts
    .filter((t) => !t.filter)
    .map((t) => t.value)
    .join(' ');
  if (plain) step.text = plain;
  if (texts.some((t) => t.filter)) step.textIf = texts;
  const optional = tagLines.filter((l) => l.tag === 'optional');
  if (optional.some((l) => !l.filter)) step.optional = true;
  else if (optional.length) step.optionalIf = optional.map(({ filter }) => ({ filter }));
  for (const [tag, lines] of Object.entries(filtered)) {
    if (!lines.length) continue;
    if (lines[0].filter) step[`${tag}If`] = lines;
    else step[tag] = lines[0].value;
  }
  if (tagLines.some((l) => l.tag === 'sticky')) step.sticky = true;
  const requires = tagLines.find((l) => l.tag === 'requires' && !l.filter)?.value;
  if (requires) step.requires = requires;
  coverRewardSplits(step);
  return { step, tagLines };
}

function coverRewardSplits(step) {
  const splits = new Map();
  for (const e of step.elements) {
    if (e.kind === 'turnin') {
      if (!splits.has(e.questId)) splits.set(e.questId, []);
      splits.get(e.questId).push(e);
    }
  }
  for (const [questId, list] of splits) {
    if (list.length < 2 || list.some((e) => !e.filter) || !list.some((e) => e.reward)) continue;
    const last = list[list.length - 1];
    const text = list.find((e) => e.text)?.text;
    step.elements.splice(step.elements.indexOf(last) + 1, 0, {
      kind: 'turnin',
      questId,
      filter: `!(${list.map((e) => `(${e.filter})`).join('/')})`,
      ...(text ? { text } : {}),
    });
  }
}

function parseGuide(text, variant, faction, report, zones) {
  const [header, ...chunks] = text.split(/^\s*step\b/m);
  const guide = { variant, faction, steps: [] };
  const next = [];
  for (const raw of header.split(/\r?\n/)) {
    const line = uncomment(raw)[0].trim();
    const tag = /^#(\w+)\s*(.*)$/.exec(line);
    if (tag && tag[1] === 'next') {
      // Each `#next A;B << filter` line holds for the characters its filter applies to (RXPGuides reads the line only for
      // them): every guide it names keeps that filter, `A << filter;B << filter`, and the lines add up.
      const [names, filter] = tag[2].split(/\s*<<\s*/);
      for (const name of names
        .split(';')
        .map((s) => s.trim())
        .filter(Boolean))
        next.push(filter ? `${name} << ${filter.trim()}` : name);
    } else if (tag && ['name', 'group', 'defaultfor', 'subgroup'].includes(tag[1]))
      guide[tag[1]] = tag[2].trim();
    else if (tag && tag[1] === 'maxlevel')
      guide.maxlevel = leadingNumber(tag[2]); // RXPGuides IsGuideActive LevelCheck
    else if (tag && tag[1] === 'hardcore') guide.variant = 'survival';
    else if (line.startsWith('<<')) guide.filter = line.slice(2).trim();
  }
  if (next.length) guide.next = next.join(';');
  const parsed = [];
  for (const chunk of chunks) {
    const [first, ...lines] = chunk.split(/\r?\n/);
    const { step, tagLines } = parseStep(lines, report, zones);
    const filter = fixFilter(/<<\s*(.+)$/.exec(uncomment(first)[0])?.[1]?.trim());
    const { keep, hide } = keepForVariant(tagLines, guide.variant);
    if (filter && hide) step.filter = `(${filter}) !(${hide})`;
    else if (filter || hide) step.filter = filter ?? `!(${hide})`;
    parsed.push({ step, keep });
  }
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
  for (const key of ['ignored', 'unknown'])
    for (const [k, n] of Object.entries(own[key])) report[key][k] = (report[key][k] ?? 0) + n;
}

/** { guide, report } for one guide's text (the body of RXPGuides.RegisterGuide). */
export function compileGuideText(text, { variant = 'standard', faction, zones } = {}) {
  const report = emptyReport();
  return { guide: parseGuide(text, variant, faction, report, zones), report };
}

/**
 * A guide's `#guideKind` (gearset, attunement, key, profession): RestedXP tags its endgame and profession guides with
 * one and no leveling guide, so a guide that has one stays off the leveling route.
 */
const guideKind = (text) => /^\s*#guideKind\s+(\S+)/m.exec(text.split(/^\s*step\b/m)[0])?.[1];

export const EXTRA_GUIDES = [
  'Guides/RestedXP Horde 20-30.lua',
  'Guides/RestedXP Alliance 23-30.lua',
];

function routeFiles(rxpDir) {
  const read = (file) => () => readFileSync(join(rxpDir, ...file.split('/')), 'utf8');
  const list = readFileSync(join(rxpDir, 'Guides', 'GuideList-forever.xml'), 'utf8');
  const listed = [...list.matchAll(/<Script file="([^"]+)"/g)].map((m) => {
    const file = m[1];
    const variant =
      file.startsWith('Guides/forever/') && !file.includes('/dungeon/')
        ? 'standard'
        : file.startsWith('Guides/SurvivalGuide/')
          ? 'survival'
          : null;
    return { file, variant, read: read(file) };
  });
  const extra = EXTRA_GUIDES.filter((file) => existsSync(join(rxpDir, ...file.split('/')))).map(
    (file) => ({ file, variant: 'standard', extra: true, read: read(file) }),
  );
  return [...listed, ...extra];
}

const QUEST_KINDS = new Set(['accept', 'turnin', 'complete']);

/**
 * The steps `keep` holds, in order. A dropped step's labels go on to the next kept step of the guide (the previous one
 * when none follows), so completewith steps aimed at them close where RXPGuides closes them: `labels` gains one entry per
 * label, its ordered { value, filter? } lines (a `#label` alone is one line without a filter).
 */
export function keepSteps(steps, keep) {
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

/** Drops the quest elements whose quest `questIds` lacks, and each step left with none; returns the steps dropped. */
export function keepKnownQuests(guide, questIds) {
  const before = guide.steps.length;
  guide.steps = keepSteps(guide.steps, (step) => {
    const quests = step.elements.filter((e) => QUEST_KINDS.has(e.kind));
    if (!quests.length) return true;
    step.elements.forEach((e, i) => {
      const next =
        e.kind === 'target' &&
        step.elements.slice(i + 1).find((x) => x.kind === 'target' || QUEST_KINDS.has(x.kind));
      if (next && (next.kind === 'accept' || next.kind === 'turnin') && !questIds.has(next.questId))
        e.lost = true;
    });
    step.elements = step.elements.filter(
      (e) => !QUEST_KINDS.has(e.kind) || questIds.has(e.questId),
    );
    return step.elements.some((e) => QUEST_KINDS.has(e.kind));
  });
  return before - guide.steps.length;
}

const nextNames = (next) =>
  (next ?? '')
    .split(';')
    .map((entry) => {
      const name = entry.split('<<')[0].trim();
      return name.slice(name.lastIndexOf('\\') + 1);
    })
    .filter(Boolean);

/**
 * A guide whose `next` names no guide this route has (it points into RestedXP's paid guides) continues with the
 * extra guides of its faction and variant that start above it, lowest level first; Features/Route/Port.lua takes
 * the first that applies to the character. A Forever guide may jump ahead (the levels between fall to the
 * aggregate route); an extra guide only continues into one starting by its own top level + 1, and the extra guides
 * that end the faction's levels continue nowhere, so the alternative (JJ) chains are never spliced in.
 */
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
    if (onward.length) guide.next = [guide.next, ...onward.map((g) => g.name)].join(';');
  }
}

const firstLevel = (name) => Number(/^(\d+)/.exec(name ?? '')?.[1] ?? NaN) || undefined;
const topLevel = (name) => Number(/^\d+-(\d+)/.exec(name ?? '')?.[1] ?? NaN) || undefined;

/** The installed RXPGuides version and a hash of the guide files the route compiles: { version, hash }. */
export function guideHash(rxpDir) {
  const hash = createHash('sha256');
  for (const f of routeFiles(rxpDir)) if (f.variant) hash.update(f.read());
  return { version: rxpVersion(rxpDir), hash: hash.digest('hex').slice(0, 16) };
}

const rxpVersion = (rxpDir) =>
  /^## Version:\s*(\S+)/m.exec(readFileSync(join(rxpDir, 'RXPGuides.toc'), 'utf8'))?.[1] ??
  'unknown';

/**
 * { guides, report } for an RXPGuides folder: every guide GuideList-forever.xml lists, standard and survival.
 * `zones` (zoneIds) resolves `.goto Zone,x,y` names; a name it lacks counts as unresolved. The extra guides
 * (EXTRA_GUIDES) compile only with `questIds`, the quest ids of the Forever dump; without it they are skipped.
 * A step kept after one of those drops carries `n`, its number before them, which Port.Chain builds its id from: a saved
 * mark or skip names the same step whatever the quest data and zone table held at compile time.
 */
export function compileRoutes(
  rxpDir,
  { zones, questIds, quests, sides, frames, spawnsNear, questieNear, npcs } = {},
) {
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
    if (extra && !questIds) {
      report.extraSkipped += 1;
      continue;
    }
    const source = read();
    if (extra) report.extra += 1;
    else report.parsed += 1;
    const faction = /if faction == "Alliance" then return end/.test(source)
      ? 'Horde'
      : /if faction == "Horde" then return end/.test(source)
        ? 'Alliance'
        : undefined;
    for (const m of source.matchAll(/RXPGuides\.RegisterGuide\(\s*\[\[([\s\S]*?)\]\]\s*\)/g)) {
      const kind = guideKind(m[1]);
      if (kind) {
        report.notLeveling[kind] = (report.notLeveling[kind] ?? 0) + 1;
        continue;
      }
      const own = extra ? emptyReport() : report;
      const guide = parseGuide(m[1], variant, faction, own, zones);
      guide.steps.forEach((s, i) => {
        s.n = i + 1;
      });
      if (extra) {
        const before = guide.steps.length;
        guide.steps = keepSteps(guide.steps, (s) => s.unresolvedZone === undefined);
        guide.extra = true;
        guide.dropped = before - guide.steps.length + keepKnownQuests(guide, questIds);
        report.dropped += guide.dropped;
        mergeCounts(report, own);
      }
      if (quests) arrivalQuests(guide, quests);
      if (quests && sides) sideQuests(guide, quests, sides);
      if (quests && frames && spawnsNear)
        relabelSteps(guide.steps, quests, frames, spawnsNear, questieNear);
      if (quests && npcs && frames)
        completeTargets(guide.steps, quests, npcs, guide.faction, frames);
      if (quests) adviceForOtherQuests(guide.steps, quests);
      guide.steps = placeSticky(guide.steps);
      guide.steps.forEach((s, i) => {
        delete s.unresolvedZone;
        delete s.arrive;
        for (const e of s.elements) delete e.lost;
        if (s.n === i + 1) delete s.n;
      });
      guides.push(guide);
    }
  }
  if (report.extra) linkExtraGuides(guides);
  Object.assign(report, guideHash(rxpDir));
  return { guides, report };
}

const COUNTED = new Set(['accept', 'acceptany', 'turnin', 'complete', 'collect', 'xp', 'fp']);

export function arrivalQuests(guide, quests) {
  const completes = new Set(
    guide.steps.flatMap((s) =>
      s.elements.filter((e) => e.kind === 'complete').map((e) => e.questId),
    ),
  );
  for (const s of guide.steps) {
    const onQuest = s.guards.filter((g) => g.kind === 'isOnQuest');
    if (!s.arrive || onQuest.length !== 1 || s.elements.some((e) => COUNTED.has(e.kind))) continue;
    const q = onQuest[0].questId,
      info = quests.get(q);
    if (info && !completes.has(q) && (info.special & 2) === 2 && !info.objectives?.length)
      s.elements.push({ kind: 'complete', questId: q, objective: 1 });
  }
}

const toSide = (filter, side) =>
  filter ? `${SIDE_FACTION[side]} (${filter})` : SIDE_FACTION[side];
const namesSide = (filter, side) =>
  Boolean(filter) && !filter.includes('/') && filter.split(/\s+/).includes(SIDE_FACTION[side]);

/**
 * Keeps one side's quests of a guide for both off the other side: a quest whose races and store side (`sides`, id -> A, H
 * or AH) both name one side is filtered to it, and the other side gets its twin, the quest of the same name, givers and
 * enders, where there is one. A guard on a quest without a twin stays, since the other side never passes it. A quest only
 * one of the two names one-sided stays, for tools/route-audit.mjs to report.
 */
export function sideQuests(guide, quests, sides) {
  const sideOf = (id) => {
    const side = raceSide(quests.get(id)?.races);
    return side && sides.get(id) === side ? side : null;
  };
  const used = new Set(guide.steps.flatMap((s) => s.elements.map((e) => e.questId)));
  const same = (a, b) => a?.length > 0 && String(a) === String(b);
  const twinOf = (id) => {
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
  };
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
      const side = sideFor(e),
        twin = side && twinOf(e.questId);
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
  (step.requires ?? '')
    .split('<<')[0]
    .split(';')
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

/** compileRoutes over the installed RXPGuides in `addons` (Interface/AddOns), as the CLI runs it; `maps` = readQuestData rows. */
export function compileInstalled(
  addons,
  maps,
  { frames = clientFrames(), store = join(repoRoot, 'data', 'forever', 'store') } = {},
) {
  const zones = zoneIds(
    readFileSync(
      join(addons, 'QuestieDB', 'support', 'Forever', 'Zones', 'areaIdToUiMapId.lua'),
      'utf8',
    ),
  );
  const questIds = maps.length
    ? new Set(maps.flatMap((m) => (m.quests ?? []).map((q) => q.id)))
    : undefined;
  if (!questIds)
    console.error(
      'no quest data in data/quests: the 20-30 guides are skipped (node tools/questie.mjs)',
    );
  const quests = new Map(maps.flatMap((m) => (m.quests ?? []).map((q) => [q.id, q])));
  const files = ['npc.jsonl', 'object.jsonl'].map((f) => join(store, f));
  const records = (f) =>
    readFileSync(f, 'utf8')
      .split('\n')
      .filter(Boolean)
      .map((line) => JSON.parse(line));
  const spawnsNear =
    frames && files.every((f) => existsSync(f))
      ? spawnIndex(files.flatMap(records), frames)
      : undefined;
  if (frames) checkTypedFrames(frames);
  const questStore = join(store, 'quest.jsonl');
  const sides = existsSync(questStore)
    ? new Map(records(questStore).map((r) => [r.id, r.fields?.faction]))
    : undefined;
  if (!spawnsNear)
    console.error(
      'no client map frames or Forever store: guide points keep the maps RestedXP wrote',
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
  return compileRoutes(join(addons, 'RXPGuides'), {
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

/**
 * The quest ids the guides accept, complete or turn in, ascending (both factions, every variant). A negative id is
 * RXPGuides' skip-if-missing form of the same quest (functions.lua: `id = math.abs(id)`); an id that is no integer is
 * dropped. `tally` gains { negative, invalid } element counts for the ids it normalized or dropped.
 */
export function routeQuestIds(guides, tally = {}) {
  const ids = new Set();
  for (const g of guides)
    for (const s of g.steps)
      for (const e of s.elements) {
        if (!QUEST.has(e.kind)) continue;
        const id = e.questId;
        if (!Number.isInteger(id) || id === 0) tally.invalid = (tally.invalid ?? 0) + 1;
        else {
          if (id < 0 || e.skipIfMissing) tally.negative = (tally.negative ?? 0) + 1;
          ids.add(Math.abs(id));
        }
      }
  return [...ids].sort((a, b) => a - b);
}

/** Per faction: { guides, maxLevel, dropped } for the standard guides, maxLevel from the guide names' top levels. */
export function factionSummary(guides) {
  const out = {};
  for (const g of guides) {
    if (g.variant !== 'standard') continue;
    const factionKey = g.faction ?? 'any';
    out[factionKey] ??= { guides: 0, maxLevel: 0, dropped: 0 };
    const f = out[factionKey];
    f.guides += 1;
    f.maxLevel = Math.max(f.maxLevel, topLevel(g.name) ?? 0);
    f.dropped += g.dropped ?? 0;
  }
  return out;
}

const lua = (v) => {
  if (Array.isArray(v)) return `{${v.map(lua).join(',')}}`;
  if (v && typeof v === 'object')
    return `{${Object.entries(v)
      .filter(([, x]) => x !== undefined)
      .map(([k, x]) => `${/^[A-Za-z_]\w*$/.test(k) ? k : `[${JSON.stringify(k)}]`}=${lua(x)}`)
      .join(',')}}`;
  if (typeof v === 'number' && !Number.isFinite(v)) throw new Error(`not a finite number: ${v}`);
  return typeof v === 'string' ? JSON.stringify(v) : String(v);
};

/** Lua source for Generated/Route.lua: ns.GeneratedRoute = { guides, rxp = { version, hash } }. */
export function renderRouteLua({ guides, report }) {
  return [
    '-- Generated by tools/route.mjs from RXPGuides guide text. Do not edit; rerun the tool.',
    'local _, ns = ...',
    `ns.GeneratedRoute = ${lua({ guides, rxp: { version: report.version, hash: report.hash } })}`,
    '',
  ].join('\n');
}

export const FACTIONS = ['Horde', 'Alliance'];

/** The guides one faction's addon holds: the faction's own and those for either faction. */
export const guidesFor = (guides, faction) =>
  guides.filter((g) => g.faction === undefined || g.faction === faction);

export const factionAddon = (faction) => `Tauracle_Route${faction}`;

const DATA_FILES = ['Route.lua', 'Aggregate.lua'];

const EXPORT_LUA = [
  "-- Generated by tools/route.mjs. Hands this addon's route data to Tauracle (Features/Route/Data.lua).",
  'local _, ns = ...',
  'Tauracle.RouteData:Receive({ route = ns.GeneratedRoute, aggregate = ns.GeneratedAggregate })',
  '',
].join('\n');

/** The TOC of a faction's data addon, loading `files` in order. */
export function factionToc(faction, files) {
  return [
    `## Interface: ${tocInterface()}`,
    `## Title: Tauracle route data (${faction})`,
    `## Notes: The ${faction} leveling route, loaded by Tauracle after login. Generated by tools/route.mjs.`,
    '## LoadOnDemand: 1',
    '## Dependencies: Tauracle',
    '',
    ...files,
    '',
  ].join('\n');
}

/**
 * Writes `file` (Route.lua or Aggregate.lua) of a faction's data addon under `root`, then its Export.lua and a TOC
 * listing the data files the folder holds, so either tool run alone leaves a loadable addon. Returns the TOC's files.
 */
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
  write('Export.lua', EXPORT_LUA);
  const files = [...DATA_FILES.filter((f) => existsSync(join(dir, f))), 'Export.lua'];
  write(`${name}.toc`, factionToc(faction, files));
  return files;
}

const CLASSES = [
  [1, 'Warrior'],
  [2, 'Paladin'],
  [4, 'Hunter'],
  [8, 'Rogue'],
  [16, 'Priest'],
  [64, 'Shaman'],
  [128, 'Mage'],
  [256, 'Warlock'],
  [1024, 'Druid'],
];
const FACTION_LETTER = { Horde: 'H', Alliance: 'A' };
const QUEST_FLAG = { raid: 64, periodic: [4096, 32768, 65536] };
const VERB = {
  creature: 'Kill',
  killcredit: 'Kill',
  object: 'Use',
  item: 'Collect',
  spell: 'Cast',
  reputation: 'Gain reputation with',
};
const CAPITAL_SIDE = { 1453: 'A', 1455: 'A', 1457: 'A', 1454: 'H', 1456: 'H', 1458: 'H' };
const CAPITALS = new Set(Object.keys(CAPITAL_SIDE).map(Number));
const CONTINENT_MAPS = new Set([1414, 1415]);
const OWN_CLIENT = new Set(['client-cache', 'saves']);
const SIDELINE_GROUPS = new Set([5, 7]);
const SIDELINE_SORTS = new Set([-22, -284, -641, -666]);
const NO_FACTS = {
  quests: new Map(),
  battlegrounds: new Set(),
  continents: new Map(),
  factions: new Map(),
  reputation: {},
  droppers: new Map(),
  spawnZones: new Map(),
  rewards: new Map(),
};
const QUEST_ITEM_CLASS = 12;
/** The store's `sourcemore` type of a quest. */
const SOURCE_QUEST = 5;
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

/** The `<<` filter for a quest's race and class masks in one faction, '' for no filter, or null when it is not for the faction. */
function questFilter(quest, faction) {
  const parts = [];
  if (quest.races) {
    const races = RACES.filter(([bit, , f]) => f === faction && hasBit(quest.races, bit)).map(
      ([, name]) => name,
    );
    if (!races.length) return null;
    const classic = RACES.filter(
      ([bit, name, f]) => f === faction && name !== 'Skyborne' && hasBit(quest.races, bit),
    ).length;
    if (classic < 4) parts.push(races.join('/'));
  }
  if (quest.classes) {
    const classes = CLASSES.filter(([bit]) => hasBit(quest.classes, bit)).map(([, name]) => name);
    if (classes.length && classes.length < CLASSES.length) parts.push(classes.join('/'));
  }
  return parts.map((p) => (p.includes('/') ? `(${p})` : p)).join(' ');
}

const onRoute = (points, routable) => (points ?? []).some((p) => routable.has(p.uiMapId));

const ELITE_QUEST = 1;
const DUNGEON_QUEST = 81;

/** 'raid' for a quest QuestieDB flags a raid quest, 'elite' for one with an elite objective or that the sources type as an elite quest and that has work to do, else null. */
const groupKind = (quest) =>
  hasBit(quest.flags, QUEST_FLAG.raid)
    ? 'raid'
    : quest.dungeon
      ? 'dungeon'
      : quest.elite || (quest.objectives ?? []).some((o) => o.elite)
        ? 'elite'
        : null;

/** Whether a quest the store types as a dungeon quest names another creature as its target than the one the quest data places. */
const targetInside = (quest, fact) =>
  fact?.dungeonTargets !== undefined &&
  (quest.objectives ?? []).some(
    (o) =>
      o.kind === 'creature' &&
      o.npcs?.length &&
      !o.npcs.some((id) => fact.dungeonTargets.includes(id)),
  );

/**
 * Why a quest cannot be on the leveling route, or null; `unroutable` also says which end is off the route
 * (start, end or start+end). `routable` holds the uiMapIds of every band zone and every zone map on a continent. A raid
 * or elite quest (groupKind), or one `near` such a quest (in its chain), is routed for a group, its ends wherever they
 * are (routableQuest), as long as the quest data places its end and places its start outside an instance. A quest
 * repeatable only so a lost item can be had again (the store's `handsStartItem`) is the one way into the chain that
 * item starts, and is routed.
 */
function exclusion(quest, xp, routable, facts, near = false) {
  const fact = facts.quests.get(quest.id);
  if (quest.skill) return { why: 'profession' };
  if (
    (hasBit(quest.special, 1) && !fact?.handsStartItem) ||
    QUEST_FLAG.periodic.some((bit) => hasBit(quest.flags, bit))
  )
    return { why: 'repeatable' };
  const known = xp.get(quest.id);
  if (known && known[1] <= 0) return { why: 'noxp' };
  if (fact?.seasonal) return { why: 'event' };
  if (fact?.sideline || SIDELINE_SORTS.has(quest.sort)) return { why: 'sideline' };
  if (fact?.absent) return { why: 'absent' };
  if (fact?.later) return { why: 'later' };
  if (facts.battlegrounds.has(quest.sort)) return { why: 'pvp' };
  const ends = [
    onRoute(quest.starts, routable) ? null : 'start',
    onRoute(quest.ends, routable) ? null : 'end',
  ].filter(Boolean);
  const placedAt = (points) => (points ?? []).some((p) => !instanceSpot(p));
  const nowhere = !placedAt(quest.starts) || !quest.ends?.length;
  if (ends.length && (nowhere || (!groupKind(quest) && !near)))
    return { why: 'unroutable', reason: ends.join('+') };
  return null;
}

const instanceSpot = (p) => p.x < 0 || p.y < 0;

/**
 * The quest with the objectives the route can do, or why it cannot be routed. A quest a group does keeps every
 * objective, one inside an instance as a step with no point, and a turn-in only inside an instance as a step with no
 * point, and says why (`group`): 'raid' or 'elite' (groupKind),
 * 'dungeon' (an objective only inside an instance, or work off the route's maps), or 'unplaced' (a quest `near` one a
 * group does, with an objective the quest data places nowhere).
 */
function routableQuest(quest, routable, reputation, near = false) {
  const reachable = (points) =>
    onRoute(points, routable) || (points ?? []).some((p) => CONTINENT_MAPS.has(p.uiMapId));
  const placed = {};
  const objectives = [];
  let group = groupKind(quest);
  const open = Boolean(group) || near;
  const inside = () => {
    if (group !== 'raid') group = 'dungeon';
  };
  if (open && !(reachable(quest.starts) && reachable(quest.ends))) inside();
  for (const o of quest.objectives ?? []) {
    if (reachable(o.points)) {
      objectives.push(o);
      continue;
    }
    if (o.points?.length && o.points.every(instanceSpot)) {
      inside();
      objectives.push({ ...o, points: [] });
      continue;
    }
    const rep = o.kind === 'reputation' ? reputation?.get(quest.id) : undefined;
    if (
      rep?.min &&
      rep.goal &&
      rep.min[0] === o.id &&
      rep.goal[0] === o.id &&
      rep.min[1] >= rep.goal[1]
    ) {
      objectives.push({ ...o, onAccept: true });
      continue;
    }
    if (open) {
      if (o.points?.length) inside();
      else group ??= 'unplaced';
      objectives.push(o);
      continue;
    }
    return [null, { why: 'unroutable', reason: `objective:${o.kind || 'text'}` }, placed];
  }
  for (const o of objectives) if (o.via) placed[o.via] = (placed[o.via] ?? 0) + 1;
  const ends = open && quest.ends?.length && quest.ends.every(instanceSpot) ? [] : quest.ends;
  return [{ ...quest, objectives, ends, ...(group ? { group } : {}) }, null, placed];
}

/** The levels from..to no guide covers, as "none" or ranges ("51,53-54"). */
export function levelGaps(guides, from, to) {
  const missing = [];
  for (let level = from; level <= to; level += 1)
    if (!guides.some((g) => g.from <= level && level <= g.to)) missing.push(level);
  if (!missing.length) return 'none';
  const ranges = [];
  for (const level of missing) {
    const last = ranges.at(-1);
    if (last && last[1] === level - 1) last[1] = level;
    else ranges.push([level, level]);
  }
  return ranges.map(([a, b]) => (a === b ? `${a}` : `${a}-${b}`)).join(',');
}

const distance = (a, b) => Math.hypot(a.x - b.x, a.y - b.y);

/**
 * The point of `points` nearest `from` on the same map, and its distance (10 when only other maps have one, on `home`
 * before its continent at 10.5 before the rest at 11).
 */
function nearest(points, from, home, continentOf = () => undefined) {
  let best = null;
  let bestDistance = Infinity;
  const side = continentOf(home);
  for (const p of points) {
    const d =
      from && p.uiMapId === from.uiMapId
        ? distance(p, from)
        : p.uiMapId === home
          ? 10
          : side !== undefined && continentOf(p.uiMapId) === side
            ? 10.5
            : 11;
    if (d < bestDistance) [best, bestDistance] = [p, d];
  }
  return [best, bestDistance];
}

/** Every quest's accept, objectives and turn-in, each after what it needs (an object after the items its quest lists before it, such as a cage's key), nearest open point next. */
function orderTasks(quests, start, home, continentOf) {
  const tasks = [];
  const inZone = new Set(quests.map((q) => q.id));
  for (const q of quests) {
    const pre = [...(q.preQuestGroup ?? []), ...(q.preQuestSingle ?? []).slice(0, 1)]
      .filter((p) => inZone.has(p))
      .map((p) => `turnin:${p}`);
    tasks.push({ key: `accept:${q.id}`, kind: 'accept', quest: q, points: q.starts, after: pre });
    const work = (q.objectives ?? []).map((o, i) => [o, i + 1]).filter(([o]) => !o.onAccept);
    const items = (o, index) =>
      o.kind === 'object'
        ? work
            .filter(([w, i]) => w.kind === 'item' && i < index)
            .map(([, i]) => `complete:${q.id}:${i}`)
        : [];
    for (const [o, index] of work)
      tasks.push({
        key: `complete:${q.id}:${index}`,
        kind: 'complete',
        quest: q,
        objective: o,
        index,
        points: o.points,
        after: [`accept:${q.id}`, ...items(o, index)],
      });
    tasks.push({
      key: `turnin:${q.id}`,
      kind: 'turnin',
      quest: q,
      points: q.ends,
      after: [`accept:${q.id}`, ...work.map(([, index]) => `complete:${q.id}:${index}`)],
    });
  }
  const done = new Set();
  const out = [];
  let at = start;
  let left = tasks;
  while (left.length) {
    const open = left.filter((t) => t.after.every((k) => done.has(k)));
    let pick = null;
    let pickDistance = Infinity;
    for (const t of open.length ? open : left) {
      const placed = t.points.filter((p) => p.x >= 0 && p.y >= 0);
      const [point, d] = placed.length ? nearest(placed, at, home, continentOf) : [null, 0];
      if (d < pickDistance) [pick, pickDistance] = [{ task: t, point }, d];
    }
    out.push(pick);
    done.add(pick.task.key);
    at = pick.point ?? at;
    left = left.filter((t) => t !== pick.task);
  }
  return out;
}

const ITEM_FROM = { object: 'in', quest: 'reward of' };

/** "Starts from <item>", and where the first of its sources has it: "(drops from <NPC>)", "(in <object>)" or "(reward of <quest>)". */
function startItemText({ name, from }) {
  const s = from.find((f) => f.name);
  const where = s ? ` (${ITEM_FROM[s.kind] ?? 'drops from'} ${s.name})` : '';
  return `Starts from ${name ?? 'an item'}${where}`;
}

/** The first word of a kill credit the client names as an order ("Rescue Serlina Starbright"), not as a mob. */
const CREDIT_ORDER =
  /^(?:Kill Credit:\s*)?(?=(?:Discover|Find|Light|Place|Relieve|Rescue|Speak)\s)/;

/** Judgment: the letters of the quest's own words that fit on the step frame. */
const ASK_LETTERS = 240;
const sameText = (a, b) =>
  typeof a === 'string' &&
  typeof b === 'string' &&
  a.trim().toLowerCase() === b.trim().toLowerCase();

/** The whole sentences of a quest's objective text that fit in ASK_LETTERS, '' when the first does not. */
function askText(ask = '') {
  let text = '';
  for (const sentence of ask
    .replace(/\s+/g, ' ')
    .trim()
    .match(/[^.!?]+(?:[.!?]+|$)/g) ?? []) {
    if (text.length + sentence.length > ASK_LETTERS) break;
    text += sentence;
  }
  return text.trim();
}

/**
 * What an objective's step asks. A kill the log names otherwise than its mob ("Rog'mar Trainee fed"), an event and an
 * item nothing placed drops, holds or sells are told in the quest's own words (`fact.ask`): no verb fits them.
 */
function workText(o, q, label, fact = {}, rewards = new Map()) {
  const needs = fact.needs ?? [];
  const kill = o.kind === 'creature' || o.kind === 'killcredit';
  const from = o.kind === 'item' ? rewards.get(o.id) : undefined;
  if (from && from.questId !== q.id) {
    const times = fact.asks?.find((a) => sameText(a.text, o.name))?.count ?? 1;
    const brings = (from.asks ?? []).map((a) => `${a.count * times} ${a.text}`).join(', ');
    return `Collect ${label}: the reward of ${from.name}${brings ? ` (bring ${brings}${from.holder ? `, in ${from.holder}` : ''})` : ''}`;
  }
  const told =
    o.kind === 'event' ||
    (kill && needs.length > 0 && !needs.some((n) => sameText(n, o.name))) ||
    (o.kind === 'item' && !o.via && !o.npcs?.length && !o.objects?.length);
  const ask = told ? askText(fact.ask) : '';
  const plain =
    o.kind === 'event'
      ? label
      : kill && CREDIT_ORDER.test(label)
        ? label.replace(CREDIT_ORDER, '')
        : `${o.via === 'vendor' ? 'Buy' : (VERB[o.kind] ?? 'Complete')} ${label}`;
  const text = !ask
    ? plain
    : q.objectives.length > 1
      ? `${label.replace(CREDIT_ORDER, '').replace(/[.!]+$/, '')}. ${ask}`
      : ask;
  const holder =
    o.kind === 'item' && !ask
      ? o.objects?.find((x) => x.name && !sameText(x.name, o.name))?.name
      : undefined;
  const uses = (fact.uses ?? []).filter((name) => !text.includes(name) && !sameText(name, o.name));
  const story = holder && uses.length ? askText(fact.ask) : '';
  return `${text}${holder ? ` (in ${holder})` : ''}${uses.length ? ` (use ${uses.join(', ')})` : ''}${story ? `. ${story}` : ''}`;
}

function toStep(
  { task, point },
  filter,
  xp,
  {
    factions = new Map(),
    reputation = new Map(),
    group = false,
    quests = new Map(),
    rewards = new Map(),
  } = {},
) {
  const q = task.quest;
  const element = { kind: task.kind, questId: q.id, text: q.name };
  const step = { elements: [element], guards: group ? [{ kind: 'group' }] : [], warnings: [] };
  if (point) step.point = { uiMapId: point.uiMapId, zx: point.x, zy: point.y, space: 'map' };
  if (task.kind === 'accept') {
    step.text = q.startItem
      ? startItemText(q.startItem)
      : q.startObject
        ? `Accept at ${q.startObject}`
        : 'Accept';
    const reward = xp.get(q.id)?.[1];
    if (reward) element.text = `${q.name} (${reward} xp)`;
    if (q.requiredLevel) step.guards.push({ kind: 'minlevel', level: q.requiredLevel });
    for (const p of q.preQuestGroup ?? [])
      step.guards.push({ kind: 'isQuestTurnedIn', questId: p });
    if (q.heldItem) step.guards.push({ kind: 'itemcount', items: [q.heldItem], count: 1 });
    else if (q.preQuestSingle?.length)
      step.guards.push({ kind: 'anyTurnedIn', questIds: q.preQuestSingle });
    if (q.exclusiveTo?.length) step.guards.push({ kind: 'noneTaken', questIds: q.exclusiveTo });
    const rep = reputation.get(q.id);
    if (rep?.min) step.guards.push({ kind: 'minreputation', ...standingOf(rep.min) });
    if (rep?.max) step.guards.push({ kind: 'belowreputation', ...standingOf(rep.max) });
  } else if (task.kind === 'complete') {
    const o = task.objective;
    element.objective = task.index;
    // No amount: QuestieDB stores none (an objective's `count` in older quest data is its map icon).
    const named = o.kind === 'reputation' ? factions.get(o.id) : undefined;
    step.text = workText(o, q, named ?? o.text ?? o.name ?? q.name, quests.get(q.id), rewards);
  } else {
    step.text = 'Turn in';
  }
  if (filter) step.filter = filter;
  return step;
}

const consensusKey = (o) =>
  `${o.kind === 'creature' || o.kind === 'killcredit' ? 'npc' : o.kind}:${o.id}`;

/**
 * A data/quests row with the aggregated quest data of one quest (tools/plan.mjs compileQuestOverrides: objectives,
 * itemSource, location, start, end) laid over it, as the quest port does in the game: the objective list replaced (a
 * known one keeps its spots, a new one has none), an item's dropping NPCs and holding objects replaced, spots replaced,
 * start and end at the override's spots, else where its NPC stands; an item start or end with no spots keeps the row's,
 * and an item start is `startItem` { name, from }.
 */
const everyPlaced = (list) => Boolean(list?.length) && list.every((o) => o.points?.length);

export function withOverrides(quest, fields, npcs = new Map()) {
  if (!fields) return quest;
  const q = { ...quest };
  const own = fields.objectives && everyPlaced(q.objectives) ? q.objectives : null;
  if (fields.objectives) {
    const known = new Map(
      (q.objectives ?? []).filter((o) => o.id != null).map((o) => [consensusKey(o), o]),
    );
    const byText = new Map(
      (q.objectives ?? [])
        .filter((o) => o.id == null && o.text)
        .map((o) => [`${o.kind}:${o.text}`, o]),
    );
    q.objectives = fields.objectives.map((w) => {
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
            kind: w.kind === 'npc' ? 'creature' : w.kind,
            id: w.id,
            name: w.name,
            elite: false,
            points: [],
          };
    });
  }
  if (fields.itemSource) {
    q.objectives = (q.objectives ?? []).map((o) => {
      const sources = o.kind === 'item' && fields.itemSource[o.id];
      if (!sources) return o;
      const objects = sources
        .filter((s) => s.kind === 'object')
        .map((s) => ({ id: s.id, name: s.name }));
      return {
        ...o,
        npcs: sources.filter((s) => s.kind !== 'object').map((s) => s.id),
        objects: objects.length ? objects : undefined,
      };
    });
  }
  const located = (list) =>
    fields.location
      ? list.map((o) => {
          const points = o.id != null && fields.location[consensusKey(o)];
          return points ? { ...o, points } : o;
        })
      : list;
  if (q.objectives) q.objectives = located(q.objectives);
  if (own && !everyPlaced(q.objectives)) q.objectives = located(own);
  for (const [kind, key, givers] of [
    ['start', 'starts', 'starters'],
    ['end', 'ends', 'finishers'],
  ]) {
    const e = fields[kind];
    if (!e) continue;
    q[givers] = e.kind === 'npc' && e.id ? [e.id] : [];
    if (e.points?.length) q[key] = e.points;
    else if (e.kind === 'item') q[key] = q[key] ?? [];
    else q[key] = (e.kind === 'npc' && npcs.get(e.id)?.points) || [];
  }
  if (fields.start?.kind === 'item')
    q.startItem = { name: fields.start.name, from: fields.start.from ?? [] };
  return q;
}

const walkPoints = (npc) =>
  (npc?.paths ?? []).flatMap((p) => p.points.map(([x, y]) => ({ uiMapId: p.uiMapId, x, y })));
const placesOf = (npc) => (npc.paths?.length ? walkPoints(npc) : (npc.points ?? []));

/** Route.CARAVAN: the share of its map a giver walks away from where its scripted quest is taken. */
const CARAVAN = 0.1;
const SCRIPTED = 2;

/** Where a scripted quest of a giver that walks far is taken: the place it stops at; else null. */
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

/** Port.REALIGN_RED: the levels above him at which a mob is no longer one to seek. */
const LEVELS_ABOVE = 3;
const spot = (p) => `${p.uiMapId}:${p.x.toFixed(4)}:${p.y.toFixed(4)}`;

/** An item's points without those where only a hostile mob too high for the quest stands; all of them when no other is left. */
function withinReach(points, droppers, level) {
  if (!(level > 0)) return points;
  const above = (n) => n.friendly === undefined && n.minLevel > level + LEVELS_ABOVE;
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

/**
 * The quest with its starts and ends on its givers' spawns (those in `home` when any is), and a collect objective's
 * points on its one dropper's spawns when they share a zone with its own and no other dropper of the item the store
 * names (`store.droppers`, item id -> npc ids; `store.spawnZones`, npc id -> uiMapIds) spawns in a zone of its own
 * points that his spawns leave out.
 */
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
  const objectives = (quest.objectives ?? []).map((o) => {
    if (o.kind !== 'item' || !o.points?.length) return o;
    const droppers = (o.npcs ?? []).map((id) => npcs.get(id)).filter(Boolean);
    const holders = (o.objects ?? [])
      .map((x) => (x.points ? x : objects.get(x.id)))
      .filter(Boolean);
    if ((o.npcs ?? []).length === 1 && droppers.length === 1 && !(o.objects ?? []).length) {
      const places = placesOf(droppers[0]);
      const zones = new Set(o.points.map((p) => p.uiMapId));
      const lost = [...zones].filter((z) => !places.some((p) => p.uiMapId === z));
      const others = [...(store.droppers.get(o.id) ?? [])].filter((id) => id !== o.npcs[0]);
      const elsewhere = others.some((id) => lost.some((z) => store.spawnZones.get(id)?.has(z)));
      return places.some((p) => zones.has(p.uiMapId)) && !elsewhere ? { ...o, points: places } : o;
    }
    if (!(o.npcs ?? []).length && holders.length)
      return { ...o, points: holders.flatMap((x) => x.points ?? []) };
    return droppers.length > 1 ? { ...o, points: withinReach(o.points, droppers, quest.level) } : o;
  });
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
          vendors ? { ...o, via: 'vendor' } : o,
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

/**
 * One faction's data/quests rows as { usable quests, outcomes: [{ quest, out (exclusion), text }], cycles }. A
 * quest started by an item only quests hand out (startItem.rewardOf), with no prerequisite of its own, is opened by one
 * of those quests (preQuestSingle, for the route's order) and accepted while the item is held (heldItem); `cycles` lists
 * each reward quest left out of that because it waits on the item's quest itself.
 */
function routableQuests(maps, { overrides, xp, routable, facts, areas, faction }) {
  const quests = new Map();
  const npcs = new Map();
  const objects = new Map();
  for (const map of maps) {
    for (const q of map.quests ?? []) if (!quests.has(q.id)) quests.set(q.id, q);
    for (const n of map.npcs ?? [])
      npcs.set(n.id, { ...n, points: [...(npcs.get(n.id)?.points ?? []), ...(n.points ?? [])] });
    for (const o of map.objects ?? [])
      objects.set(o.id, {
        ...o,
        points: [...(objects.get(o.id)?.points ?? []), ...(o.points ?? [])],
      });
  }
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
        objectives: q.objectives.map((o) => (o.kind === 'creature' ? { ...o, points: [] } : o)),
      });
  }
  for (const r of facts.rewards.values())
    r.holder ??= quests
      .get(r.questId)
      ?.objectives?.flatMap((o) => o.objects ?? [])
      .find((o) => o.name)?.name;
  for (const [id, q] of quests)
    if (facts.quests.get(id)?.elite && q.objectives?.length) quests.set(id, { ...q, elite: true });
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

function homesOf(quests, { bandOf, researched, routable, continentOf }) {
  const mapsOf = (points) => [
    ...new Set((points ?? []).map((p) => p.uiMapId).filter((id) => routable.has(id))),
  ];
  const homes = new Map();
  const pending = [];
  for (const q of quests) {
    const band = bandOf(q);
    if (!band) continue;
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
    if (home !== undefined) homes.set(q.id, home);
    else pending.push([q, options[0]]);
  }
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
  for (const [q, fallback] of pending)
    if (!homes.has(q.id) && fallback !== undefined) homes.set(q.id, fallback);
  return homes;
}

const questOf = (step) => step.elements[0]?.questId;
const VALUED_TO = 40;
const VALUED_FROM = 55;
const TRIPS_TO = 30;
const MOUNT_OBJECTIVE =
  /\blearn the \w+ riding skill\b|\bchoose your (first|epic) mount\b|\blearn to summon your \w+/i;
const prerequisites = (q) => [...(q.preQuestGroup ?? []), ...(q.preQuestSingle ?? [])];

function keepQuestOrder(guides, rank, proposed) {
  const at = new Map();
  guides.forEach((g, gi) => {
    g.steps.forEach((s) => {
      at.set(s, gi);
    });
  });
  const byQuest = new Map();
  for (const s of at.keys())
    if (questOf(s) !== undefined) byQuest.set(questOf(s), [...(byQuest.get(questOf(s)) ?? []), s]);
  for (const list of byQuest.values()) {
    list.sort((a, b) => rank.get(a) - rank.get(b));
    let ceiling = Infinity;
    for (let i = list.length - 1; i >= 0; i -= 1) {
      const s = list[i];
      if (proposed.has(s) && guides[proposed.get(s)].from > ceiling) proposed.delete(s);
      ceiling = Math.min(ceiling, guides[proposed.get(s) ?? at.get(s)].from);
    }
  }
  return proposed;
}

function carryAcross(guides, continentOf, rank, grouped = () => false) {
  const proposed = new Map();
  guides.forEach((g, gi) => {
    const home = continentOf(g.uiMapId);
    const later = (h, hi, step) =>
      hi !== gi && h.from >= g.from && (grouped(step) || h.steps.some((s) => !grouped(s)));
    for (const step of g.steps) {
      const side = step.point && continentOf(step.point.uiMapId);
      if (home === undefined || side === undefined || side === home) continue;
      const t = [
        guides.findIndex((h, hi) => later(h, hi, step) && h.uiMapId === step.point.uiMapId),
        guides.findIndex((h, hi) => later(h, hi, step) && continentOf(h.uiMapId) === side),
      ]
        .filter((i) => i >= 0)
        .sort((a, b) => guides[a].from - guides[b].from)[0];
      if (t !== undefined) proposed.set(step, t);
    }
  });
  keepQuestOrder(guides, rank, proposed);
  const moves = guides.map(() => []);
  for (const g of guides) {
    g.steps = g.steps.filter((step) => {
      if (!proposed.has(step)) return true;
      moves[proposed.get(step)].push(step);
      return false;
    });
  }
  guides.forEach((g, gi) => {
    if (moves[gi].length) g.steps = [...moves[gi], ...g.steps];
  });
  return proposed.size;
}

const ORDER = { accept: 0, complete: 1, turnin: 2 };

/** The accepts of `guides` that wait on a turn-in no step of `guides` makes (isQuestTurnedIn, anyTurnedIn): { questId, needs }. */
export function unopened(guides) {
  const steps = guides.flatMap((g) => g.steps);
  const turned = new Set(steps.filter((s) => s.elements[0]?.kind === 'turnin').map(questOf));
  const out = [];
  for (const s of steps) {
    if (s.elements[0]?.kind !== 'accept') continue;
    const needs = (s.guards ?? []).flatMap((g) =>
      g.kind === 'isQuestTurnedIn' && !turned.has(g.questId)
        ? [g.questId]
        : g.kind === 'anyTurnedIn' && !g.questIds.some((q) => turned.has(q))
          ? g.questIds
          : [],
    );
    if (needs.length) out.push({ questId: questOf(s), needs });
  }
  return out;
}

export function questOrderFaults(guides) {
  const seen = new Map();
  const faults = [];
  guides.forEach((g, gi) => {
    g.steps.forEach((step, si) => {
      for (const e of step.elements) {
        if (e.questId === undefined || ORDER[e.kind] === undefined) continue;
        seen.set(e.questId, [
          ...(seen.get(e.questId) ?? []),
          { kind: e.kind, from: g.from, gi, step: si + 1, guide: g.name },
        ]);
      }
    });
  });
  for (const [questId, list] of seen) {
    for (const a of list) {
      for (const b of list) {
        if (
          ORDER[a.kind] < ORDER[b.kind] &&
          (b.from < a.from || (b.gi === a.gi && b.step < a.step))
        ) {
          faults.push({
            questId,
            element: b.kind,
            guide: b.guide,
            step: b.step,
            after: { element: a.kind, guide: a.guide, step: a.step },
          });
        }
      }
    }
  }
  return faults;
}

/**
 * What the vetted store (data/forever/store) adds to the aggregate's choice of quests: per quest its winning faction
 * letter, its base experience (Wowhead list), whether it is a world-event quest (Wowhead category2 9), a sideline (professions, miscellaneous) and whether only QuestieDB or the client's db2 know
 * it, or only ForeverDB's Classic data does while QuestieDB always hides it and no Wowhead list has it (Khan Jehn), whether it teaches a riding skill or mount (MOUNT_OBJECTIVE) and whether it teaches an ability (`ability`: a spell
 * whose store `questTaught` names the quest, or a reward item a trainer-taught class spell's tooltip names as its tool,
 * such as a totem; `teaches` lists them as "spell:<id>" and "item:<id>", so quests teaching one thing are told apart from
 * quests teaching another) and whether it hands an item that starts a quest (`handsStartItem`: a store item with a `startQuestId`
 * lists the quest among its sources, such as the paladin's Tome of Divinity); the battleground areas; each zone map's
 * continent; faction names.
 */
export async function readForeverFacts(storeDir) {
  const facts = {
    quests: new Map(),
    battlegrounds: new Set(),
    continents: new Map(),
    factions: new Map(),
    reputation: {},
    droppers: new Map(),
    spawnZones: new Map(),
    rewards: new Map(),
  };
  const file = (name) => join(storeDir, `${name}.jsonl`);
  const rewardsOf = new Map();
  const taught = new Map();
  if (existsSync(file('quest'))) {
    for await (const r of readJsonl(file('quest'))) {
      const fact = {};
      if (typeof r.fields?.faction === 'string') fact.faction = r.fields.faction;
      if (r.fields?.extra?.category2 === 9) fact.seasonal = true;
      if (typeof r.fields?.extra?.xp === 'number') fact.xp = r.fields.extra.xp;
      if (
        SIDELINE_GROUPS.has(r.fields?.extra?.category2) ||
        SIDELINE_SORTS.has(r.fields?.extra?.category)
      )
        fact.sideline = true;
      const listed = Object.values(r.sources ?? {}).some((s) => s.startsWith('wowhead'));
      const classicOnly =
        r.fields?.extra?.source === 'classic' && r.fields?.extra?.hidden === 'always' && !listed;
      if (
        classicOnly ||
        !Object.values(r.sources ?? {}).some((s) => s !== 'questie' && s !== 'db2')
      )
        fact.absent = true;
      if (
        Object.entries(r.sources ?? {}).some(
          ([field, s]) =>
            OWN_CLIENT.has(s) || (s === 'eglink' && (field === 'starts' || field === 'ends')),
        )
      )
        fact.seen = true;
      if ((r.fields?.objectives ?? []).some((o) => MOUNT_OBJECTIVE.test(o.text ?? '')))
        fact.mount = true;
      const targets = (r.fields?.extra?.wants ?? [])
        .filter((w) => w.kind === 'npc')
        .map((w) => w.id);
      if (r.fields?.extra?.type === DUNGEON_QUEST && targets.length) fact.dungeonTargets = targets;
      if (r.fields?.extra?.type === ELITE_QUEST && r.fields.extra.questTag === ELITE_QUEST)
        fact.elite = true;
      const asked = r.fields?.objectives ?? [];
      fact.name = r.fields?.name;
      fact.ask = asked.find((o) => o.kind === 'text')?.text;
      fact.needs = asked.filter((o) => o.kind === 'requirement').map((o) => o.text);
      fact.asks = asked
        .filter((o) => o.kind === 'requirement')
        .map((o) => ({ text: o.text, count: o.count ?? 1 }));
      const rewards = (r.fields?.extra?.itemrewards ?? []).map(([id]) => id);
      if (rewards.length) rewardsOf.set(r.id, rewards);
      facts.quests.set(r.id, fact);
    }
  }
  const toolNames = new Set();
  if (existsSync(file('spell'))) {
    for await (const r of readJsonl(file('spell'))) {
      const extra = r.fields?.extra ?? {};
      for (const list of Object.values(extra.questTaught ?? {}))
        for (const e of list)
          for (const id of e.quests ?? [])
            taught.set(id, [...(taught.get(id) ?? []), `spell:${r.id}`]);
      const lines = extra.lines ?? [];
      const at = lines.indexOf('Tools:');
      if (extra.trainerClasses?.length && at >= 0 && typeof lines[at + 1] === 'string') {
        for (const name of lines[at + 1].split(', ')) toolNames.add(name);
      }
    }
  }
  const tools = new Set();
  const handing = new Set();
  if (existsSync(file('item'))) {
    for await (const r of readJsonl(file('item'))) {
      if (toolNames.has(r.fields?.name)) tools.add(r.id);
      for (const id of handedStartItem(r)?.rewards ?? []) handing.add(id);
      const drops = [
        ...(r.fields?.extra?.npcDrops ?? []),
        ...(r.fields?.sources ?? []).filter((s) => s.kind === 'drop').map((s) => s.id),
      ];
      if (drops.length) facts.droppers.set(r.id, new Set(drops));
      const sources = r.fields?.sources ?? [];
      if (sources.length && sources.every((s) => s.kind === 'quest'))
        facts.rewards.set(r.id, { questId: sources[0].id });
      if (
        r.fields?.class === QUEST_ITEM_CLASS &&
        (r.fields.extra?.effects ?? []).some((e) => e.startsWith('Use:'))
      ) {
        for (const s of r.fields.extra.sourcemore ?? []) {
          const fact = s.t === SOURCE_QUEST ? facts.quests.get(s.ti) : undefined;
          if (fact) fact.uses = [...(fact.uses ?? []), r.fields.name];
        }
      }
    }
  }
  for (const [id, fact] of facts.quests) {
    const teaches = [
      ...new Set([
        ...(taught.get(id) ?? []),
        ...(rewardsOf.get(id) ?? [])
          .filter((item) => tools.has(item))
          .map((item) => `item:${item}`),
      ]),
    ].sort();
    if (teaches.length) Object.assign(fact, { ability: true, teaches });
    if (handing.has(id)) fact.handsStartItem = true;
  }
  for (const [item, r] of facts.rewards) {
    const fact = facts.quests.get(r.questId);
    if (fact?.name) facts.rewards.set(item, { ...r, name: fact.name, asks: fact.asks });
    else facts.rewards.delete(item);
  }
  const dropping = new Set([...facts.droppers.values()].flatMap((ids) => [...ids]));
  if (dropping.size && existsSync(file('npc'))) {
    for await (const line of createInterface({
      input: createReadStream(file('npc')),
      crlfDelay: Infinity,
    })) {
      const id = Number(/^\{"id":(\d+)/.exec(line)?.[1]);
      if (!dropping.has(id)) continue;
      facts.spawnZones.set(
        id,
        new Set((JSON.parse(line).fields?.spawns ?? []).map((p) => p.uiMapId)),
      );
    }
  }
  if (existsSync(file('zone'))) {
    const maps = new Map();
    for await (const r of readJsonl(file('zone'))) {
      const extra = r.fields?.extra ?? {};
      if (extra.zoneType === 'Battleground') facts.battlegrounds.add(r.id);
      if (/\/maps\/\d+/.test(extra.url ?? '')) maps.set(r.id, extra);
    }
    for (const [id, extra] of maps) {
      if (extra.type !== 3) continue;
      let parent = extra.parentId;
      for (
        let depth = 0;
        parent !== undefined && !CONTINENT_MAPS.has(parent) && depth < 4;
        depth += 1
      )
        parent = maps.get(parent)?.parentId;
      if (CONTINENT_MAPS.has(parent)) facts.continents.set(id, parent);
    }
  }
  if (existsSync(file('faction'))) {
    for await (const r of readJsonl(file('faction')))
      if (typeof r.fields?.name === 'string') facts.factions.set(r.id, r.fields.name);
  }
  return facts;
}

/** QuestieDB's reputation requirements for `faction`, loaded headlessly from `addonsDir`: quest id -> { min?, max?, goal? } ([factionId, value]; goal is the reputation objective). */
export async function readQuestieReputation(addonsDir, faction) {
  const { loadQuestieDB } = await import('./questie.mjs');
  const { lua } = await loadQuestieDB(addonsDir, { faction });
  try {
    await lua.doString(`__rep = {} local Q = LibQuestieDB.Quest
for _, id in ipairs(Q.GetAllIds()) do
  local min, max, goal = Q.Get(id, "requiredMinRep"), Q.Get(id, "requiredMaxRep"), (Q.Get(id, "objectives") or {})[4]
  if min or max or goal then __rep[tostring(id)] = { min = min, max = max, goal = goal } end
end`);
    const rows = await globalAsJson(lua, '__rep');
    return new Map(Object.entries(rows ?? {}).map(([id, r]) => [Number(id), r]));
  } finally {
    lua.global.close();
  }
}

/**
 * Per quest of one zone guide's `tasks` (orderTasks), the experience grinding pays at its level in the time it adds to
 * the guide: talking at its giver and finisher, and at each place the walk there and back from the nearest place of
 * another quest of the guide.
 */
function grindCost(tasks, { frames, model, levelOf, band }) {
  const spots = tasks.map(({ task, point }) => ({
    id: task.quest.id,
    talk: task.kind !== 'complete',
    at: point && frames.toWorld(point.uiMapId, point.x, point.y),
  }));
  const added = new Map();
  for (const s of spots) {
    let seconds = s.talk ? model.talkSeconds : 0;
    if (s.at) {
      let yards = Infinity;
      for (const o of spots)
        if (o.id !== s.id && o.at?.inst === s.at.inst)
          yards = Math.min(yards, Math.hypot(o.at.x - s.at.x, o.at.y - s.at.y));
      seconds += Number.isFinite(yards) ? (2 * yards) / model.walkSpeed : model.crossingSeconds;
    }
    added.set(s.id, (added.get(s.id) ?? 0) + seconds);
  }
  const out = new Map();
  for (const {
    task: { quest },
  } of tasks) {
    const level = Math.min(band.to, Math.max(band.from, levelOf(quest) || band.from));
    out.set(quest.id, (model.grind.get(level) * added.get(quest.id)) / 3600);
  }
  return out;
}

/**
 * The experience grinding pays at `level` in the time a trip to one zone guide's `tasks` takes: reaching the zone
 * (`model.entrySeconds`), walking from place to place in their order and talking at each giver and finisher.
 */
function tripCost(tasks, { frames, model, level }) {
  let seconds = model.entrySeconds,
    at = null;
  for (const { task, point } of tasks) {
    if (task.kind !== 'complete') seconds += model.talkSeconds;
    const w = point && frames.toWorld(point.uiMapId, point.x, point.y);
    if (!w) continue;
    if (at)
      seconds +=
        at.inst === w.inst
          ? Math.hypot(at.x - w.x, at.y - w.y) / model.walkSpeed
          : model.crossingSeconds;
    at = w;
  }
  return (model.grind.get(level) * seconds) / 3600;
}

/**
 * The aggregate route: per faction, one guide per level band and zone, the band's zones of `leveling`
 * (data/research/leveling-zones.json) first, then every other zone where a quest of the band's levels is done,
 * holding the band's quests for that faction (race and class quests filtered), ordered nearest-first. Where a quest's
 * starts, ends or an objective lie in several zones, those in the other side's zones are dropped when the rest hold at
 * least half the points and one of them is in a zone the route walks (an objective's in its quest's start or end zone
 * kept), such as the Lunaclaw Spirit of the Night Elf's Body and Heart (6001), which QuestieDB places in Darkshore and
 * The Barrens. The other side's zones are those only another faction's bands name, save where one of this faction's
 * own quests (store side, no class) starts and ends, such as Stonetalon Peak for the Alliance.
 * A quest's zone is where it starts on the continent of its work, else where its work is, else its chain's,
 * followed however far the chain runs (an objective found on more than one continent, a common drop such as Linen
 * Cloth, is no work zone);
 * a quest's objectives and turn-in on another continent move to the first guide on that continent in the same or a later band. `forever`
 * (readForeverFacts) leaves out world-event, unwitnessed, battleground and other-faction quests. With `model`
 * (aggregateModel) and `frames` (the client map frames), in the bands that start at or below VALUED_TO or at or above
 * VALUED_FROM, a quest is left out when it and the quests it opens pay less than grinding in the time they add to their
 * guides (grindCost), weighed again over the quests kept until none more is left out; then, in the bands that start at
 * or below TRIPS_TO, a zone outside the band's researched zones is left out when its quests, with what the quests kept
 * elsewhere that they open pay, pay less than grinding in the trip to it (tripCost), or when it is the other side's and
 * none of its quests is this faction's own, such as Ratchet's in The Barrens for the Alliance at 10-16; a class quest
 * the rules below keep regardless pays for no other quest's trip, since only its class walks there for it. The bands and zones beyond are
 * left unweighed: weighing them too leaves each continent's work of a band done before the band is outlevelled, and the
 * walk crosses back and forth for what remains (tests/route-aggregate-walk.mjs). A weighed quest no routable chain
 * opens (a prerequisite the aggregate never has) is left out too, and so is every quest whose prerequisites these rules
 * left out, until none more is: no accept waits on a turn-in the route leaves out. A class quest that teaches an ability
 * (readForeverFacts `ability`) that a routable chain opens, or a mount quest (a store objective MOUNT_OBJECTIVE matches),
 * of any band, with what of the chain that opens it the aggregate has (where one of several quests opens it, one for each
 * of its races and classes, such as the Tauren's and the Skyborne's Great Cat Spirit), is never left out: the bench cannot see the spell
 * or riding speed it pays; each step of such an ability quest's chain carries `ability`, which the Aggregate source walks
 * before the zone work of every band reached (Sources/Aggregate/Adapter.lua), and `chain`, the class quests of every
 * ability chain its quest is in, which tell that source the player has begun it. The class quests of a chain only
 * one race can take, given and turned in within one zone, carry `sole` when no other routed quest teaches that race the
 * lesson (the Skyborne hunter's pet on Zephras Isle): that source walks them first from another continent too, as the
 * race's route may leave the zone before the chain opens. The accept of a class quest whose chain only leads to lessons
 * another quest of the character's teaches too carries a `lesson` guard: `taught` lists, per lesson, the quests that
 * teach it, and the step goes once each lesson has one turned in. Other class quests, such as a weapon
 * reward, are weighed like any quest. report[faction]
 * .unreachableAbility lists each of the faction's ability class quests left off the route, with the quests that block it
 * (excluded, of no routable chain, or absent from the quest data); report[faction].itemCycles the start-item loops
 * routableQuests left open.
 * A quest a group does (routableQuest's `group`) is routed with a `group` guard on each of its steps (Group quests on
 * the route, RoutePort's `group` guard, as RestedXP's .group steps carry it), and so is every quest only such a quest
 * opens, and every quest of an ability or mount chain that cannot be done without a raid or dungeon quest, or one whose
 * objective the quest data places nowhere (the warlock's Dreadsteed). An ability or mount chain that can be done without one keeps its elite steps unguarded, for the threat
 * check to hold or warn at the player's level (Features/Survival/Holds.lua): the rogue's Poisons behind the elite of
 * Mission: Possible But Not Probable. A guarded quest has no say in the default route: it neither pays for nor costs
 * the worth and trip rules, a raid, elite or dungeon quest sets no other quest's home, and it comes after the solo work
 * of its zone guide, its zone after the band's solo zones; it is left out only when no routable chain opens it. report[faction].group counts them.
 * `maps` = data/quests rows, one list for every faction or { <faction>: rows } (readQuestData for each), `zones` = zone
 * name -> uiMapId, `xp` = QuestXP id -> [level, xp], `overrides` = the aggregated quest data by quest id
 * (compileQuestOverrides' quests), laid over the rows (withOverrides). The report's excluded, unroutable and
 * placedObjectives count each quest id once, from the first faction whose rows hold it; report[faction] counts its own.
 */
export function buildAggregate({
  maps,
  leveling,
  zones,
  areas = new Map(),
  xp,
  overrides = {},
  forever = NO_FACTS,
  model = null,
  frames = null,
}) {
  const facts = { ...NO_FACTS, ...forever };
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
  for (const [faction, bands] of Object.entries(leveling.factions)) {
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
    const letter = FACTION_LETTER[faction];
    const sideOf = (q) => facts.quests.get(q.id)?.faction;
    const otherSide = (q) => ['A', 'H'].includes(sideOf(q)) && sideOf(q) !== letter;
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
        const starts = ourSide(friendly(q.starts)),
          ends = ourSide(friendly(q.ends));
        const given = new Set([...(starts ?? []), ...(ends ?? [])].map((p) => p.uiMapId));
        const objectives = q.objectives?.map((o) =>
          o.points?.length ? { ...o, points: ourSide(o.points, given) } : o,
        );
        return { ...q, starts, ends, ...(objectives ? { objectives } : {}) };
      });
    const byId = new Map(fits.map((q) => [q.id, q]));
    const reachable = new Map();
    const reach = (id) => {
      if (!reachable.has(id)) {
        reachable.set(id, false);
        const q = byId.get(id);
        reachable.set(
          id,
          Boolean(q) &&
            (q.preQuestGroup ?? []).every(reach) &&
            (!q.preQuestSingle?.length || q.preQuestSingle.some(reach)),
        );
      }
      return reachable.get(id);
    };
    const audience = (q) =>
      RACES.filter(([bit, , f]) => f === faction && (!q?.races || hasBit(q.races, bit))).flatMap(
        ([race]) =>
          CLASSES.filter(([bit]) => !q?.classes || hasBit(q.classes, bit)).map(
            ([bit]) => `${race}:${bit}`,
          ),
      );
    const kept = new Set();
    const keep = (id) => {
      if (id === undefined || kept.has(id)) return;
      kept.add(id);
      const q = byId.get(id);
      for (const p of q?.preQuestGroup ?? []) keep(p);
      if (!q?.preQuestSingle?.length) return;
      const open = new Set(audience(q));
      const cover = (p) => {
        for (const who of audience(byId.get(p))) open.delete(who);
      };
      q.preQuestSingle.filter((p) => kept.has(p)).forEach(cover);
      const solo = [...q.preQuestSingle].sort(
        (a, b) => Number(Boolean(byId.get(a)?.group)) - Number(Boolean(byId.get(b)?.group)),
      );
      for (const p of solo) {
        if (kept.has(p) || !reach(p) || !audience(byId.get(p)).some((who) => open.has(who)))
          continue;
        keep(p);
        cover(p);
      }
      if (!q.preQuestSingle.some((p) => kept.has(p))) keep(solo.find(reach));
    };
    const isAbility = (q) => q.classes && facts.quests.get(q.id)?.ability && reach(q.id);
    for (const q of fits) if (isAbility(q) || facts.quests.get(q.id)?.mount) keep(q.id);
    const forAbility = new Set();
    const chainOf = new Map();
    const opening = new Map();
    const markAbility = (id, chain) => {
      if (chain.has(id)) return;
      chain.add(id);
      forAbility.add(id);
      for (const p of prerequisites(byId.get(id) ?? {})) if (kept.has(p)) markAbility(p, chain);
    };
    for (const q of fits) {
      if (!isAbility(q)) continue;
      const chain = new Set();
      markAbility(q.id, chain);
      opening.set(q.id, chain);
      const classQuests = [...chain].filter((id) => byId.get(id)?.classes);
      for (const id of chain)
        chainOf.set(id, new Set([...(chainOf.get(id) ?? []), ...classQuests]));
    }
    const abilityQuests = fits.filter(isAbility);
    const teachesOf = (q) => facts.quests.get(q.id).teaches ?? [];
    const soleQuests = new Set();
    for (const q of abilityQuests) {
      const who = new Set(audience(q));
      const chain = [...chainOf.get(q.id)].map((id) => byId.get(id));
      if (new Set(chain.flatMap(audience).map((w) => w.split(':')[0])).size !== 1) continue;
      if (
        new Set(
          chain.flatMap((c) => [...(c.starts ?? []), ...(c.ends ?? [])]).map((p) => p.uiMapId),
        ).size !== 1
      )
        continue;
      const elsewhere = abilityQuests.some(
        (o) =>
          o.id !== q.id &&
          teachesOf(o).some((t) => teachesOf(q).includes(t)) &&
          audience(o).some((w) => who.has(w)),
      );
      if (teachesOf(q).length && !elsewhere) for (const id of chainOf.get(q.id)) soleQuests.add(id);
    }
    const teachers = outcomes
      .map((o) => o.quest)
      .filter(
        (q) => facts.quests.get(q.id)?.teaches && questFilter(q, faction) !== null && !otherSide(q),
      );
    const lessonsOf = (c) => {
      const who = new Set(audience(c));
      const shared = (q) => audience(q).some((w) => who.has(w));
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
    const insideOnly = new Map();
    const hard = (id) => {
      if (!insideOnly.has(id)) {
        insideOnly.set(id, false);
        const q = byId.get(id);
        const single = q?.preQuestSingle ?? [];
        insideOnly.set(
          id,
          Boolean(q) &&
            (['raid', 'dungeon', 'unplaced'].includes(q.group) ||
              (q.preQuestGroup ?? []).some(hard) ||
              (single.length > 0 && single.every(hard))),
        );
      }
      return insideOnly.get(id);
    };
    const soloChain = new Set();
    const groupChain = new Set();
    const members = (id, into) => {
      if (into.has(id)) return into;
      into.add(id);
      for (const p of prerequisites(byId.get(id) ?? {})) if (kept.has(p)) members(p, into);
      return into;
    };
    for (const q of fits) {
      if (!(isAbility(q) || facts.quests.get(q.id)?.mount)) continue;
      const chain = members(q.id, new Set());
      for (const id of chain)
        if (!hard(q.id) && !hard(id)) soloChain.add(id);
        else if (hard(q.id)) groupChain.add(id);
    }
    const groupOnly = new Map();
    const needsGroup = (id) => {
      if (!groupOnly.has(id)) {
        groupOnly.set(id, false);
        const q = byId.get(id);
        const single = q?.preQuestSingle ?? [];
        groupOnly.set(
          id,
          Boolean(q) &&
            !soloChain.has(id) &&
            (Boolean(q.group) ||
              groupChain.has(id) ||
              (q.preQuestGroup ?? []).some(needsGroup) ||
              (single.length > 0 && single.every(needsGroup))),
        );
      }
      return groupOnly.get(id);
    };
    const group = new Set(fits.filter((q) => needsGroup(q.id)).map((q) => q.id));
    const levelOf = (q) => (q.level > 0 ? q.level : q.requiredLevel);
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
    const zonesOf = (band) => {
      const inBand = fits.filter((q) => bandOf(q) === band && homes.has(q.id));
      const researched = bandZones(band);
      const lead = continentOf(researched[0]?.[1]);
      const countHomes = (list) => {
        const counts = new Map();
        for (const q of list) counts.set(homes.get(q.id), (counts.get(homes.get(q.id)) ?? 0) + 1);
        return counts;
      };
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
    const startOf = (quests, uiMapId) => {
      const first = [...quests].sort((a, b) => a.level - b.level || a.id - b.id)[0];
      return [
        ...first.starts,
        ...(first.objectives ?? []).flatMap((o) => o.points ?? []),
        ...first.ends,
      ].find((p) => p.uiMapId === uiMapId);
    };
    const left = new Set();
    const far = new Set();
    const valued = bands.filter((b) => b.from <= VALUED_TO || b.from >= VALUED_FROM);
    for (const q of fits) if (group.has(q.id) && !reach(q.id)) left.add(q.id);
    if (model && frames) {
      const opens = new Map();
      for (const q of fits)
        if (!group.has(q.id))
          for (const p of prerequisites(q)) opens.set(p, [...(opens.get(p) ?? []), q.id]);
      let worthOf = () => 0;
      for (let size = -1; size !== left.size; ) {
        size = left.size;
        const cost = new Map();
        for (const band of valued) {
          for (const [, uiMapId, all] of zonesOf(band)) {
            const quests = all.filter((q) => !left.has(q.id) && !group.has(q.id));
            if (!quests.length) continue;
            const tasks = orderTasks(quests, startOf(quests, uiMapId), uiMapId, continentOf);
            for (const [id, xpCost] of grindCost(tasks, { frames, model, levelOf, band }))
              cost.set(id, xpCost);
          }
        }
        const worth = new Map();
        worthOf = (id) => {
          if (!worth.has(id)) {
            worth.set(id, 0);
            const opened = (opens.get(id) ?? [])
              .filter((f) => !left.has(f))
              .reduce((n, f) => n + Math.max(0, worthOf(f)), 0);
            worth.set(id, experience(id) - (cost.get(id) ?? 0) + opened);
          }
          return worth.get(id);
        };
        const thin = [...cost.keys()].filter(
          (id) => !kept.has(id) && (worthOf(id) < 0 || !reach(id)),
        );
        for (const id of thin) left.add(id);
      }
      for (const band of bands.filter((b) => b.from <= TRIPS_TO)) {
        const researched = new Set(bandZones(band).map(([, id]) => id));
        for (const [, uiMapId, all] of zonesOf(band)) {
          const quests = all.filter((q) => !left.has(q.id) && !group.has(q.id));
          const shared = quests.filter((q) => !(kept.has(q.id) && q.classes));
          if (!shared.length || researched.has(uiMapId)) continue;
          const tasks = orderTasks(shared, startOf(shared, uiMapId), uiMapId, continentOf);
          const here = new Set(quests.map((q) => q.id));
          const opened = quests.flatMap((q) =>
            (opens.get(q.id) ?? []).filter((f) => !here.has(f) && !left.has(f) && !kept.has(f)),
          );
          const pays =
            shared.reduce((n, q) => n + experience(q.id), 0) +
            opened.reduce((n, f) => n + Math.max(0, worthOf(f)), 0);
          const foreign = theirs.has(uiMapId) && !quests.some((q) => sideOf(q) === letter);
          if (!foreign && pays >= tripCost(tasks, { frames, model, level: band.from })) continue;
          quests
            .filter((q) => !kept.has(q.id))
            .forEach((q) => {
              left.add(q.id);
              far.add(q.id);
            });
        }
      }
      const opensFor = (q) => q.preQuestSingle.some((p) => !left.has(p) && reach(p));
      const pending = () =>
        fits.filter(
          (q) =>
            !left.has(q.id) &&
            !kept.has(q.id) &&
            ((q.preQuestGroup ?? []).some((p) => left.has(p)) ||
              (q.preQuestSingle?.length > 0 &&
                q.preQuestSingle.some((p) => left.has(p)) &&
                !opensFor(q))),
        );
      for (let open = pending(); open.length; open = pending()) {
        for (const q of open) left.add(q.id);
      }
    }
    const guides = [];
    const placed = new Set();
    let previous = null;
    let pendingFrom = null;
    for (const band of bands) {
      const bandGuides = [];
      for (const [zone, uiMapId, quests] of zonesOf(band)) {
        const here = quests.filter((q) => !placed.has(q.id) && !left.has(q.id));
        if (!here.length) continue;
        for (const q of here) placed.add(q.id);
        const solo = here.filter((q) => !group.has(q.id));
        const party = here.filter((q) => group.has(q.id));
        const tasks = solo.length
          ? orderTasks(solo, startOf(solo, uiMapId), uiMapId, continentOf)
          : [];
        const last = tasks.findLast((t) => t.point)?.point;
        if (party.length)
          tasks.push(...orderTasks(party, last ?? startOf(party, uiMapId), uiMapId, continentOf));
        const steps = tasks.map((t) =>
          toStep(t, questFilter(t.task.quest, faction), xp, {
            factions: facts.factions,
            reputation: facts.reputation[faction],
            group: group.has(t.task.quest.id),
            quests: facts.quests,
            rewards: facts.rewards,
          }),
        );
        bandGuides.push({
          name: '',
          faction,
          from: pendingFrom ?? band.from,
          to: band.to,
          zone,
          uiMapId,
          source: `Tauracle_Data;leveling-zones ${band.source ?? ''}`.trim(),
          steps,
        });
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
    for (const g of guides) {
      for (const step of g.steps) {
        if (facts.quests.get(questOf(step))?.mount) step.mount = true;
        if (!forAbility.has(questOf(step))) continue;
        step.ability = true;
        step.chain = [...chainOf.get(questOf(step))].sort((a, b) => a - b);
        if (soleQuests.has(questOf(step)) && !group.has(questOf(step))) step.sole = true;
        const c = byId.get(questOf(step));
        const lists = step.elements[0].kind === 'accept' && c.classes ? lessonsOf(c) : null;
        if (lists) step.guards.push({ kind: 'lesson', taught: lists });
      }
    }
    const faults = questOrderFaults(guides);
    if (faults.length)
      throw new Error(
        `${faction} aggregate puts ${faults.length} quest steps before the step their quest needs first: ${faults
          .slice(0, 5)
          .map(
            (f) =>
              `${f.questId} ${f.element} at ${f.guide}#${f.step} before its ${f.after.element} at ${f.after.guide}#${f.after.step}`,
          )
          .join('; ')}`,
      );
    const offband = fits.filter((q) => !placed.has(q.id) && !left.has(q.id)).length;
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
          `${id} ${excludedWhy.get(id) ?? (anyQuest.has(id) ? 'not for this faction' : 'not in the quest data')}`,
        ];
      return prerequisites(byId.get(id))
        .filter((p) => !reach(p))
        .flatMap((p) => blockers(p, seen));
    };
    const unreachableAbility = outcomes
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
          : [`${q.id} ${excludedWhy.get(q.id) ?? 'not routed'}`],
      }));
    factions[faction] = guides.filter((g) => g.steps.length);
    report[faction] = {
      ...own,
      otherFaction: usable.filter((q) => questFilter(q, faction) !== null && otherSide(q)).length,
      carried,
      bands: bands.length,
      maxLevel: Math.max(...bands.map((b) => b.to)),
      guides: guides.length,
      quests: placed.size,
      group: [...group].filter((id) => placed.has(id)).length,
      steps: guides.reduce((n, g) => n + g.steps.length, 0),
      offband,
      belowGrind: left.size - far.size,
      farZone: far.size,
      left: [...left]
        .sort((a, b) => a - b)
        .map((id) => ({
          id,
          name: byId.get(id)?.name,
          level: levelOf(byId.get(id)),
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
    };
  }
  report.unresolvedZones = [...unresolved].sort();
  return { factions, asOf: leveling.asOf, sources: leveling.sources, report };
}

/** The folder of one faction's QuestieDB rows in a data/quests folder: data/quests/<faction>/<uiMapId>.json. */
export const questDataDir = (dir, faction) => join(dir, faction);

/**
 * data/quests rows (tools/questie.mjs) of `faction`, or of every faction in FACTIONS order when none is named; a folder
 * with no faction folders is one faction-less set and is read as it is. [] when the folder is missing or empty.
 */
export function readQuestData(dir, faction) {
  if (!existsSync(dir)) return [];
  const read = (d) =>
    readdirSync(d)
      .filter((f) => f.endsWith('.json'))
      .sort()
      .map((f) => JSON.parse(readFileSync(join(d, f), 'utf8')));
  const folders = (faction ? [faction] : FACTIONS)
    .map((f) => questDataDir(dir, f))
    .filter((d) => existsSync(d));
  return folders.length ? folders.flatMap(read) : read(dir);
}

/** QuestXP.db as questId -> [level, xp]: QuestieDB's xpDB-classic.lua, then xpDB-traces.lua over it (its TOC order). */
export async function readQuestXp(dir) {
  const files = ['xpDB-classic.lua', 'xpDB-traces.lua']
    .map((f) => join(dir, f))
    .filter((f) => existsSync(f));
  const source = [
    '__qxp = {}',
    'QuestieLoader = { ImportModule = function() return __qxp end }',
    ...files.map((f) => `do\n${readFileSync(f, 'utf8')}\nend`),
  ].join('\n');
  const { __qxp } = await readGlobals(source, ['__qxp']);
  return new Map(Object.entries(__qxp.db ?? {}).map(([id, v]) => [Number(id), v]));
}

/** Lua source for Generated/Aggregate.lua: ns.GeneratedAggregate = { asOf, sources, factions }. */
export function renderAggregateLua({ factions, asOf, sources }) {
  return [
    '-- Generated by tools/route.mjs --aggregate from Tauracle_Data quest data and data/research/leveling-zones.json. Do not edit; rerun the tool.',
    'local _, ns = ...',
    `ns.GeneratedAggregate = ${lua({ asOf, sources, factions })}`,
    '',
  ].join('\n');
}

export async function readArrowQuestData(
  dataAddon,
  faction,
  tauracleDir = join(dataAddon, '..', 'Tauracle'),
) {
  const { tauracleDataRows } = await import('./questie.mjs');
  return tauracleDataRows({ dataAddon, faction, tauracleDir });
}

/**
 * What the aggregate weighs a quest's time with, read from the addon (`tauracleDir`) and the yardstick: `grind` =
 * level -> experience an hour grinding even normal mobs (Fill.MobXp over Fill.KillSeconds), `walkSpeed` (yards a
 * second, Route.WALK_SPEED), `entrySeconds` (reaching another zone, RoutePort.REALIGN_FAR), and the yardstick MODEL's
 * `talkSeconds` and `crossingSeconds`.
 */
export async function aggregateModel(tauracleDir = join(addonRoot, 'Tauracle')) {
  const lua = await createEngine();
  try {
    await lua.doString(`local stub
stub = setmetatable({}, { __index = function() return stub end, __call = function() return stub end })
__ns = setmetatable({ Facade = { Register = function(self, name, t) self[name] = t end } }, { __index = function() return stub end })`);
    for (const f of ['Fill.lua', 'Port.lua', 'Service.lua']) {
      lua.global.set('__src', readFileSync(join(tauracleDir, 'Features', 'Route', f), 'utf8'));
      await lua.doString(
        `assert(load(__src, ${JSON.stringify(`@Features/Route/${f}`)}))(nil, __ns); __src = nil`,
      );
    }
    await lua.doString(`local F = __ns.RouteFill
__model = { grind = {}, walkSpeed = __ns.Facade.Route.WALK_SPEED, entrySeconds = __ns.RoutePort.REALIGN_FAR }
for level = 1, 60 do __model.grind[level] = F.MobXp(level, level, "normal") * 3600 / F.KillSeconds(level, level) end`);
    const m = await globalAsJson(lua, '__model');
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

export async function foreverWithReputation(store) {
  const forever = await readForeverFacts(store);
  let addons = null;
  try {
    addons = join(loadConfig().wowRoot, 'Interface', 'AddOns');
  } catch {
    addons = null;
  }
  if (!addons || !existsSync(join(addons, 'QuestieDB'))) {
    console.error(
      'no installed QuestieDB: quest reputation requirements are left off the aggregate route',
    );
    return forever;
  }
  for (const faction of FACTIONS)
    forever.reputation[faction] = await readQuestieReputation(addons, faction);
  for (const id of await laterPhaseQuests(join(addons, 'Questie'))) {
    if (!forever.quests.get(id)?.seen)
      forever.quests.set(id, { ...forever.quests.get(id), later: true });
  }
  return forever;
}

/** buildAggregate's inputs as `node tools/route.mjs --aggregate` reads them, without the worth model and map frames. */
export async function aggregateInputs({
  dataAddon = join(addonRoot, 'Tauracle_Data'),
  store = join(repoRoot, 'data', 'forever', 'store'),
} = {}) {
  const maps = {};
  for (const faction of FACTIONS) maps[faction] = await readArrowQuestData(dataAddon, faction);
  const questie = join(addonRoot, 'Tauracle_QuestieDB', 'support', 'Forever');
  return {
    maps,
    leveling: JSON.parse(
      readFileSync(join(repoRoot, 'data', 'research', 'leveling-zones.json'), 'utf8'),
    ),
    zones: zoneIds(readFileSync(join(questie, 'Zones', 'areaIdToUiMapId.lua'), 'utf8')),
    areas: areaIds(readFileSync(join(questie, 'Zones', 'areaIdToUiMapId.lua'), 'utf8')),
    xp: await readQuestXp(join(questie, 'QuestXP')),
    forever: await foreverWithReputation(store),
  };
}

async function aggregateMain({ dataAddon, out, listUnroutable, listLeft, store }) {
  const inputs = await aggregateInputs({ dataAddon, store });
  const { maps } = inputs;
  const built = buildAggregate({
    ...inputs,
    model: await aggregateModel(),
    frames: clientFrames(),
  });
  const r = built.report;
  for (const faction of Object.keys(built.factions)) {
    const text = renderAggregateLua({
      factions: { [faction]: built.factions[faction] },
      asOf: built.asOf,
      sources: built.sources,
    });
    writeFactionData(out, faction, 'Aggregate.lua', text);
    const f = r[faction];
    if (listLeft) {
      for (const q of f.left)
        console.log(
          `left faction=${faction} quest=${q.id} level=${q.level} why=${q.far ? 'farZone' : 'belowGrind'} name="${q.name}"`,
        );
      for (const o of f.orphans)
        console.log(`orphan faction=${faction} quest=${o.questId} needs=${o.needs.join(',')}`);
    }
    for (const c of f.itemCycles)
      console.log(`item-cycle faction=${faction} quest=${c.questId} reward=${c.reward}`);
    for (const q of f.unreachableAbility)
      console.log(
        `unreachable-ability faction=${faction} quest=${q.id} name="${q.name}" blocked=${q.blocked.join('; ') || 'none'}`,
      );
    console.log(
      `faction=${faction} maps=${maps[faction].length} bands=${f.bands} maxLevel=${f.maxLevel} guides=${f.guides} quests=${f.quests} group=${f.group} steps=${f.steps} offband=${f.offband} belowGrind=${f.belowGrind} farZone=${f.farZone} orphans=${f.orphans.length} otherFaction=${f.otherFaction} carried=${f.carried} gaps=${f.gaps} addon=${factionAddon(faction)} bytes=${Buffer.byteLength(text)}`,
    );
  }
  const counts = (o) =>
    Object.entries(o)
      .map(([k, n]) => `${k}:${n}`)
      .join(',');
  console.log(`excluded=${counts(r.excluded)}`);
  console.log(`grouped=${counts(r.grouped) || 'none'}`);
  console.log(
    `unroutable=${r.unroutableQuests.length} by=${counts(r.unroutable) || 'none'} placed=${counts(r.placedObjectives) || 'none'}`,
  );
  if (listUnroutable)
    for (const q of r.unroutableQuests)
      console.log(`unroutable quest=${q.id} reason=${q.reason} name="${q.name}"`);
  if (r.unresolvedZones.length) console.error(`unresolved zones: ${r.unresolvedZones.join(', ')}`);
}

const { values: cli } = import.meta.main
  ? parseArgs({
      options: {
        aggregate: { type: 'boolean' },
        'data-addon': { type: 'string' },
        out: { type: 'string' },
        unroutable: { type: 'boolean' },
        left: { type: 'boolean' },
        store: { type: 'string' },
      },
    })
  : { values: {} };

if (import.meta.main && cli.aggregate) {
  aggregateMain({
    dataAddon: cli['data-addon'] ?? join(addonRoot, 'Tauracle_Data'),
    out: cli.out ?? addonRoot,
    listUnroutable: cli.unroutable,
    listLeft: cli.left,
    store: cli.store ?? join(repoRoot, 'data', 'forever', 'store'),
  }).catch((error) => {
    console.error(error.code === 'NO_DATA' ? error.message : error);
    process.exitCode = 1;
  });
} else if (import.meta.main) {
  const addons = join(loadConfig().wowRoot, 'Interface', 'AddOns');
  const compiled = compileInstalled(
    addons,
    readQuestData(cli.data ?? join(repoRoot, 'data', 'quests')),
  );
  const r = compiled.report;
  const steps = compiled.guides.reduce((n, g) => n + g.steps.length, 0);
  for (const g of compiled.guides.filter((x) => x.extra))
    console.log(
      `guide="${g.name}" faction=${g.faction} steps=${g.steps.length} dropped=${g.dropped}`,
    );
  for (const [faction, f] of Object.entries(factionSummary(compiled.guides)))
    console.log(
      `faction=${faction} guides=${f.guides} maxLevel=${f.maxLevel} dropped=${f.dropped}`,
    );
  for (const faction of FACTIONS) {
    const text = renderRouteLua({
      guides: guidesFor(compiled.guides, faction),
      report: compiled.report,
    });
    writeFactionData(addonRoot, faction, 'Route.lua', text);
    console.log(
      `faction=${faction} addon=${factionAddon(faction)} file=Route.lua bytes=${Buffer.byteLength(text)}`,
    );
  }
  console.log(
    `listed=${r.listed} skipped=${r.skipped} parsed=${r.parsed} extra=${r.extra} dropped=${r.dropped} guides=${compiled.guides.length} steps=${steps} world=${r.world} zone=${r.zone} unresolved=${r.unresolved} unknown=${Object.keys(r.unknown).length} version=${r.version} hash=${r.hash}`,
  );
  console.log(
    `notLeveling=${
      Object.entries(r.notLeveling)
        .map(([k, n]) => `${k}:${n}`)
        .join(',') || 'none'
    }`,
  );
  console.log(
    `ignored=${Object.entries(r.ignored)
      .map(([k, n]) => `${k}:${n}`)
      .join(',')}`,
  );
  if (r.unresolved) console.error(`unresolved zones: ${JSON.stringify(r.unresolvedZones)}`);
  if (Object.keys(r.unknown).length || r.unresolved) {
    console.error(`unknown directives: ${JSON.stringify(r.unknown)}`);
    process.exitCode = 1;
  }
}
