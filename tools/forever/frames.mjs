import { readFileSync } from "node:fs";
import { join } from "node:path";

import { repoRoot } from "../config.mjs";
import { liveOptions } from "../web.mjs";
import { foreverRoot } from "./build.mjs";
import { placedBySources } from "./evidence.mjs";
import { loadUiMapFrames } from "./maps.mjs";

const ERA = JSON.parse(readFileSync(join(repoRoot, "data", "era-maps.json"), "utf8")).maps;
const UNMOVED_CORNER_PERCENT = 0.05;
const FRAME_RADIUS = 0.6;
const SHIFTED_RADIUS_PERCENT = 1.5;
const FEW_SPAWNS = 8;
const ANOTHER_CAMP_PERCENT = 10;
const ONE_DECIMAL_ROUNDING_PERCENT = 0.15;
const MAJORITY_FACTOR = 3;

export function redrawnMaps(frames, places = []) {
  const out = new Map();
  for (const [key, [inst, south, east, north, west]] of Object.entries(ERA)) {
    const id = Number(key);
    const from = frames?.toMap(id, { x: west, y: north, inst });
    const to = frames?.toMap(id, { x: east, y: south, inst });
    if (!from || !to) continue;
    const shift = [to.x - from.x, from.x * 100, to.y - from.y, from.y * 100];
    if (
      [from.x, from.y, to.x - 1, to.y - 1].some((d) => Math.abs(d) * 100 > UNMOVED_CORNER_PERCENT)
    )
      out.set(id, [...shift, []]);
  }
  for (const p of places) out.get(p.uiMapId)?.[4].push(p.x, p.y);
  return out;
}

export const installedFrames = (root = foreverRoot, { rawCacheRoot } = liveOptions()) =>
  loadUiMapFrames({ db2Dir: join(root, "out", "db2"), rawCacheRoot });

export function installedRedrawn(root = foreverRoot, options = undefined, placed = undefined) {
  const frames = installedFrames(root, options);
  return redrawnMaps(
    frames,
    frames ? (placed ?? placedBySources(join(root, "out"))).flatMap((r) => r.points) : [],
  );
}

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
    Number.POSITIVE_INFINITY,
    ...points.filter((q) => q.uiMapId === p.uiMapId).map((q) => Math.hypot(q.x - p.x, q.y - p.y)),
  );

const nearest = (points, clean) =>
  clean.reduce((a, b) => (distance(b, points) < distance(a, points) ? b : a));

const meets = ([, , , , spots = []], p) => {
  for (let i = 0; i < spots.length; i += 2)
    if (
      Math.abs(spots[i] - p.x) <= ONE_DECIMAL_ROUNDING_PERCENT &&
      Math.hypot(spots[i] - p.x, spots[i + 1] - p.y) <= ONE_DECIMAL_ROUNDING_PERCENT
    )
      return true;
  return false;
};

function frameOf(p, shifted, map, clean) {
  const here = distance(p, clean);
  const there = distance(shifted, clean);
  if (here <= FRAME_RADIUS) return "new";
  if (clean.length && Math.min(here, there) > ANOTHER_CAMP_PERCENT) return null;
  const met = meets(map, p);
  const spot = met === meets(map, shifted) ? null : met ? "new" : "old";
  const nearer =
    here <= ANOTHER_CAMP_PERCENT && here * 2 < there
      ? "new"
      : there <= ANOTHER_CAMP_PERCENT && there * 2 < here
        ? "old"
        : null;
  return spot && nearer && spot !== nearer ? null : (spot ?? nearer);
}

const mostly = (old, fresh) =>
  old >= MAJORITY_FACTOR * Math.max(1, fresh)
    ? "old"
    : fresh >= MAJORITY_FACTOR * Math.max(1, old)
      ? "new"
      : null;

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
    const whole = mostly(count("old"), count("new"));
    const stands = ({ p, frame }) =>
      frame === "new" || (!frame && whole === "new" && distance(p, clean) <= ANOTHER_CAMP_PERCENT);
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
      .map((r) => ((whole ?? r.frame) === "old" ? r.shifted : r.p));
  });
}

export const share = (percent) => Math.round(percent * 100) / 10000;
const mean = (list) => list.reduce((n, d) => n + d, 0) / list.length;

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
      if (Math.min(...shifted) <= SHIFTED_RADIUS_PERCENT && mean(shifted) < mean(away((p) => p)))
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
