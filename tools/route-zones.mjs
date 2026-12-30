import { join } from "node:path";

export const CONTINENTS = { Kalimdor: 1414, "Eastern Kingdoms": 1415 };

export const FACTIONS = ["Horde", "Alliance"];

export const questDataDir = (dir, faction) => join(dir, faction);

export function zoneIds(source) {
  const ids = new Map(Object.entries(CONTINENTS));
  for (const m of source.matchAll(/^\s*\[\d+\]\s*=\s*(\d+),\s*--\s*([^\r\n]+?)\s*$/gm)) {
    if (!m[2].includes("->") && Number(m[1]) !== 0 && !ids.has(m[2])) ids.set(m[2], Number(m[1]));
  }
  return ids;
}
