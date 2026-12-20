import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { repoRoot } from '../../config.mjs';
import { readNextStep } from '../../nextstep.mjs';

export const SOURCE = 'nextstep';

/** The QuestRoute folder: installed under the AddOns folder, else the download under .work/tauracle/nextstep/. */
export const nextStepDir = (addonsDir, repo = repoRoot) =>
  [
    join(addonsDir, 'QuestRoute'),
    join(repo, '.work', 'tauracle', 'nextstep', 'download', 'extracted', 'QuestRoute'),
  ].find((d) => existsSync(join(d, 'Learned.lua'))) ?? null;

/**
 * Next Step's learned objective spots ({ "<questId>:o<n>": { x, y, inst, zone?, sub? } } in world yards) and objective
 * notes ({ "<questId>:o<n>": text }) as quest records with extra.learnedSpots [{ objective, x, y, inst, zone?, sub? }]
 * and extra.notes [{ objective, text }], by objective.
 */
export function questRecords(spots, notes = {}) {
  const byId = new Map();
  const extraOf = (key) => {
    const m = /^(\d+):o(\d+)$/.exec(key);
    if (!m) return null;
    const id = Number(m[1]);
    if (!byId.has(id)) byId.set(id, { id, fields: { extra: {} } });
    return { extra: byId.get(id).fields.extra, objective: Number(m[2]) };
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
    if (at && typeof text === 'string') {
      at.extra.notes ??= [];
      at.extra.notes.push({ objective: at.objective, text });
    }
  }
  for (const r of byId.values())
    for (const list of Object.values(r.fields.extra))
      list.sort((a, b) => a.objective - b.objective);
  return [...byId.values()];
}

/**
 * Area name -> area ids from QuestieDB's zone tables: areaIdToUiMapId.lua names each row's area in a comment
 * (`[111] = 1436, -- Jangolode Mine -> Westfall`), dungeons.lua first in its row (`[718] = {"Wailing Caverns",...`).
 */
export function areaIdsByName(areaToUiMap, dungeons = '') {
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

/**
 * Next Step's cave entrances ({ <area name>: [{ x, y, inst }] } in world yards), docks ([{ faction, kind, name, npc?, to,
 * x, y, zone }]) and zone crossings ([{ a, b, x, y, zone }]), x and y of the last two in zone map percent on QuestieDB area
 * ids, as zone records by area id: extra.entrances [{ x, y, inst }], extra.docks [{ name, kind, faction, to, npcs?, x, y }],
 * extra.crossings [{ from, to, x, y }]. `areaIds` maps an entrance's name to its areas. Returns { records, unresolved }
 * (the entrance names no area has).
 */
export function zoneRecords({ entrances = {}, ports = [], crossings = [] }, areaIds) {
  const byId = new Map();
  const extra = (id) =>
    (byId.get(id) ?? byId.set(id, { id, fields: { extra: {} } }).get(id)).fields.extra;
  const unresolved = [];
  for (const [name, points] of Object.entries(entrances)) {
    const ids = areaIds.get(name);
    if (!ids?.length) {
      unresolved.push(name);
      continue;
    }
    for (const id of ids) {
      const target = extra(id);
      target.entrances ??= [];
      target.entrances.push(...points.map((p) => ({ x: p.x, y: p.y, inst: p.inst })));
    }
  }
  for (const p of ports) {
    if (!Number.isInteger(p.zone)) continue;
    const dockZone = extra(p.zone);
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
    const crossZone = extra(c.zone);
    crossZone.crossings ??= [];
    crossZone.crossings.push({ from: c.a, to: c.b, x: c.x, y: c.y });
  }
  return { records: [...byId.values()], unresolved: unresolved.sort() };
}

/** { build, byType } for Next Step (QuestRoute); no folder adds nothing. Cave names resolve through the installed QuestieDB's zone table. */
export async function extract(addonsDir, { repo = repoRoot } = {}) {
  const dir = nextStepDir(addonsDir, repo);
  if (!dir) return { build: null, byType: {} };
  const seed = await readNextStep(dir);
  const zones = join(addonsDir, 'QuestieDB', 'support', 'Forever', 'Zones');
  const read = (file) =>
    existsSync(join(zones, file)) ? readFileSync(join(zones, file), 'utf8') : '';
  const areaIds = areaIdsByName(read('areaIdToUiMapId.lua'), read('dungeons.lua'));
  return {
    build: seed.version,
    byType: {
      quest: questRecords(seed.spots, seed.notes),
      zone: zoneRecords(seed, areaIds).records,
    },
  };
}
