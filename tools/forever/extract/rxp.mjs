import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { readGlobals } from '../../lua.mjs';
import { loadQuestieDB } from '../../questie.mjs';
import { compileRoutes, zoneIds } from '../../route.mjs';
import {
  readRXPDangers,
  readRXPStatWeights,
  readRXPTrainerList,
  tableLiteral,
} from '../../vendor.mjs';
import { luaList, spotOf } from './lib.mjs';

export const SOURCE = 'rxp';

const FACTIONS = { Alliance: 'A', Horde: 'H' };

/**
 * RXPGuides' flight table (FPDB: { <faction>: { <nodeId>: { name, <toNodeId>: seconds } } }, node ids are TaxiNodes ids)
 * as taxi records: name and extra.flightSeconds { <toNodeId>: seconds } per faction letter.
 */
export function taxiRecords(fpdb) {
  const byId = new Map();
  for (const [faction, nodes] of Object.entries(fpdb ?? {})) {
    const side = FACTIONS[faction] ?? faction;
    for (const [id, node] of Object.entries(nodes ?? {})) {
      if (!/^\d+$/.test(id) || !node || typeof node !== 'object') continue;
      const r = byId.get(Number(id)) ?? {
        id: Number(id),
        fields: { extra: { flightSeconds: {} } },
      };
      if (typeof node.name === 'string' && !r.fields.name) r.fields.name = node.name;
      const times = Object.fromEntries(
        Object.entries(node)
          .filter(([to, s]) => /^\d+$/.test(to) && typeof s === 'number')
          .map(([to, s]) => [to, s]),
      );
      if (Object.keys(times).length) r.fields.extra.flightSeconds[side] = times;
      byId.set(r.id, r);
    }
  }
  return [...byId.values()];
}

/**
 * RXPGuides' trainer list ({ <CLASS>: { <level>: [spellId] } }) and emergency spells ({ <race or professions>:
 * { <spellId>: label } }) as spell records: level (the lowest listed), extra.trainerClasses, extra.emergency.
 */
export function spellRecords(trainerList, emergencySpells) {
  const byId = new Map();
  const at = (id) => {
    if (!byId.has(id)) byId.set(id, { id, fields: { extra: {} } });
    return byId.get(id).fields;
  };
  for (const [token, levels] of Object.entries(trainerList ?? {})) {
    for (const [level, list] of Object.entries(levels ?? {})) {
      for (const id of luaList(list)) {
        const f = at(id);
        if (!(f.level <= Number(level))) f.level = Number(level);
        f.extra.trainerClasses = [...new Set([...(f.extra.trainerClasses ?? []), token])].sort();
      }
    }
  }
  for (const [who, spells] of Object.entries(emergencySpells ?? {})) {
    for (const [id, label] of Object.entries(spells ?? {})) {
      if (!/^\d+$/.test(id)) continue;
      const f = at(Number(id));
      f.extra.emergency = {
        label,
        for: [...new Set([...(f.extra.emergency?.for ?? []), who])].sort(),
      };
    }
  }
  return [...byId.values()];
}

/** RXPGuides' emergency items ({ <itemId>: label }) as item records with extra.emergency. */
export const itemRecords = (emergencyItems) =>
  Object.entries(emergencyItems ?? {})
    .filter(([id]) => /^\d+$/.test(id))
    .map(([id, label]) => ({ id: Number(id), fields: { extra: { emergency: label } } }));

/** ChrClasses ids by class token (Pawn's ClassicHawsJon.lua numbers its scales by the same ids). */
const CLASS_IDS = Object.freeze({
  WARRIOR: 1,
  PALADIN: 2,
  HUNTER: 3,
  ROGUE: 4,
  PRIEST: 5,
  SHAMAN: 7,
  MAGE: 8,
  WARLOCK: 9,
  DRUID: 11,
});

/**
 * RXPGuides' stat weight sets (vendor.mjs readRXPStatWeights) as scale records, one per class, spec and level band:
 * id classId * 10000 + spec * 100 + minLevel (spec the 0-based place of the set's spec name among its class's, sorted),
 * clear of Pawn's classId * 100 + spec; classes (the class bitmask); extra { classId, spec, kind, title, minLevel,
 * maxLevel, weights }. A set of an unknown class is dropped.
 */
export function weightRecords(sets) {
  const specs = {};
  for (const s of sets) {
    specs[s.class] ??= new Set();
    specs[s.class].add(s.spec ?? '');
  }
  return sets
    .filter((s) => CLASS_IDS[s.class])
    .map((s) => {
      const classId = CLASS_IDS[s.class];
      const spec = [...specs[s.class]].sort().indexOf(s.spec ?? '');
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

/** A dangerous mob's name as an NPC name: without a trailing <title> and outer spaces. */
export const mobName = (name) => name.replace(/\s*<[^>]*>\s*$/, '').trim();

/**
 * RXPGuides' dangerous mobs (vendor.mjs readRXPDangers: faction -> uiMapId -> rows, by mob name) as npc records by the
 * ids `idsByName` gives each mobName (every NPC of that exact name): extra.danger [{ faction: A|H, minLevel, maxLevel,
 * class, move?, notes?, places: [{ uiMapId, x, y, patrol? }] }], places in map percent. Returns { records, unresolved }
 * (the names no NPC has).
 */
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
  return { records: [...byId.values()], unresolved: [...unresolved].sort() };
}

/** name -> NPC ids for each of `names`, from the quest database loaded headlessly (LibQuestieDB.Npc.IdsByName; a faction's fixes change no name). */
export async function npcIdsByName(addonsDir, names) {
  const { lua } = await loadQuestieDB(addonsDir, { faction: 'Horde' });
  try {
    await lua.doString(
      '__idsOf = function(name) return table.concat(LibQuestieDB.Npc.IdsByName(name) or {}, ",") end',
    );
    const idsOf = lua.global.get('__idsOf');
    return new Map(
      names.map((name) => [name, String(idsOf(name)).split(',').filter(Boolean).map(Number)]),
    );
  } finally {
    lua.global.close();
  }
}

/** Percent of a map within which two guide steps name one place. */
const SAME_PLACE = 1;
/** A step's text that sends the player to a thing, not a person. */
const ELSEWHERE = /^(Click|Go to|Use|Loot|Open)\b/;
const ENDS = { accept: ['starts', 'startAt', 'startNames'], turnin: ['ends', 'endAt', 'endNames'] };

/** The map percent place of a guide point, or null for world yards with no zone place beside them. */
const placeOf = (p) => (p?.uiMapId && p.zx !== undefined ? spotOf(p.uiMapId, p.zx, p.zy) : null);

/**
 * Who gives and takes each quest, and where, as the guides say: a step that accepts or turns in, names one target and
 * has one place. extra.startAt and endAt: the places; starts and ends: { kind: 'npc', id } for a target whose name
 * `idsByName` gives one NPC; extra.startNames and endNames: the names it gives none or several. A step whose text names
 * something else to click or walk to ("Click the Wanted Poster") says nothing of who. The survival guides are older:
 * they speak only for an end no standard guide has. A guide id of 0 is dropped.
 */
export function guideQuestRecords(guides, idsByName = new Map()) {
  const byId = new Map();
  const standard = new Set();
  const isOld = (g) => g.variant === 'survival';
  for (const { old, step } of [...guides]
    .sort((a, b) => isOld(a) - isOld(b))
    .flatMap((g) => g.steps.map((step) => ({ old: isOld(g), step })))) {
    const ends = step.elements.filter(
      (e) => ENDS[e.kind] && e.questId > 0 && !(old && standard.has(`${e.kind}:${e.questId}`)),
    );
    if (!old) for (const e of ends) standard.add(`${e.kind}:${e.questId}`);
    const named = [...new Set(step.elements.filter((e) => e.kind === 'target').map((e) => e.name))];
    if (!ends.length || named.length > 1 || step.points?.length) continue;
    const targets = ELSEWHERE.test(step.text ?? '') && !step.text.includes(named[0]) ? [] : named;
    const place = placeOf(step.point);
    const ids = targets.length ? (idsByName.get(targets[0]) ?? []) : [];
    for (const { kind, questId } of ends) {
      const [who, at, names] = ENDS[kind];
      const f = byId.get(questId) ?? byId.set(questId, { extra: {} }).get(questId);
      if (place) {
        f.extra[at] ??= [];
        const places = f.extra[at];
        if (
          !places.some(
            (p) =>
              p.uiMapId === place.uiMapId && Math.hypot(p.x - place.x, p.y - place.y) < SAME_PLACE,
          )
        )
          places.push(place);
      }
      if (ids.length === 1) {
        f[who] ??= [];
        if (!f[who].some((e) => e.id === ids[0])) f[who].push({ kind: 'npc', id: ids[0] });
      } else if (targets.length) {
        f.extra[names] ??= [];
        if (!f.extra[names].includes(targets[0])) f.extra[names].push(targets[0]);
      }
    }
  }
  return [...byId].map(([id, fields]) => ({ id, fields }));
}

/** Every name a guide step targets. */
const targetNames = (guides) =>
  [
    ...new Set(
      guides
        .flatMap((g) => g.steps)
        .flatMap((s) => s.elements)
        .filter((e) => e.kind === 'target')
        .map((e) => e.name),
    ),
  ].sort();

const HEADER = /^local\s+\w+\s*,\s*addon\s*=\s*\.\.\.\s*$/m;

/** { build, byType } for RXPGuides' Forever data under the AddOns folder; a missing file adds nothing. */
export async function extract(addonsDir) {
  const root = join(addonsDir, 'RXPGuides');
  const dir = join(root, 'DB', 'forever');
  if (!existsSync(dir)) return { build: null, byType: {} };
  const toc = join(root, 'RXPGuides.toc');
  const build = existsSync(toc)
    ? (/^## Version:\s*(\S+)/m.exec(readFileSync(toc, 'utf8'))?.[1] ?? null)
    : null;
  const byType = {};
  const flights = join(dir, 'flightData.lua');
  if (existsSync(flights)) {
    const body = readFileSync(flights, 'utf8').replace(/^\uFEFF/, '');
    if (!HEADER.test(body))
      throw new Error(
        'RXPGuides flightData.lua no longer starts with `local _, addon = ...`; update tools/forever/extract/rxp.mjs',
      );
    const { __fp } = await readGlobals(
      `__rxp = { game = "FOREVER" }\ndo\n${body.replace(HEADER, 'local _, addon = nil, __rxp')}\nend\n__fp = __rxp.FPDB`,
      ['__fp'],
    );
    byType.taxi = taxiRecords(__fp);
  }
  const db = existsSync(join(dir, 'db.lua')) ? readFileSync(join(dir, 'db.lua'), 'utf8') : '';
  const literal = (name) => tableLiteral(db, name);
  const items = literal('addon.emergencyItems');
  const spells = literal('addon.emergencySpells');
  const { __items, __spells } = await readGlobals(
    `__items = ${items ?? '{}'}\n__spells = ${spells ?? '{}'}`,
    ['__items', '__spells'],
  );
  byType.spell = spellRecords(await readRXPTrainerList(root), __spells);
  byType.item = itemRecords(__items);
  if (existsSync(join(dir, 'StatWeights.lua')))
    byType.scale = weightRecords(await readRXPStatWeights(root));
  if (existsSync(join(addonsDir, 'QuestieDB'))) {
    const dangers = existsSync(join(dir, 'dangerousMobs.lua'))
      ? (await readRXPDangers(addonsDir)).dangers
      : {};
    const mobs = [
      ...new Set(
        Object.values(dangers).flatMap((byMap) =>
          Object.values(byMap)
            .flat()
            .map((r) => mobName(r.name)),
        ),
      ),
    ].sort();
    const zones = zoneIds(
      readFileSync(
        join(addonsDir, 'QuestieDB', 'support', 'Forever', 'Zones', 'areaIdToUiMapId.lua'),
        'utf8',
      ),
    );
    const guides = existsSync(join(root, 'Guides', 'GuideList-forever.xml'))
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
