import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { repoRoot } from '../config.mjs';
import { liveOptions } from '../web.mjs';
import { foreverRoot } from './build.mjs';
import { placedBySources } from './evidence.mjs';
import { loadUiMapFrames } from './maps.mjs';

const ERA = JSON.parse(readFileSync(join(repoRoot, 'data', 'era-maps.json'), 'utf8')).maps;
/** Map percent a corner may differ by and the map still be the same one. */
const SAME = 0.05;
/** Map percent within which two sources' points are one place. */
export const FRAME_RADIUS = 0.6;
/** Map percent within which a shifted path meets a spawn of its mob. */
const SHIFTED_RADIUS = 1.5;
const FEW_SPAWNS = 8;
/** Map percent beyond which a point is another camp than the places it is compared with. */
const STRAY_RADIUS = 10;
/** Map percent two notes of one spawn differ by when a page rounds to one decimal. */
const ROUNDED = 0.15;
/** How many times as many settled points on one map as on the other put all a thing's points on it. */
const MOSTLY = 3;

/**
 * The zone maps whose box in the client (`frames`, ./maps.mjs) is not their Classic Era one (data/era-maps.json):
 * uiMapId -> [scaleX, offsetX, scaleY, offsetY, spots], an old map percent to the new and the `places` ([{ uiMapId, x,
 * y }]) that sources on the new map give anything there, as [x1, y1, x2, y2, ...]. Empty without frames.
 */
export function redrawnMaps(frames, places = []) {
  const out = new Map();
  for (const [key, [inst, south, east, north, west]] of Object.entries(ERA)) {
    const id = Number(key);
    const from = frames?.toMap(id, { x: west, y: north, inst });
    const to = frames?.toMap(id, { x: east, y: south, inst });
    if (!from || !to) continue;
    const shift = [to.x - from.x, from.x * 100, to.y - from.y, from.y * 100];
    if ([from.x, from.y, to.x - 1, to.y - 1].some((d) => Math.abs(d) * 100 > SAME))
      out.set(id, [...shift, []]);
  }
  for (const p of places) out.get(p.uiMapId)?.[4].push(p.x, p.y);
  return out;
}

export const installedFrames = (root = foreverRoot, { rawCacheRoot } = liveOptions()) =>
  loadUiMapFrames({ db2Dir: join(root, 'out', 'db2'), rawCacheRoot });

/** redrawnMaps of the client tables tools/forever/db2.mjs last fetched and the sources' places under `root`. */
export function installedRedrawn(root = foreverRoot, options = undefined, placed = undefined) {
  const frames = installedFrames(root, options);
  return redrawnMaps(
    frames,
    frames ? (placed ?? placedBySources(join(root, 'out'))).flatMap((r) => r.points) : [],
  );
}

/** The yards across a zone map ({ width, height }) by those client tables, or null. */
export function installedSizes(root = foreverRoot, options = undefined) {
  const frames = installedFrames(root, options);
  return (uiMapId) => frames?.size(uiMapId) ?? null;
}

const round2 = (v) => Math.round(v * 100) / 100;
const toForever = ([sx, ox, sy, oy], p) => ({
  uiMapId: p.uiMapId,
  x: round2(p.x * sx + ox),
  y: round2(p.y * sy + oy),
});

const distance = (p, points) =>
  Math.min(
    Infinity,
    ...points.filter((q) => q.uiMapId === p.uiMapId).map((q) => Math.hypot(q.x - p.x, q.y - p.y)),
  );

/** The one of `clean` nearest any of `points`. */
const nearest = (points, clean) =>
  clean.reduce((a, b) => (distance(b, points) < distance(a, points) ? b : a));

/** Whether a clean place of anything on the map lies at `p`, as near as a page's one decimal tells. */
const meets = ([, , , , spots = []], p) => {
  for (let i = 0; i < spots.length; i += 2)
    if (
      Math.abs(spots[i] - p.x) <= ROUNDED &&
      Math.hypot(spots[i] - p.x, spots[i + 1] - p.y) <= ROUNDED
    )
      return true;
  return false;
};

/**
 * The map `p` was taken on, 'new' or 'old', or null when nothing settles it. One of the thing's own `clean` places at
 * the point settles it; else which reading lies clearly nearer them and which meets a spot of anything on the map,
 * unless the two disagree. A point far from all of them on either map is not settled by another thing's spot.
 */
function frameOf(p, shifted, map, clean) {
  const here = distance(p, clean);
  const there = distance(shifted, clean);
  if (here <= FRAME_RADIUS) return 'new';
  if (clean.length && Math.min(here, there) > STRAY_RADIUS) return null;
  const met = meets(map, p);
  const spot = met === meets(map, shifted) ? null : met ? 'new' : 'old';
  const nearer =
    here <= STRAY_RADIUS && here * 2 < there
      ? 'new'
      : there <= STRAY_RADIUS && there * 2 < here
        ? 'old'
        : null;
  return spot && nearer && spot !== nearer ? null : (spot ?? nearer);
}

/** The one map all a thing's points were taken on: the one at least MOSTLY times as many settled points are on. */
const mostly = (old, fresh) =>
  old >= MOSTLY * Math.max(1, fresh) ? 'old' : fresh >= MOSTLY * Math.max(1, old) ? 'new' : null;

/**
 * One source's `points` (map percent) with those still on a zone's Classic Era map put on the new one. `others` are the
 * places sources on the new map give the same thing: where it has some on the map, a point that is old or that nothing
 * settles (frameOf) gives way to the nearest of them, but one near them stands when most of the settled are on the new map. Where it has none, its points are read on the one map most of
 * them fit, else each for itself, an old one shifted; of a few, one that shifted meets another is its copy and goes.
 */
export function withoutEraCopies(points, others, maps) {
  return [...Map.groupBy(points, (p) => p.uiMapId)].flatMap(([uiMapId, own]) => {
    const map = maps.get(uiMapId);
    if (!map) return own;
    const clean = others.filter((q) => q.uiMapId === uiMapId);
    const read = own.map((p) => {
      const shifted = toForever(map, p);
      return { p, shifted, frame: frameOf(p, shifted, map, clean) };
    });
    const count = (frame) => read.filter((r) => r.frame === frame).length;
    const whole = mostly(count('old'), count('new'));
    const stands = ({ p, frame }) =>
      frame === 'new' || (!frame && whole === 'new' && distance(p, clean) <= STRAY_RADIUS);
    if (clean.length)
      return [
        ...new Set(
          read.map((r) =>
            stands(r) ? r.p : nearest(r.frame ? [r.shifted] : [r.p, r.shifted], clean),
          ),
        ),
      ];
    const copied = ({ p, shifted }) =>
      own.length <= FEW_SPAWNS &&
      distance(
        shifted,
        own.filter((q) => q !== p),
      ) <= FRAME_RADIUS;
    return read
      .filter((r) => !copied(r))
      .map((r) => ((whole ?? r.frame) === 'old' ? r.shifted : r.p));
  });
}

/** A map percent of at most two decimals as a 0-1 share of the map. */
export const share = (percent) => Math.round(percent * 100) / 10000;
const mean = (list) => list.reduce((n, d) => n + d, 0) / list.length;

/**
 * A danger list (tools/vendor.mjs readRXPDangers: faction -> uiMapId -> rows, 0-1 map units) with a mob's rows on a
 * redrawn zone put on the new map when shifted they lie nearer the mob's spawns there (`spawnsOf`: row name -> points
 * in map percent) than they do as given, and one meets a spawn. Rows of a mob without spawns on the map stay as given.
 */
export function dangersToForever(dangers, spawnsOf, maps) {
  const onMap = (uiMapId, rows) => {
    const map = maps.get(uiMapId);
    if (!map) return rows;
    const shift = ([x, y]) => {
      const p = toForever(map, { x: x * 100, y: y * 100 });
      return [p.x, p.y].map(share);
    };
    const old = new Set();
    for (const [name, own] of Map.groupBy(rows, (r) => r.name)) {
      const spawns = (spawnsOf(name) ?? []).filter((s) => s.uiMapId === uiMapId);
      if (!spawns.length) continue;
      const away = (at) =>
        own.map((r) => {
          const [x, y] = at([r.x, r.y]);
          return distance({ uiMapId, x: x * 100, y: y * 100 }, spawns);
        });
      const shifted = away(shift);
      if (Math.min(...shifted) <= SHIFTED_RADIUS && mean(shifted) < mean(away((p) => p)))
        old.add(name);
    }
    return rows.map((r) => {
      if (!old.has(r.name)) return r;
      const [x, y] = shift([r.x, r.y]);
      return { ...r, x, y, ...(r.path && { path: r.path.map(shift) }) };
    });
  };
  return Object.fromEntries(
    Object.entries(dangers).map(([faction, byMap]) => [
      faction,
      Object.fromEntries(Object.entries(byMap).map(([id, rows]) => [id, onMap(Number(id), rows)])),
    ]),
  );
}
