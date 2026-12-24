import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";

import { readGlobals } from "../../lua.mjs";
import { byCodeUnit } from "../../order.mjs";
import { loadQuestieDB } from "../../questie.mjs";
import { compileRoutes, zoneIds } from "../../route.mjs";
import {
  readRXPDangers,
  readRXPStatWeights,
  readRXPTrainerList,
  tableLiteral,
} from "../../vendor.mjs";
import { extraRecords, luaList, spotOf, tocVersion } from "./lib.mjs";
import { CLASS_IDS } from "./whatstraining.mjs";

export const SOURCE = "rxp";

const FACTIONS = { Alliance: "A", Horde: "H" };

export function taxiRecords(fpdb) {
  const byId = new Map();
  for (const [faction, nodes] of Object.entries(fpdb ?? {})) {
    const side = FACTIONS[faction] ?? faction;
    for (const [id, node] of Object.entries(nodes ?? {})) {
      if (!/^\d+$/.test(id) || !node || typeof node !== "object") continue;
      const r = byId.get(Number(id)) ?? {
        id: Number(id),
        fields: { extra: { flightSeconds: {} } },
      };
      if (typeof node.name === "string" && !r.fields.name) r.fields.name = node.name;
      const times = Object.fromEntries(
        Object.entries(node).filter(([to, s]) => /^\d+$/.test(to) && typeof s === "number"),
      );
      if (Object.keys(times).length) r.fields.extra.flightSeconds[side] = times;
      byId.set(r.id, r);
    }
  }
  return [...byId.values()];
}

export function spellRecords(trainerList, emergencySpells) {
  const { at, records } = extraRecords();
  for (const [token, levels] of Object.entries(trainerList ?? {})) {
    for (const [level, list] of Object.entries(levels ?? {})) {
      for (const id of luaList(list)) {
        const f = at(id);
        if (!(f.level <= Number(level))) f.level = Number(level);
        f.extra.trainerClasses = [...new Set([...(f.extra.trainerClasses ?? []), token])].sort(
          byCodeUnit,
        );
      }
    }
  }
  for (const [who, spells] of Object.entries(emergencySpells ?? {})) {
    for (const [id, label] of Object.entries(spells ?? {})) {
      if (!/^\d+$/.test(id)) continue;
      const f = at(Number(id));
      f.extra.emergency = {
        label,
        for: [...new Set([...(f.extra.emergency?.for ?? []), who])].sort(byCodeUnit),
      };
    }
  }
  return records();
}

export const itemRecords = (emergencyItems) =>
  Object.entries(emergencyItems ?? {})
    .filter(([id]) => /^\d+$/.test(id))
    .map(([id, label]) => ({ id: Number(id), fields: { extra: { emergency: label } } }));

export function weightRecords(sets) {
  const specs = {};
  for (const s of sets) {
    specs[s.class] ??= new Set();
    specs[s.class].add(s.spec ?? "");
  }
  return sets
    .filter((s) => CLASS_IDS[s.class])
    .map((s) => {
      const classId = CLASS_IDS[s.class];
      const spec = [...specs[s.class]].sort(byCodeUnit).indexOf(s.spec ?? "");
      return {
        id: classId * 10000 + spec * 100 + s.min,
        fields: {
          classes: 2 ** (classId - 1),
          extra: {
            classId,
            spec: s.spec,
            kind: s.kind,
            title: s.title,
            minLevel: s.min,
            maxLevel: s.max,
            weights: s.weights,
          },
        },
      };
    });
}

export const mobName = (name) => name.replace(/\s*<[^>]*>\s*$/, "").trim();

export function dangerRecords(dangers, idsByName) {
  const byId = new Map();
  const unresolved = new Set();
  for (const [faction, byMap] of Object.entries(dangers ?? {})) {
    for (const [uiMapId, rows] of Object.entries(byMap)) {
      for (const row of rows) {
        const ids = idsByName.get(mobName(row.name));
        if (!ids?.length) {
          unresolved.add(mobName(row.name));
          continue;
        }
        const place = {
          ...spotOf(Number(uiMapId), row.x, row.y),
          ...(row.patrol ? { patrol: true } : {}),
        };
        for (const id of ids) {
          const list = (
            byId.get(id) ?? byId.set(id, { id, fields: { extra: { danger: [] } } }).get(id)
          ).fields.extra.danger;
          const entry = {
            faction: FACTIONS[faction] ?? faction,
            minLevel: row.min,
            maxLevel: row.max,
            class: row.class,
            move: row.move,
            notes: row.notes,
          };
          const key = JSON.stringify(entry);
          let found = list.find((e) => JSON.stringify({ ...e, places: undefined }) === key);
          if (!found) {
            found = { ...entry, places: [] };
            list.push(found);
          }
          found.places.push(place);
        }
      }
    }
  }
  return { records: [...byId.values()], unresolved: [...unresolved].sort(byCodeUnit) };
}

export async function npcIdsByName(addonsDir, names) {
  const { lua } = await loadQuestieDB(addonsDir, { faction: "Horde" });
  try {
    await lua.doString(
      '__idsOf = function(name) return table.concat(LibQuestieDB.Npc.IdsByName(name) or {}, ",") end',
    );
    const idsOf = lua.global.get("__idsOf");
    return new Map(
      names.map((name) => [name, String(idsOf(name)).split(",").filter(Boolean).map(Number)]),
    );
  } finally {
    lua.global.close();
  }
}

const SAME_PLACE_PERCENT = 1;
const ELSEWHERE = /^(Click|Go to|Use|Loot|Open)\b/;
const ENDS = { accept: ["starts", "startAt", "startNames"], turnin: ["ends", "endAt", "endNames"] };

const placeOf = (p) => (p?.uiMapId && p.zx !== undefined ? spotOf(p.uiMapId, p.zx, p.zy) : null);

export function guideQuestRecords(guides, idsByName = new Map()) {
  const { at: fieldsOf, records } = extraRecords();
  const standard = new Set();
  const isOld = (g) => g.variant === "survival";
  for (const { old, step } of [...guides]
    .sort((a, b) => isOld(a) - isOld(b))
    .flatMap((g) => g.steps.map((step) => ({ old: isOld(g), step })))) {
    const ends = step.elements.filter(
      (e) => ENDS[e.kind] && e.questId > 0 && !(old && standard.has(`${e.kind}:${e.questId}`)),
    );
    if (!old) for (const e of ends) standard.add(`${e.kind}:${e.questId}`);
    const named = [...new Set(step.elements.filter((e) => e.kind === "target").map((e) => e.name))];
    if (!ends.length || named.length > 1 || step.points?.length) continue;
    const targets = ELSEWHERE.test(step.text ?? "") && !step.text.includes(named[0]) ? [] : named;
    const place = placeOf(step.point);
    const ids = targets.length ? (idsByName.get(targets[0]) ?? []) : [];
    for (const { kind, questId } of ends) {
      const [who, at, names] = ENDS[kind];
      const f = fieldsOf(questId);
      if (place) {
        f.extra[at] ??= [];
        const places = f.extra[at];
        if (
          !places.some(
            (p) =>
              p.uiMapId === place.uiMapId &&
              Math.hypot(p.x - place.x, p.y - place.y) < SAME_PLACE_PERCENT,
          )
        )
          places.push(place);
      }
      if (ids.length === 1) {
        f[who] ??= [];
        if (!f[who].some((e) => e.id === ids[0])) f[who].push({ kind: "npc", id: ids[0] });
      } else if (targets.length) {
        f.extra[names] ??= [];
        if (!f.extra[names].includes(targets[0])) f.extra[names].push(targets[0]);
      }
    }
  }
  return records();
}

const targetNames = (guides) =>
  guides
    .flatMap((g) => g.steps)
    .flatMap((s) => s.elements)
    .filter((e) => e.kind === "target")
    .map((e) => e.name);

const HEADER = /^local\s+\w+\s*,\s*addon\s*=\s*\.\.\.\s*$/m;

export async function extract(addonsDir) {
  const root = join(addonsDir, "RXPGuides");
  const dir = join(root, "DB", "forever");
  if (!existsSync(dir)) return { build: null, byType: {} };
  const build = tocVersion(join(root, "RXPGuides.toc"));
  const byType = {};
  const flights = join(dir, "flightData.lua");
  if (existsSync(flights)) {
    const body = readFileSync(flights, "utf8").replace(/^\uFEFF/, "");
    if (!HEADER.test(body))
      throw new Error(
        "RXPGuides flightData.lua no longer starts with `local _, addon = ...`; update tools/forever/extract/rxp.mjs",
      );
    const { __fp } = await readGlobals(
      `__rxp = { game = "FOREVER" }\ndo\n${body.replace(HEADER, "local _, addon = nil, __rxp")}\nend\n__fp = __rxp.FPDB`,
      ["__fp"],
    );
    byType.taxi = taxiRecords(__fp);
  }
  const db = existsSync(join(dir, "db.lua")) ? readFileSync(join(dir, "db.lua"), "utf8") : "";
  const literal = (name) => tableLiteral(db, name);
  const items = literal("addon.emergencyItems");
  const spells = literal("addon.emergencySpells");
  const { __items, __spells } = await readGlobals(
    `__items = ${items ?? "{}"}\n__spells = ${spells ?? "{}"}`,
    ["__items", "__spells"],
  );
  byType.spell = spellRecords(await readRXPTrainerList(root), __spells);
  byType.item = itemRecords(__items);
  if (existsSync(join(dir, "StatWeights.lua")))
    byType.scale = weightRecords(await readRXPStatWeights(root));
  if (existsSync(join(addonsDir, "QuestieDB"))) {
    const dangers = existsSync(join(dir, "dangerousMobs.lua"))
      ? (await readRXPDangers(addonsDir)).dangers
      : {};
    const mobs = Object.values(dangers).flatMap((byMap) =>
      Object.values(byMap)
        .flat()
        .map((r) => mobName(r.name)),
    );
    const zones = zoneIds(
      readFileSync(
        join(addonsDir, "QuestieDB", "support", "Forever", "Zones", "areaIdToUiMapId.lua"),
        "utf8",
      ),
    );
    const guides = existsSync(join(root, "Guides", "GuideList-forever.xml"))
      ? compileRoutes(root, { zones }).guides
      : [];
    const idsByName = await npcIdsByName(addonsDir, [
      ...new Set([...mobs, ...targetNames(guides)]),
    ]);
    if (mobs.length) byType.npc = dangerRecords(dangers, idsByName).records;
    if (guides.length) byType.quest = guideQuestRecords(guides, idsByName);
  }
  return { build, byType };
}
