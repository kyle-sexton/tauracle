import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";

import { alike } from "../flights.mjs";
import { taxiNodes, tocMetadata } from "./lib.mjs";

export const SOURCE = "leatrix";

const CONTINENT = /^\s*\[(\d+)\]\s*=\s*\{/;
const ROUTE = /^\s*\["([\d.:]+)"\]\s*=\s*(\d+(?:\.\d+)?),\s*--\s*(.+?)\s*$/;

const pathOf = (ids) => ids.join(">");

/**
 * The route a flight takes of those listed for it, best known first, or null when nothing settles it. The first stands
 * unless a listed flight that takes another of them and goes on (`goingOn`: path -> the least seconds of those) is
 * quicker, which makes the first a detour; a first slower than another, with no flight going on along it, is not settled.
 */
function usualRoute(routes, goingOn) {
  const [first] = routes;
  const onward = (r) => goingOn.get(pathOf(r.ids)) ?? Number.POSITIVE_INFINITY;
  const quicker = routes
    .filter((r) => onward(r) < first.seconds)
    .sort((a, b) => a.seconds - b.seconds);
  if (quicker.length) return quicker[0];
  const least = Math.min(...routes.map((r) => r.seconds));
  return alike(first.seconds, least) || onward(first) < Number.POSITIVE_INFINITY ? first : null;
}

/**
 * One side's flight file as rows { from, to, seconds, via }: each route is keyed by its stops' places on the taxi map
 * and names them in its comment, start first. `nodeOf(uiMapId, name)` is a stop's taxi node id. A flight with several
 * routes keeps its usualRoute, or is left out; a route with a stop nodeOf does not know is in `skipped`.
 */
export function flightRoutes(text, nodeOf) {
  const flights = new Map();
  const goingOn = new Map();
  const skipped = [];
  let uiMapId = null;
  for (const line of text.split(/\r?\n/)) {
    const continent = CONTINENT.exec(line);
    if (continent) uiMapId = Number(continent[1]);
    const route = ROUTE.exec(line);
    if (!route) continue;
    const names = route[3]
      .replace(/\(.*$/, "")
      .split(",")
      .map((s) => s.trim())
      .filter((n, i, all) => n && n !== all[i - 1]);
    const ids = names.map((n) => nodeOf(uiMapId, n));
    if (
      ids.length < 2 ||
      ids.length * 2 > route[1].split(":").length ||
      ids.some((id) => id === null)
    ) {
      skipped.push(route[3]);
      continue;
    }
    const key = `${ids[0]}>${ids.at(-1)}`;
    const seconds = Number(route[2]);
    (flights.get(key) ?? flights.set(key, []).get(key)).push({ ids, seconds });
    for (let n = 2; n < ids.length; n += 1) {
      const path = pathOf(ids.slice(0, n));
      goingOn.set(path, Math.min(seconds, goingOn.get(path) ?? Number.POSITIVE_INFINITY));
    }
  }
  const rows = [...flights.values()].map((routes) => usualRoute(routes, goingOn)).filter(Boolean);
  return {
    rows: rows.map(({ ids, seconds }) => ({
      from: ids[0],
      to: ids.at(-1),
      seconds,
      via: ids.slice(1, -1),
    })),
    skipped,
  };
}

/** Both sides' rows ({ <H | A>: rows }) as taxi records: extra.flightSeconds { <side>: { <toNodeId>: seconds } }. */
export function taxiRecords(bySide) {
  const byId = new Map();
  for (const [side, rows] of Object.entries(bySide)) {
    for (const { from, to, seconds } of rows) {
      const r =
        byId.get(from) ??
        byId.set(from, { id: from, fields: { extra: { flightSeconds: {} } } }).get(from);
      r.fields.extra.flightSeconds[side] ??= {};
      r.fields.extra.flightSeconds[side][to] = seconds;
    }
  }
  return [...byId.values()];
}

/** { build, byType } for the source addon's flight times under the AddOns folder; `out`: the collected sources, for the client's taxi nodes. */
export async function extract(addonsDir, { out } = {}) {
  const root = join(addonsDir, "Leatrix_Plus");
  const files = {
    H: join(root, "Leatrix_Plus_Flight_Horde.lua"),
    A: join(root, "Leatrix_Plus_Flight_Alliance.lua"),
  };
  if (!Object.values(files).every((f) => existsSync(f))) return { build: null, byType: {} };
  const nodes = taxiNodes(out);
  const bySide = Object.fromEntries(
    Object.entries(files).map(([side, file]) => [
      side,
      flightRoutes(readFileSync(file, "utf8"), nodes[side]).rows,
    ]),
  );
  if (!Object.values(bySide).every((rows) => rows.length))
    throw new Error(
      "Leatrix_Plus flight files hold no route this reads; update tools/forever/extract/leatrix.mjs",
    );
  const toc = join(root, "Leatrix_Plus.toc");
  return {
    build: existsSync(toc)
      ? (tocMetadata(readFileSync(toc, "utf8")).get("Version")?.trim() ?? null)
      : null,
    byType: { taxi: taxiRecords(bySide) },
  };
}
