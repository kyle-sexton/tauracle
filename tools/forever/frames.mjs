import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { repoRoot } from '../config.mjs';
import { liveOptions } from '../web.mjs';
import { loadUiMapFrames } from './maps.mjs';

const ERA = JSON.parse(readFileSync(join(repoRoot, 'data', 'era-maps.json'), 'utf8')).maps;
/** Map percent a corner may differ by and the map still be the same one. */
const SAME = 0.05;
/** Map percent within which two sources' points are one place. */
export const FRAME_RADIUS = 0.6;
/** Map percent within which a shifted point meets another source's: sources round and players stand beside the NPC. */
const SHIFTED_RADIUS = 1.5;
const FEW_SPAWNS = 8;
/** Map percent beyond which a point is another camp than the places it is compared with. */
const STRAY_RADIUS = 10;

/**
 * The zone maps whose box in the client (`frames`, ./maps.mjs) is not their Classic Era one (data/era-maps.json):
 * uiMapId -> [scaleX, offsetX, scaleY, offsetY], an old map percent to the new. Empty without frames.
 */
export function redrawnMaps(frames) {
  const out = new Map();
  for (const [key, [inst, south, east, north, west]] of Object.entries(ERA)) {
    const id = Number(key);
    const from = frames?.toMap(id, { x: west, y: north, inst });
    const to = frames?.toMap(id, { x: east, y: south, inst });
    if (!from || !to) continue;
    const shift = [to.x - from.x, from.x * 100, to.y - from.y, from.y * 100];
    if ([from.x, from.y, to.x - 1, to.y - 1].some((d) => Math.abs(d) * 100 > SAME)) out.set(id, shift);
  }
  return out;
}

/** redrawnMaps of the client tables tools/forever/db2.mjs last fetched under `root`. */
export const installedRedrawn = (root = join(repoRoot, 'data', 'forever')) => redrawnMaps(loadUiMapFrames({ db2Dir: join(root, 'out', 'db2'), rawCacheRoot: liveOptions().rawCacheRoot }));

const round2 = (v) => Math.round(v * 100) / 100;
const toForever = ([sx, ox, sy, oy], p) => ({ ...p, x: round2(p.x * sx + ox), y: round2(p.y * sy + oy) });

const distance = (p, points) => Math.min(Infinity, ...points.filter((q) => q.uiMapId === p.uiMapId).map((q) => Math.hypot(q.x - p.x, q.y - p.y)));

/**
 * One source's `points` (map percent) without those still on a zone's Classic Era map: shifted to the new map the point
 * meets a place `others` (points of sources on the new map) give, and as it stands it meets none. Of at most FEW_SPAWNS
 * points on a map, one that shifted meets another of its own goes too. A point nothing else backs either way stays, and
 * a map's points that would all go are shifted instead.
 */
export function withoutEraCopies(points, others, maps) {
  if (!points.some((p) => maps.has(p.uiMapId))) return points;
  const current = (p) => {
    const map = maps.get(p.uiMapId);
    if (!map) return true;
    const here = distance(p, others);
    if (here <= FRAME_RADIUS) return true;
    const shifted = toForever(map, p);
    const there = distance(shifted, others);
    if (there <= SHIFTED_RADIUS && there < here) return false;
    const own = points.filter((q) => q.uiMapId === p.uiMapId && q !== p);
    return own.length >= FEW_SPAWNS || distance(shifted, own) > FRAME_RADIUS;
  };
  const kept = new Set(points.filter(current));
  const held = new Set([...kept].map((p) => p.uiMapId));
  return points.filter((p) => kept.has(p) || !held.has(p.uiMapId)).map((p) => (kept.has(p) ? p : toForever(maps.get(p.uiMapId), p)));
}

/**
 * `points` without those on a redrawn map more than STRAY_RADIUS, as they stand and shifted, from every place `others`
 * give there, when they give FEW_SPAWNS or more: nothing tells on which map such a point was taken.
 */
export function withoutStrays(points, others, maps) {
  return points.filter((p) => {
    const map = maps.get(p.uiMapId);
    const there = map ? others.filter((q) => q.uiMapId === p.uiMapId) : [];
    return there.length < FEW_SPAWNS || distance(p, there) <= STRAY_RADIUS || distance(toForever(map, p), there) <= STRAY_RADIUS;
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
    const shift = ([x, y]) => { const p = toForever(map, { x: x * 100, y: y * 100 }); return [p.x, p.y].map(share); };
    const old = new Set();
    for (const [name, own] of Map.groupBy(rows, (r) => r.name)) {
      const spawns = (spawnsOf(name) ?? []).filter((s) => s.uiMapId === uiMapId);
      if (!spawns.length) continue;
      const away = (at) => own.map((r) => { const [x, y] = at([r.x, r.y]); return distance({ uiMapId, x: x * 100, y: y * 100 }, spawns); });
      const shifted = away(shift);
      if (Math.min(...shifted) <= SHIFTED_RADIUS && mean(shifted) < mean(away((p) => p))) old.add(name);
    }
    return rows.map((r) => {
      if (!old.has(r.name)) return r;
      const [x, y] = shift([r.x, r.y]);
      return { ...r, x, y, ...(r.path && { path: r.path.map(shift) }) };
    });
  };
  return Object.fromEntries(Object.entries(dangers).map(([faction, byMap]) => [faction, Object.fromEntries(Object.entries(byMap).map(([id, rows]) => [id, onMap(Number(id), rows)]))]));
}
