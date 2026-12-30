import { byCodeUnit } from "../order.mjs";

const MEDIAN_TAXI_YARDS_PER_SECOND = 30.3;
const SAME_SECONDS = 5;
const SAME_SHARE = 0.03;

export const alike = (a, b) =>
  Math.abs(a - b) <= Math.max(SAME_SECONDS, SAME_SHARE * Math.max(a, b));
const put = (tree, side, to, seconds) => {
  tree[side] ??= {};
  tree[side][to] = seconds;
};

const WRONG_SHARE = 0.1;

function recordDiffer(out, s, side, to, seconds) {
  out.differ[s] ??= {};
  put(out.differ[s], side, to, seconds);
}

function mergeStop({ out, side, to, timing, wrong, at, off, yards }) {
  let best = timing[0];
  const lone = timing.length === 1;
  if (lone && wrong.has(best)) {
    recordDiffer(out, best, side, to, at(best, to));
    return;
  }
  if (lone) {
    out.only[best] ??= {};
    out.only[best][side] ??= [];
    out.only[best][side].push(Number(to));
  } else if (!timing.every((s) => alike(at(s, to), at(best, to)))) {
    for (const s of timing) recordDiffer(out, s, side, to, at(s, to));
    if (yards[to] > 0) best = timing.reduce((a, b) => (off(b, to) < off(a, to) ? b : a));
  }
  put(out.seconds, side, to, at(best, to));
}

function mergeSide({ out, side, from, flat, yards }) {
  const at = (s, to) => flat[s]["extra.flightSeconds"][side]?.[to];
  const off = (s, to) => Math.abs(at(s, to) * MEDIAN_TAXI_YARDS_PER_SECOND - yards[to]) / yards[to];
  const stops = [
    ...new Set(from.flatMap((s) => Object.keys(flat[s]["extra.flightSeconds"][side] ?? {}))),
  ].sort((a, b) => a - b);
  const wrong = new Set(
    from.filter((s) =>
      stops.some((to) => off(s, to) > WRONG_SHARE && from.some((o) => off(o, to) <= WRONG_SHARE)),
    ),
  );
  for (const to of stops) {
    const timing = from.filter((s) => at(s, to) > 0);
    if (timing.length) mergeStop({ out, side, to, timing, wrong, at, off, yards });
  }
}

export function mergeFlights(flat, order) {
  const from = Object.keys(flat)
    .filter((s) => flat[s]["extra.flightSeconds"])
    .sort(order);
  if (!from.length) return null;
  const yards = Object.values(flat).find((f) => f["extra.flownYards"])?.["extra.flownYards"] ?? {};
  const out = { seconds: {}, only: {}, differ: {}, from };
  const sides = [...new Set(from.flatMap((s) => Object.keys(flat[s]["extra.flightSeconds"])))].sort(
    byCodeUnit,
  );
  for (const side of sides) mergeSide({ out, side, from, flat, yards });
  return out;
}
