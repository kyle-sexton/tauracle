import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { areaMap } from '../../consensus.mjs';
import { globalAsJson } from '../../lua.mjs';
import { loadAdapter, loadQuestieDB } from '../../questie.mjs';
import { FACTIONS } from '../../route.mjs';
import { questiePolicy } from '../../vendor.mjs';
import { factionFields, fromQuestie } from '../normalize.mjs';
import { decodeCbor, decodeCompressed, luaList, spotOf, storedValue, tocMetadata } from './lib.mjs';

export const SOURCE = 'questie';

const NPC = {
  name: 1,
  minLevel: 4,
  maxLevel: 5,
  rank: 6,
  spawns: 7,
  zoneID: 9,
  questStarts: 10,
  questEnds: 11,
  factionID: 12,
  friendlyToFaction: 13,
  subName: 14,
  npcFlags: 15,
};
const OBJECT = { name: 1, questStarts: 2, questEnds: 3, spawns: 4, zoneID: 5, factionID: 6 };
const ITEM = {
  name: 1,
  npcDrops: 2,
  objectDrops: 3,
  itemDrops: 4,
  startQuest: 5,
  questRewards: 6,
  flags: 7,
  foodType: 8,
  itemLevel: 9,
  requiredLevel: 10,
  class: 12,
  subClass: 13,
  vendors: 14,
  relatedQuests: 15,
  teachesSpell: 16,
};
const PREFIX = { npc: 'Npc', object: 'Object', item: 'Item' };
const TABLES = {
  npc: [NPC.spawns, NPC.questStarts, NPC.questEnds],
  object: [OBJECT.spawns, OBJECT.questStarts, OBJECT.questEnds],
  item: [
    ITEM.npcDrops,
    ITEM.objectDrops,
    ITEM.itemDrops,
    ITEM.questRewards,
    ITEM.vendors,
    ITEM.relatedQuests,
  ],
};

const ids = (v) => luaList(v).filter(Number.isFinite);
const listOrUndefined = (v) => (ids(v).length ? ids(v) : undefined);

/** QuestieDB spawns ({ <areaId>: [[x, y], ...] } in map percent) as contract spawns; an area `areas` lacks is dropped. */
export function questieSpawns(spawns, areas) {
  const out = [];
  for (const [area, list] of Object.entries(spawns ?? {})) {
    const uiMapId = areas.get(Number(area));
    if (!uiMapId) continue;
    for (const p of luaList(list)) {
      const [x, y] = luaList(p);
      if (Number.isFinite(x) && Number.isFinite(y) && (x > 0 || y > 0))
        out.push(spotOf(uiMapId, x / 100, y / 100));
    }
  }
  return out.length ? out : undefined;
}

/** One QuestieDB entity row ({ <fieldIndex>: value }, scalar and table fields together) as contract fields. */
export function entityFields(type, row, areas) {
  if (type === 'npc') {
    return {
      name: row[NPC.name],
      level: row[NPC.maxLevel],
      minLevel: row[NPC.minLevel],
      spawns: questieSpawns(row[NPC.spawns], areas),
      zoneIds: Number.isFinite(row[NPC.zoneID]) && row[NPC.zoneID] ? [row[NPC.zoneID]] : undefined,
      extra: {
        title: row[NPC.subName] || undefined,
        rank: row[NPC.rank],
        questStarts: listOrUndefined(row[NPC.questStarts]),
        questEnds: listOrUndefined(row[NPC.questEnds]),
        factionId: row[NPC.factionID],
        friendlyTo: row[NPC.friendlyToFaction],
        npcFlags: row[NPC.npcFlags],
      },
    };
  }
  if (type === 'object') {
    return {
      name: row[OBJECT.name],
      spawns: questieSpawns(row[OBJECT.spawns], areas),
      zoneIds:
        Number.isFinite(row[OBJECT.zoneID]) && row[OBJECT.zoneID]
          ? [row[OBJECT.zoneID]]
          : undefined,
      extra: {
        questStarts: listOrUndefined(row[OBJECT.questStarts]),
        questEnds: listOrUndefined(row[OBJECT.questEnds]),
        factionId: row[OBJECT.factionID],
      },
    };
  }
  return {
    name: row[ITEM.name],
    itemLevel: row[ITEM.itemLevel],
    minLevel: row[ITEM.requiredLevel] || undefined,
    class: row[ITEM.class],
    subclass: row[ITEM.subClass],
    extra: {
      npcDrops: listOrUndefined(row[ITEM.npcDrops]),
      objectDrops: listOrUndefined(row[ITEM.objectDrops]),
      itemDrops: listOrUndefined(row[ITEM.itemDrops]),
      startQuest: row[ITEM.startQuest] || undefined,
      questRewards: listOrUndefined(row[ITEM.questRewards]),
      vendors: listOrUndefined(row[ITEM.vendors]),
      relatedQuests: listOrUndefined(row[ITEM.relatedQuests]),
      flags: row[ITEM.flags],
      foodType: row[ITEM.foodType],
      teachesSpell: row[ITEM.teachesSpell],
    },
  };
}

const decodeRow = (text) => decodeCbor(Buffer.from(text, 'base64'));

/**
 * QuestieDB's baked npc, object and item rows (the X-<Entity>-* metadata of its Forever TOC) as { npc, object, item }
 * record lists. Its static corrections are baked into the rows; the faction, race and class ones its Lua applies at
 * load are not, so the records hold for both factions.
 */
export function bakedEntities(toc, areas) {
  const meta = tocMetadata(toc);
  const out = {};
  for (const [type, prefix] of Object.entries(PREFIX)) {
    const header = storedValue(meta, `X-${prefix}-IDS`);
    if (header === undefined)
      throw Object.assign(new Error(`QuestieDB TOC has no X-${prefix}-IDS`), { code: 'NO_IDS' });
    out[type] = luaList(decodeCompressed(header)).map((id) => {
      const scalar = storedValue(meta, `X-${prefix}-${id}-S`);
      const row = scalar === undefined ? {} : decodeRow(scalar);
      for (const index of TABLES[type]) {
        const value = storedValue(meta, `X-${prefix}-${id}-${index}`);
        if (value !== undefined) row[index] = decodeRow(value);
      }
      return { id, fields: entityFields(type, row, areas) };
    });
  }
  return out;
}

/** One faction's QuestieDB quests as { <id>: fromQuestie fields }, read through Tauracle's QuestieDB adapter. */
async function factionQuests(addonsDir, faction) {
  const { lua } = await loadQuestieDB(addonsDir, { faction });
  try {
    await loadAdapter(lua);
    await lua.doString(
      '__quests = {} for _, id in ipairs(LibQuestieDB.Quest.GetAllIds()) do __quests[#__quests + 1] = __tauracle_quests:Quest(id) end',
    );
    return new Map((await globalAsJson(lua, '__quests')).map((row) => [row.id, fromQuestie(row)]));
  } finally {
    lua.global.close();
  }
}

/**
 * Every QuestieDB quest as one quest record (normalize.mjs fromQuestie), QuestieDB loaded headlessly once per faction
 * (tools/questie.mjs) as data/quests holds it, the factions' rows joined by normalize.mjs factionFields.
 */
export async function questRecords(addonsDir) {
  const byFaction = {};
  for (const faction of FACTIONS) byFaction[faction] = await factionQuests(addonsDir, faction);
  const ids = [...new Set(FACTIONS.flatMap((f) => [...byFaction[f].keys()]))].sort((a, b) => a - b);
  return ids.map((id) => ({
    id,
    fields: factionFields(
      Object.fromEntries(
        FACTIONS.filter((f) => byFaction[f].has(id)).map((f) => [f, byFaction[f].get(id)]),
      ),
    ),
  }));
}

/** QuestieDB's area id -> uiMapId table as zone records, its own ids (10000 and up) included. */
export const zoneRecords = (areas) =>
  [...areas].map(([id, uiMapId]) => ({ id, fields: { extra: { uiMapId } } }));

/** Questie's policy (tools/vendor.mjs questiePolicy) as extra fields of quest, npc and item records. */
export function policyRecords(policy) {
  const quest = new Map();
  const at = (map, id) => {
    if (!map.has(id)) map.set(id, { id, fields: { extra: {} } });
    return map.get(id).fields.extra;
  };
  for (const [id, v] of Object.entries(policy.blacklist ?? {}))
    at(quest, Number(id)).hidden = v === 'map' ? 'map' : 'always';
  for (const [id, tag] of Object.entries(policy.tags ?? {})) at(quest, Number(id)).questTag = tag;
  for (const id of Object.keys(policy.autoDeny?.accept ?? {}))
    at(quest, Number(id)).autoDenyAccept = true;
  for (const id of Object.keys(policy.autoDeny?.turnIn ?? {}))
    at(quest, Number(id)).autoDenyTurnIn = true;
  const npc = new Map();
  for (const id of Object.keys(policy.autoDeny?.npcs ?? {})) at(npc, Number(id)).autoDeny = true;
  const item = new Map();
  for (const kind of ['food', 'drink'])
    for (const id of policy.supplies?.[kind] ?? []) at(item, id).townsfolk = kind;
  return { quest: [...quest.values()], npc: [...npc.values()], item: [...item.values()] };
}

/** Records of `extra` laid into `base` by id: a record in both gets the extra keys added to its own extra. */
export function layExtras(base, extras) {
  const byId = new Map(base.map((r) => [r.id, r]));
  for (const r of extras) {
    const into = byId.get(r.id);
    if (into) into.fields.extra = { ...into.fields.extra, ...r.fields.extra };
    else byId.set(r.id, r);
  }
  return [...byId.values()];
}

/** { build, byType } for QuestieDB (baked rows, quests loaded headlessly) and Questie (policy) under the AddOns folder; a missing addon adds nothing. */
export async function extract(addonsDir) {
  const dbDir = join(addonsDir, 'QuestieDB');
  const tocPath = join(dbDir, 'QuestieDB_Forever.toc');
  const byType = {};
  let build = null;
  if (existsSync(tocPath)) {
    const toc = readFileSync(tocPath, 'utf8');
    build = /^## Version:\s*(\S+)/m.exec(toc)?.[1] ?? null;
    const areas = areaMap(
      readFileSync(join(dbDir, 'support', 'Forever', 'Zones', 'areaIdToUiMapId.lua'), 'utf8'),
    );
    Object.assign(byType, bakedEntities(toc, areas), {
      zone: zoneRecords(areas),
      quest: await questRecords(addonsDir),
    });
  }
  if (
    existsSync(join(addonsDir, 'Questie', 'Database', 'Corrections', 'QuestieQuestBlacklist.lua'))
  ) {
    const policy = policyRecords(await questiePolicy(join(addonsDir, 'Questie')));
    for (const [type, records] of Object.entries(policy))
      byType[type] = layExtras(byType[type] ?? [], records);
  }
  return { build, byType };
}
