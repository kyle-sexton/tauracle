import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";

import { repoRoot } from "../../config.mjs";
import { readNextStep } from "../../nextstep.mjs";
import { byCodeUnit } from "../../order.mjs";
import { extraRecords } from "./lib.mjs";

export const SOURCE = "nextstep";

export const nextStepDir = (addonsDir, repo = repoRoot) =>
  [
    join(addonsDir, "QuestRoute"),
    join(repo, ".work", "tauracle", "nextstep", "download", "extracted", "QuestRoute"),
  ].find((d) => existsSync(join(d, "Learned.lua"))) ?? null;

export function questRecords(spots, notes = {}) {
  const { at: fieldsOf, records } = extraRecords();
  const extraOf = (key) => {
    const m = /^(\d+):o(\d+)$/.exec(key);
    if (!m) return null;
    return { extra: fieldsOf(Number(m[1])).extra, objective: Number(m[2]) };
  };
  for (const [key, s] of Object.entries(spots ?? {})) {
    const at = extraOf(key);
    if (at) {
      at.extra.learnedSpots ??= [];
      at.extra.learnedSpots.push({
        objective: at.objective,
        x: s.x,
        y: s.y,
        inst: s.inst,
        zone: s.zone,
        sub: s.sub,
      });
    }
  }
  for (const [key, text] of Object.entries(notes ?? {})) {
    const at = extraOf(key);
    if (at && typeof text === "string") {
      at.extra.notes ??= [];
      at.extra.notes.push({ objective: at.objective, text });
    }
  }
  const out = records();
  for (const r of out)
    for (const list of Object.values(r.fields.extra))
      list.sort((a, b) => a.objective - b.objective);
  return out;
}

export function areaIdsByName(areaToUiMap, dungeons = "") {
  const byName = new Map();
  const add = (id, name) => {
    const list = byName.get(name) ?? byName.set(name, []).get(name);
    if (!list.includes(Number(id))) list.push(Number(id));
  };
  for (const m of areaToUiMap.matchAll(
    /^\s*\[(\d+)\]\s*=\s*\d+,\s*--\s*(.+?)(?:\s*->[^\r\n]*)?\s*$/gm,
  ))
    add(m[1], m[2]);
  for (const m of dungeons.matchAll(/^\s*\[(\d+)\]\s*=\s*\{"([^"]+)"/gm)) add(m[1], m[2]);
  return byName;
}

export function zoneRecords({ entrances = {}, ports = [], crossings = [] }, areaIds) {
  const { at, records } = extraRecords();
  const unresolved = [];
  for (const [name, points] of Object.entries(entrances)) {
    const ids = areaIds.get(name);
    if (!ids?.length) {
      unresolved.push(name);
      continue;
    }
    for (const id of ids) {
      const target = at(id).extra;
      target.entrances ??= [];
      target.entrances.push(...points.map((p) => ({ x: p.x, y: p.y, inst: p.inst })));
    }
  }
  for (const p of ports) {
    if (!Number.isInteger(p.zone)) continue;
    const dockZone = at(p.zone).extra;
    dockZone.docks ??= [];
    dockZone.docks.push({
      name: p.name,
      kind: p.kind,
      faction: p.faction,
      to: p.to,
      npcs: p.npc ?? undefined,
      x: p.x,
      y: p.y,
    });
  }
  for (const c of crossings) {
    if (!Number.isInteger(c.zone)) continue;
    const crossZone = at(c.zone).extra;
    crossZone.crossings ??= [];
    crossZone.crossings.push({ from: c.a, to: c.b, x: c.x, y: c.y });
  }
  return { records: records(), unresolved: unresolved.sort(byCodeUnit) };
}

export async function extract(addonsDir, { repo = repoRoot } = {}) {
  const dir = nextStepDir(addonsDir, repo);
  if (!dir) return { build: null, byType: {} };
  const seed = await readNextStep(dir);
  const zones = join(addonsDir, "QuestieDB", "support", "Forever", "Zones");
  const read = (file) =>
    existsSync(join(zones, file)) ? readFileSync(join(zones, file), "utf8") : "";
  const areaIds = areaIdsByName(read("areaIdToUiMapId.lua"), read("dungeons.lua"));
  return {
    build: seed.version,
    byType: {
      quest: questRecords(seed.spots, seed.notes),
      zone: zoneRecords(seed, areaIds).records,
    },
  };
}
