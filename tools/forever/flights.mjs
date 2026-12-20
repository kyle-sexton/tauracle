/** Yards a second a taxi flies: the median of the direct hops one source times and another measures (30.0-30.8 of 282). */
export const TAXI_SPEED = 30.3;
/** Seconds, or share of the flight, two times of one flight may differ by: takeoff and landing are timed by hand. */
const SAME_SECONDS = 5;
const SAME_SHARE = 0.03;

export const alike = (a, b) =>
  Math.abs(a - b) <= Math.max(SAME_SECONDS, SAME_SHARE * Math.max(a, b));
const put = (tree, side, to, seconds) => {
  tree[side] ??= {};
  tree[side][to] = seconds;
};

/** The share of the flown length past which a direct hop's time is wrong. */
const WRONG_SHARE = 0.1;

/**
 * One flight master's `extra.flightSeconds` ({ <H | A>: { <toNodeId>: seconds } }) flight by flight from the sources
 * that time them (`flat`: { <source>: flat fields }, `order` a comparator of source names, best first). Where two times
 * differ the one nearer the flown length (`extra.flownYards`, direct hops only) at TAXI_SPEED wins, else the better
 * source's. A source with a hop the length and another source prove wrong gives no flight alone from that master.
 * Returns null with no times, else { seconds, only: { <source>: { <side>: [toNodeId] } } the flights one source alone
 * times, differ: { <source>: { <side>: { <toNodeId>: seconds } } } those they disagree on or that are left out, from:
 * the sources }.
 */
export function mergeFlights(flat, order) {
  const from = Object.keys(flat)
    .filter((s) => flat[s]['extra.flightSeconds'])
    .sort(order);
  if (!from.length) return null;
  const yards = Object.values(flat).find((f) => f['extra.flownYards'])?.['extra.flownYards'] ?? {};
  const out = { seconds: {}, only: {}, differ: {}, from };
  for (const side of [
    ...new Set(from.flatMap((s) => Object.keys(flat[s]['extra.flightSeconds']))),
  ].sort()) {
    const at = (s, to) => flat[s]['extra.flightSeconds'][side]?.[to];
    const off = (s, to) => Math.abs(at(s, to) * TAXI_SPEED - yards[to]) / yards[to];
    const stops = [
      ...new Set(from.flatMap((s) => Object.keys(flat[s]['extra.flightSeconds'][side] ?? {}))),
    ].sort((a, b) => a - b);
    const wrong = new Set(
      from.filter((s) =>
        stops.some((to) => off(s, to) > WRONG_SHARE && from.some((o) => off(o, to) <= WRONG_SHARE)),
      ),
    );
    for (const to of stops) {
      const timing = from.filter((s) => at(s, to) > 0);
      if (!timing.length) continue;
      let best = timing[0];
      const lone = timing.length === 1;
      if (lone && wrong.has(best)) {
        out.differ[best] ??= {};
        put(out.differ[best], side, to, at(best, to));
        continue;
      }
      if (lone) {
        out.only[best] ??= {};
        out.only[best][side] ??= [];
        out.only[best][side].push(Number(to));
      } else if (!timing.every((s) => alike(at(s, to), at(best, to)))) {
        for (const s of timing) {
          out.differ[s] ??= {};
          put(out.differ[s], side, to, at(s, to));
        }
        if (yards[to] > 0) best = timing.reduce((a, b) => (off(b, to) < off(a, to) ? b : a));
      }
      put(out.seconds, side, to, at(best, to));
    }
  }
  return out;
}
