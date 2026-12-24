import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";

import { readGlobals } from "../../lua.mjs";
import { tocMetadata } from "./lib.mjs";

export const SOURCE = "ellesmere";

const FOLDER = "EllesmereUIForeverEssentials";
const LEGS = 10000;

/** Flown yards keyed from * 10000 + to, as taxi records: extra.flownYards { <toNodeId>: yards }. */
export function lengthRecords(routes) {
  const byId = new Map();
  for (const [key, yards] of Object.entries(routes)) {
    const from = Math.floor(Number(key) / LEGS);
    const r =
      byId.get(from) ??
      byId.set(from, { id: from, fields: { extra: { flownYards: {} } } }).get(from);
    r.fields.extra.flownYards[Number(key) % LEGS] = yards;
  }
  return [...byId.values()];
}

/**
 * A zone map's docks, roads out and dungeon doors, in map percent, as travel records by uiMapId: extra.transports
 * { x, y, kind, to (uiMapId), toArea }, extra.exits { x, y, to } and extra.entrances { x, y, instance, name? }.
 */
export function travelRecords(tables) {
  const byId = new Map();
  for (const [field, byMap] of Object.entries(tables)) {
    for (const [id, rows] of Object.entries(byMap)) {
      const r = byId.get(id) ?? byId.set(id, { id: Number(id), fields: { extra: {} } }).get(id);
      r.fields.extra[field] = rows;
    }
  }
  return [...byId.values()];
}

const NAMED = `local function named(byMap, keys)
  local out = {}
  for id, rows in pairs(byMap) do
    out["m" .. id] = {}
    for i, row in ipairs(rows) do
      local r = {}
      for n, key in pairs(keys) do r[key] = row[n] end
      out["m" .. id][i] = r
    end
  end
  return out
end`;
const byNumber = (table) =>
  Object.fromEntries(Object.entries(table).map(([id, v]) => [id.slice(1), v]));

/** { build, byType } for the source addon's flown lengths, docks, zone exits and dungeon doors; a missing addon adds nothing. */
export async function extract(addonsDir) {
  const root = join(addonsDir, FOLDER);
  const files = ["FlightTimerData", "MapTravelData"].map((n) => join(root, `${FOLDER}_${n}.lua`));
  if (!files.every((f) => existsSync(f))) return { build: null, byType: {} };
  const [lengths, travel] = files.map((f) => readFileSync(f, "utf8"));
  const { __lengths, __transports, __exits, __entrances } = await readGlobals(
    [
      "EllesmereUI, __module = { IS_FOREVER = true }, {}",
      `do local function chunk(...)\n${lengths}\nend chunk("", __module) end`,
      `do local function chunk(...)\n${travel}\nend chunk("", __module) end`,
      NAMED,
      "local d = __module.MapTravelData()",
      '__lengths = {} for key, yards in pairs(EllesmereUI._FlightTimerRoutes) do __lengths["r" .. key] = yards end',
      '__transports = named(d.transports, { "x", "y", "kind", "to", "toArea" })',
      '__exits = named(d.exits, { "x", "y", "to" })',
      '__entrances = named(d.instances, { "x", "y", "instance", [5] = "name" })',
    ].join("\n"),
    ["__lengths", "__transports", "__exits", "__entrances"],
  );
  const toc = join(root, `${FOLDER}_Camelot.toc`);
  return {
    build: existsSync(toc)
      ? (tocMetadata(readFileSync(toc, "utf8")).get("Version")?.trim() ?? null)
      : null,
    byType: {
      taxi: lengthRecords(byNumber(__lengths)),
      travel: travelRecords({
        transports: byNumber(__transports),
        exits: byNumber(__exits),
        entrances: byNumber(__entrances),
      }),
    },
  };
}
