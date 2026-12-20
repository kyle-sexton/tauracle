/**
 * The quests domain of Tauracle_Data: every quest, NPC, object and item field the QuestSource port reads
 * (Sources/Quests/Port.lua), compiled from QuestieDB loaded headlessly for each faction (a build input, D74) with the
 * vetted store's winner laid over the fields the store resolves (D73): quest name, level, required level and XP; NPC
 * and object name and spawns; NPC levels; item name; drop chances. Spawns are put on their uiMap at build time and
 * packed four digits a point (tenths of a map percent).
 */
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { globalAsJson } from '../lua.mjs';
import { repoRoot } from '../config.mjs';
import { readJsonl } from '../forever/lib/jsonl.mjs';
import { RACES, factionRaces, hasBit } from '../races.mjs';

export const FIELDS = {
  quest: [
    'name',
    'questLevel',
    'requiredLevel',
    'requiredRaces',
    'requiredClasses',
    'preQuestSingle',
    'preQuestGroup',
    'startedBy',
    'finishedBy',
    'objectives',
    'extraObjectives',
    'triggerEnd',
    'questFlags',
    'specialFlags',
    'zoneOrSort',
    'requiredSkill',
    'exclusiveTo',
    'requiredMaxLevel',
    'nextQuestInChain',
    'parentQuest',
    'breadcrumbForQuestId',
    'breadcrumbs',
    'childQuests',
    'reputationReward',
    'requiredSpell',
    'disabledByQuest',
    'availableUntilCompleted',
    'sourceItemId',
    'requiredSourceItems',
    'xp',
    'objectiveCounts',
    'startMaps',
    'endMaps',
  ],
  npc: [
    'name',
    'minLevel',
    'maxLevel',
    'rank',
    'friendlyToFaction',
    'spawns',
    'waypoints',
    'questStarts',
    'questEnds',
    'npcFlags',
    'subName',
  ],
  object: ['name', 'spawns'],
  item: [
    'name',
    'npcDrops',
    'objectDrops',
    'vendors',
    'requiredLevel',
    'startQuest',
    'itemDrops',
    'rewardOf',
  ],
};
export const KINDS = Object.keys(FIELDS);
const BUILT_FIELDS = {
  quest: new Set(['xp', 'objectiveCounts', 'startMaps', 'endMaps']),
  item: new Set(['rewardOf']),
};
const QUESTIE_FIELDS = Object.fromEntries(
  Object.entries(FIELDS).map(([kind, list]) => [
    kind,
    list.filter((f) => !BUILT_FIELDS[kind]?.has(f)),
  ]),
);
const FLIGHT_MASTER = 8;
export const FLIGHT_MASTER_TITLE =
  /^(?:Wind Rider Master|Gryphon Master|Hippogryph Master|Bat Handler|Flight Master)$/;
const LIBRARY = { quest: 'Quest', npc: 'Npc', object: 'Object', item: 'Item' };
export const OBJECT_NAMES = ['Mailbox'];

const GATHER_LUA = (fields) => String.raw`
local lib = LibQuestieDB
local fields = ${luaValue(fields)}
local library = ${luaValue(LIBRARY)}
__q = { first = lib.ObjectiveFirst or {}, npcFlags = lib.Enum and lib.Enum.npcFlags or {}, xp = {}, drops = {} }
for kind, list in pairs(fields) do
  local E, rows = lib[library[kind]], {}
  for _, id in ipairs(E.GetAllIds()) do
    local row = {}
    for _, f in ipairs(list) do row[f] = E.Get(id, f) end
    rows[tostring(id)] = row
  end
  __q[kind] = rows
end
local xp = lib.Support and lib.Support.Get and lib.Support.Get("QuestXP")
for id, row in pairs(xp and xp.db or {}) do __q.xp[tostring(id)] = row end
local wanted = {}
for _, row in pairs(__q.quest) do
  local o, s = row.objectives or {}, row.startedBy or {}
  for _, it in pairs(o[3] or {}) do wanted[it[1]] = true end
  for _, it in pairs(s[3] or {}) do wanted[it] = true end
end
for itemId in pairs(wanted) do __q.drops[tostring(itemId)] = {} end
`;

/** A positional Lua list's i-th (1-based) entry from its JSON form: an array, or an object keyed by index. */
export const at = (v, i) =>
  (Array.isArray(v) ? v[i - 1] : v && typeof v === 'object' ? v[String(i)] : undefined) ??
  undefined;
/** A Lua table's [key, value] pairs from its JSON form, numeric keys as numbers. */
export const entries = (v) =>
  Array.isArray(v)
    ? v.map((x, i) => [i + 1, x]).filter(([, x]) => x != null)
    : v && typeof v === 'object'
      ? Object.entries(v).map(([k, x]) => [Number.isNaN(Number(k)) ? k : Number(k), x])
      : [];
/** A Lua sequence's values from its JSON form, holes dropped. */
const list = (v) =>
  entries(v)
    .filter(([k]) => typeof k === 'number')
    .sort((a, b) => a[0] - b[0])
    .map(([, x]) => x);

/** QuestieDB loaded headlessly as `faction` under `addonsDir`: { quest, npc, object, item (id -> { field: value }), first, npcFlags, xp, drops }. */
export async function readQuestieFaction(addonsDir, faction) {
  const { loadQuestieDB } = await import('../questie.mjs');
  const { lua, build } = await loadQuestieDB(addonsDir, { faction });
  try {
    return { ...(await gatherQuestie(lua)), build };
  } finally {
    lua.global.close();
  }
}

/** The rows readQuestieFaction returns, from an engine that already holds LibQuestieDB. */
export async function gatherQuestie(lua) {
  await lua.doString(GATHER_LUA(QUESTIE_FIELDS));
  return globalAsJson(lua, '__q');
}

export const DIGITS = Array.from({ length: 92 }, (_, i) => String.fromCharCode(35 + i))
  .filter((c) => c !== '\\')
  .slice(0, 90)
  .join('');
const digit2 = (n) => DIGITS[Math.floor(n / DIGITS.length)] + DIGITS[n % DIGITS.length];
export const OFFSET = 10;
const tenths = (v) =>
  Math.max(0, Math.min(DIGITS.length ** 2 - 1, Math.round(v * 10 + 1e-6) + OFFSET));

/**
 * Points ([[x, y]] in map percent) as four digits each: x then y in tenths of a percent plus OFFSET (QuestieDB's -1, an
 * unplaced instance spawn, stays -1), two base-90 digits apiece.
 */
export const packPoints = (points) =>
  points.map(([x, y]) => digit2(tenths(x)) + digit2(tenths(y))).join('');

/** An area-keyed point table ({ [areaId]: [[x, y]] }) on maps: { [uiMapId]: [[x, y]] }, an area no map holds dropped. */
export function onMaps(byArea, areaToMap, entrances = new Map()) {
  const out = {};
  for (const [area, points] of entries(byArea)) {
    const uiMapId = areaToMap.get(Number(area));
    if (!uiMapId) {
      for (const p of entrances.get(Number(area)) ?? []) {
        out[p.uiMapId] ??= [];
        out[p.uiMapId].push([p.x, p.y]);
      }
      continue;
    }
    out[uiMapId] ??= [];
    out[uiMapId].push(
      ...list(points)
        .map((p) => [at(p, 1), at(p, 2)])
        .filter(([x, y]) => typeof x === 'number' && typeof y === 'number'),
    );
  }
  return out;
}

const packedSpawns = (byMap) => {
  const out = {};
  for (const [m, points] of Object.entries(byMap)) if (points.length) out[m] = packPoints(points);
  return Object.keys(out).length ? out : undefined;
};

const packedPaths = (byArea, areaToMap) => {
  const out = {};
  for (const [area, paths] of entries(byArea)) {
    const uiMapId = areaToMap.get(Number(area));
    if (!uiMapId) continue;
    for (const path of list(paths)) {
      const points = list(path)
        .map((p) => [at(p, 1), at(p, 2)])
        .filter(([x, y]) => typeof x === 'number' && typeof y === 'number');
      if (points.length > 1) {
        out[uiMapId] ??= [];
        out[uiMapId].push(packPoints(points));
      }
    }
  }
  return Object.keys(out).length ? out : undefined;
};

/** The store record's value at a dotted field when a source above QuestieDB won it; undefined otherwise (D73). */
export function questItemObjects(record, objectDrops) {
  const sources = storeWinner(record, 'sources');
  if (record?.fields?.class !== QUEST_ITEM_CLASS || !Array.isArray(sources)) return undefined;
  const listed = new Set(sources.filter((x) => x.kind === 'object').map((x) => x.id));
  const kept = objectDrops.filter((o) => listed.has(o));
  return kept.length && kept.length < objectDrops.length ? kept : undefined;
}

export function storeWinner(record, path) {
  if (!record || (record.unresolved && Object.hasOwn(record.unresolved, path))) return undefined;
  const source = record.sources?.[path];
  if (!source || source === 'questie') return undefined;
  return path.split('.').reduce((v, k) => (v == null ? undefined : v[k]), record.fields);
}

const positive = (v) => (typeof v === 'number' && v > 0 ? v : undefined);
const placed = (s) =>
  typeof s?.uiMapId === 'number' &&
  typeof s.x === 'number' &&
  typeof s.y === 'number' &&
  (s.x !== 0 || s.y !== 0);
const storeSpawns = (record) => {
  const spawns = storeWinner(record, 'spawns');
  if (!Array.isArray(spawns)) return undefined;
  const out = {};
  for (const s of spawns.filter(placed)) {
    out[s.uiMapId] ??= [];
    out[s.uiMapId].push([s.x, s.y]);
  }
  return Object.keys(out).length ? out : undefined;
};

/** Judgment, map percent: two sources' points this near are one place. */
const HOME_RADIUS = 3;
const HOME_SOURCES = ['foreverdb', 'eglink'];

/**
 * A quest NPC's one database spawn (`byMap`) that a record of Forever bears out, undefined otherwise: the store's winner
 * lists every place players saw an escort along his walk. One who takes back a quest he gives may do so where his walk ends.
 */
export function homeSpawn(record, row, byMap) {
  const [[uiMapId, points] = [], ...more] = Object.entries(byMap);
  const gives = list(row.questStarts);
  const takes = list(row.questEnds);
  if (
    more.length ||
    points?.length !== 1 ||
    !(gives.length || takes.length) ||
    gives.some((id) => takes.includes(id))
  )
    return undefined;
  const values = record?.conflicts?.find((c) => c.field === 'spawns')?.values ?? {};
  const [x, y] = points[0];
  const borneOut = HOME_SOURCES.some((s) =>
    (values[s] ?? []).some(
      (p) => p.uiMapId === Number(uiMapId) && Math.hypot(p.x - x, p.y - y) <= HOME_RADIUS,
    ),
  );
  return borneOut ? byMap : undefined;
}

const CHANGE_LINES = {
  level: /^Level (\d+) instead of \d+$/,
  minLevel: /^Requires level (\d+) instead of \d+$/,
};
const WOWHEAD = ['wowhead-page', 'wowhead-list', 'wowhead-tooltip'];

export function questLevelOf(record, field) {
  const line = (record?.fields?.extra?.envChangeLines ?? [])
    .map((l) => CHANGE_LINES[field].exec(l))
    .find(Boolean);
  if (line) return Number(line[1]);
  const shipped = storeWinner(record, field);
  const values = record?.conflicts?.find((c) => c.field === field)?.values;
  if (!values) return shipped;
  const wowhead = [...new Set(WOWHEAD.map((s) => values[s]).filter((v) => v !== undefined))];
  const votes = [
    values.foreverdb,
    wowhead.length === 1 ? wowhead[0] : undefined,
    values.questie,
  ].filter(positive);
  const majority = votes.find((v) => votes.filter((w) => w === v).length >= 2);
  return majority ?? shipped;
}

const COUNT_SOURCES = ['observed', 'wowhead-tooltip'];
/** A creature's name without the developers' marks ("[DNT] Kill Credit: Place Explosives"), undefined when nothing else names it. */
export const shownName = (name) =>
  typeof name === 'string' && /\bDNT\b|\bkill credit\b/i.test(name)
    ? name
        .replace(/[[(]?\bDNT\b[\])]?/g, ' ')
        .replace(/\b(?:quest )?kill credit\b\s*[:-]?/i, ' ')
        .replace(/\s+/g, ' ')
        .replace(/^[\s:-]+|[\s:-]+$/g, '') || undefined
    : name;

const nameKey = (s) => (typeof s === 'string' ? s.trim().toLowerCase() : '');

/** The store record's required amount per objective name ({ name: count }), the game's own record before Wowhead's tooltip, which lists an amount of one with no number. */
export function requiredByName(record) {
  const conflict = record?.conflicts?.find((c) => c.field === 'objectives')?.values;
  const lists = conflict
    ? COUNT_SOURCES.map((s) => conflict[s])
    : COUNT_SOURCES.includes(record?.sources?.objectives)
      ? [record.fields.objectives]
      : [];
  const out = new Map();
  for (const list of lists.filter(Array.isArray).reverse()) {
    for (const o of list)
      if (o && o.kind !== 'text' && nameKey(o.text))
        out.set(nameKey(o.text), positive(o.count) ?? 1);
  }
  return out;
}

/**
 * A QuestieDB quest row's required amount per objective ({ 'creature:id' | 'object:id' | 'item:id' | 'killcredit:id':
 * count }), by the objective's own text or its NPC, object or item name in `rows`, or by standing alone on both sides
 * (a kill the log words its own way, "Rog'mar Trainee fed"), else by the id players' clients recorded; undefined when the
 * store names none.
 */
export function objectiveCounts(record, row, rows) {
  const required = requiredByName(record);
  const wanted = new Map(
    (record?.fields?.extra?.wants ?? []).map((w) => [`${w.kind}:${w.id}`, positive(w.count)]),
  );
  if (!required.size && !wanted.size) return undefined;
  const o = row.objectives,
    out = {};
  const alone =
    required.size === 1 && [1, 2, 3, 4, 5, 6].flatMap((i) => list(at(o, i))).length === 1
      ? [...required.values()][0]
      : undefined;
  const put = (kind, id, ...names) => {
    const count =
      names
        .map(nameKey)
        .filter(Boolean)
        .map((n) => required.get(n))
        .find((c) => c !== undefined) ??
      alone ??
      wanted.get(`${kind === 'creature' || kind === 'killcredit' ? 'npc' : kind}:${id}`);
    if (id != null && count !== undefined) out[`${kind}:${id}`] = count;
  };
  for (const x of list(at(o, 1))) put('creature', at(x, 1), at(x, 2), rows.npc.get(at(x, 1))?.name);
  for (const x of list(at(o, 2)))
    put('object', at(x, 1), at(x, 2), rows.object.get(at(x, 1))?.name);
  for (const x of list(at(o, 3))) put('item', at(x, 1), at(x, 2), rows.item.get(at(x, 1))?.name);
  for (const x of list(at(o, 5)))
    put('killcredit', at(x, 2), at(x, 3), rows.npc.get(at(x, 2))?.name);
  return Object.keys(out).length ? out : undefined;
}

/** One faction's QuestieDB rows as the rows Tauracle_Data ships, the store's winners laid over them; `stats` counts each store win. */
function factionRows(
  q,
  { store, areaToMap, stats, entrances, cycles = [], places = true, cleanNames = true },
) {
  const win = (kind, field, value) => {
    if (value === undefined) return undefined;
    stats[`${kind}.${field}`] = (stats[`${kind}.${field}`] ?? 0) + 1;
    return value;
  };
  const out = { quest: new Map(), npc: new Map(), object: new Map(), item: new Map() };
  for (const [key, row] of Object.entries(q.quest ?? {})) {
    const id = Number(key);
    const s = store.quest?.get(id);
    const r = { ...row };
    if (r.triggerEnd) r.triggerEnd = [at(r.triggerEnd, 1), onMaps(at(r.triggerEnd, 2), areaToMap)];
    if (r.extraObjectives) {
      r.extraObjectives = list(r.extraObjectives).map((o) => [
        at(o, 1) ? onMaps(at(o, 1), areaToMap) : undefined,
        at(o, 2),
        at(o, 3),
        at(o, 4),
      ]);
    }
    r.name =
      win(
        'quest',
        'name',
        typeof storeWinner(s, 'name') === 'string' ? storeWinner(s, 'name') : undefined,
      ) ?? r.name;
    r.questLevel = win('quest', 'questLevel', positive(questLevelOf(s, 'level'))) ?? r.questLevel;
    r.requiredLevel =
      win('quest', 'requiredLevel', positive(questLevelOf(s, 'minLevel'))) ?? r.requiredLevel;
    const questieXp = q.xp?.[key];
    const storeXp = win('quest', 'xp', positive(storeWinner(s, 'extra.xp')));
    r.xp =
      storeXp !== undefined
        ? [r.questLevel, storeXp]
        : questieXp
          ? [at(questieXp, 1), at(questieXp, 2)]
          : undefined;
    out.quest.set(id, r);
  }
  for (const [key, row] of Object.entries(q.npc ?? {})) {
    const id = Number(key);
    const s = store.npc?.get(id);
    const r = { ...row };
    const name =
      win(
        'npc',
        'name',
        typeof storeWinner(s, 'name') === 'string' ? storeWinner(s, 'name') : undefined,
      ) ?? r.name;
    r.name = cleanNames ? shownName(name) : name;
    r.minLevel = win('npc', 'minLevel', positive(storeWinner(s, 'minLevel'))) ?? r.minLevel;
    r.maxLevel = win('npc', 'maxLevel', positive(storeWinner(s, 'level'))) ?? r.maxLevel;
    const listed = onMaps(r.spawns, areaToMap, entrances);
    r.spawns = packedSpawns(
      homeSpawn(s, r, listed) ?? win('npc', 'spawns', storeSpawns(s)) ?? listed,
    );
    r.waypoints = packedPaths(r.waypoints, areaToMap);
    if (
      r.spawns &&
      FLIGHT_MASTER_TITLE.test(r.subName ?? '') &&
      !hasBit(r.npcFlags ?? 0, FLIGHT_MASTER)
    ) {
      r.npcFlags = win('npc', 'npcFlags', (r.npcFlags ?? 0) + FLIGHT_MASTER);
    }
    out.npc.set(id, r);
  }
  for (const [key, row] of Object.entries(q.object ?? {})) {
    const id = Number(key);
    const s = store.object?.get(id);
    const r = { ...row };
    r.name =
      win(
        'object',
        'name',
        typeof storeWinner(s, 'name') === 'string' ? storeWinner(s, 'name') : undefined,
      ) ?? r.name;
    r.spawns = packedSpawns(
      win('object', 'spawns', storeSpawns(s)) ?? onMaps(r.spawns, areaToMap, entrances),
    );
    out.object.set(id, r);
  }
  for (const [key, row] of Object.entries(q.item ?? {})) {
    const id = Number(key);
    const s = store.item?.get(id);
    const r = {
      ...row,
      name:
        win(
          'item',
          'name',
          typeof storeWinner(s, 'name') === 'string' ? storeWinner(s, 'name') : undefined,
        ) ?? row.name,
    };
    const listed = questItemObjects(s, list(r.objectDrops));
    if (listed) r.objectDrops = win('item', 'objectDrops', listed);
    out.item.set(id, r);
  }
  startItems(out, store, win, cycles);
  const held = (kind, id) => foreverMaps(store[kind]?.get(id), out[kind].get(id));
  for (const [id, r] of out.quest) {
    r.objectiveCounts = win(
      'quest',
      'objectiveCounts',
      objectiveCounts(store.quest?.get(id), r, out),
    );
    r.requiredRaces =
      win('quest', 'requiredRaces', storeSideRaces(store.quest?.get(id), r, out)) ??
      r.requiredRaces;
    const maps = places
      ? questMaps(r, out, storeWinner(store.quest?.get(id), 'extra.zone')?.m, held)
      : {};
    r.startMaps = win('quest', 'startMaps', maps.startMaps);
    r.endMaps = win('quest', 'endMaps', maps.endMaps);
  }
  return out;
}

/** Each side's starting zones and capitals: Elwynn Forest, Dun Morogh, Teldrassil, Stormwind, Ironforge, Darnassus; Durotar, Mulgore, Tirisfal Glades, Orgrimmar, Thunder Bluff, Undercity. */
export const HOME_MAPS = {
  A: new Set([1429, 1426, 1438, 1453, 1455, 1457]),
  H: new Set([1411, 1412, 1420, 1454, 1456, 1458]),
};
export const SIDE_FACTION = { A: 'Alliance', H: 'Horde' };

/**
 * Every race of the side the store gives a quest (its `faction`, A or H) where QuestieDB's requiredRaces admit only the
 * other side's and every NPC that starts it is friendly to the store's side, such as A Donation of Runecloth (99199), given
 * in Mulgore by the Horde's Oura Stormspinner; no race limit (0) where the store gives the quest both sides and every NPC
 * that starts or ends it is friendly to both; undefined otherwise.
 */
export function storeSideRaces(record, row, rows) {
  const side = storeWinner(record, 'faction');
  const raced = raceSide(row.requiredRaces);
  if (!raced || raced === side) return undefined;
  const npcs = (by) => list(at(by, 1)).map((id) => rows.npc.get(id));
  const starters = npcs(row.startedBy);
  if (side === 'AH' && record.sources.faction !== 'foreverdb') {
    const enders = npcs(row.finishedBy);
    return starters.length &&
      enders.length &&
      [...starters, ...enders].every((n) => n?.friendlyToFaction === 'AH')
      ? 0
      : undefined;
  }
  if (!['A', 'H'].includes(side)) return undefined;
  return starters.length && starters.every((n) => n?.friendlyToFaction === side)
    ? factionRaces(SIDE_FACTION[side])
    : undefined;
}

/**
 * The uiMaps where Forever's own sources, ForeverDB and QuestieDB, put a giver's spawns in its store record (`record`);
 * every map of its shipped row (`row`) when the store holds no spawns of its own for it, since QuestieDB's are shipped.
 */
export function foreverMaps(record, row) {
  const shipped = Object.keys(row?.spawns ?? {}).map(Number);
  const source = record?.sources?.spawns;
  if (!source || source === 'questie') return new Set(shipped);
  const values = record.conflicts?.find((c) => c.field === 'spawns')?.values ?? {};
  const lists = [
    values.foreverdb,
    values.questie,
    ['foreverdb'].includes(source) ? record.fields?.spawns : undefined,
  ];
  return new Set(
    lists
      .filter(Array.isArray)
      .flat()
      .map((p) => p.uiMapId),
  );
}

/** 'A' or 'H' when a requiredRaces mask admits only that side's races, else null. */
export function raceSide(races) {
  if (!positive(races)) return null;
  const admits = (side) =>
    RACES.some(([bit, , faction]) => faction === SIDE_FACTION[side] && hasBit(races, bit));
  return admits('A') && !admits('H') ? 'A' : admits('H') && !admits('A') ? 'H' : null;
}

/**
 * The uiMaps a quest row's start (startedBy NPCs and objects) and end (finishedBy) are had on, where its givers' spawns
 * (`rows` npc and object, keyed by uiMap) hold more: a giver spawned on several maps, one entry shared by unrelated
 * places such as the Bubbling Cauldron of Grom'gol (2076), keeps the maps of the quest's store zone (`zone`) and of the
 * same side's givers spawned on one map only, and every map Forever's own sources put it on (`held(kind, id)`,
 * foreverMaps); then a quest for one side's races loses the other side's HOME_MAPS. Each is undefined when every map
 * stays.
 */
export function questMaps(row, rows, zone, held = () => new Set()) {
  const giversOf = (by) =>
    [...list(at(by, 1)).map((id) => ['npc', id]), ...list(at(by, 2)).map((id) => ['object', id])]
      .filter(([kind, id]) => rows[kind].get(id))
      .map(([kind, id]) => ({
        maps: new Set(Object.keys(rows[kind].get(id).spawns ?? {}).map(Number)),
        held: held(kind, id),
      }));
  const enemy = HOME_MAPS[{ A: 'H', H: 'A' }[raceSide(row.requiredRaces)]];
  const [startMaps, endMaps] = [row.startedBy, row.finishedBy].map((by) => {
    const givers = giversOf(by);
    const home = new Set([
      ...(typeof zone === 'number' ? [zone] : []),
      ...givers.filter((g) => g.maps.size === 1).flatMap((g) => [...g.maps]),
    ]);
    const all = new Set(givers.flatMap((g) => [...g.maps]));
    let kept = new Set(
      givers.flatMap((g) => {
        const own = [...g.maps].filter((m) => home.has(m) || g.held.has(m));
        return g.maps.size > 1 && own.length ? own : [...g.maps];
      }),
    );
    const friendly = enemy && [...kept].filter((m) => !enemy.has(m));
    if (friendly?.length) kept = new Set(friendly);
    return kept.size < all.size ? [...kept].sort((a, b) => a - b) : undefined;
  });
  return { startMaps, endMaps };
}

const ITEM_SOURCE_FIELDS = ['npcDrops', 'objectDrops', 'vendors', 'itemDrops'];

/** A store item record's start quest (its db2 `startQuestId`) and the quests its store sources name it the reward of; undefined for an item that starts no quest. */
export function handedStartItem(record) {
  const questId = positive(storeWinner(record, 'extra.startQuestId'));
  if (questId === undefined) return undefined;
  const sources = storeWinner(record, 'sources');
  return {
    questId,
    rewards: (Array.isArray(sources) ? sources : [])
      .filter((x) => x.kind === 'quest' && x.id !== questId)
      .map((x) => x.id),
  };
}

/**
 * The store's start items laid over QuestieDB's quest and item rows (handedStartItem): a quest QuestieDB gives no
 * starter takes the item the store says starts it, and a start item no QuestieDB mob, object, vendor or container holds
 * gets `rewardOf`, the quests that hand it out. A reward quest that itself waits on the item's quest would close a
 * loop: it is left out and listed in `cycles`.
 */
function startItems(out, store, win, cycles) {
  for (const [itemId, s] of store.item ?? new Map()) {
    const item = out.item.get(itemId);
    const handed = handedStartItem(s);
    const quest = handed && out.quest.get(handed.questId);
    if (!item || !quest) continue;
    if (![1, 2, 3].some((i) => list(at(quest.startedBy, i)).length)) {
      quest.startedBy = win('quest', 'startedBy', { 3: [itemId] });
      if (!positive(item.startQuest)) item.startQuest = handed.questId;
    }
    if (
      !list(at(quest.startedBy, 3)).includes(itemId) ||
      ITEM_SOURCE_FIELDS.some((f) => list(item[f]).length)
    )
      continue;
    const rewards = handed.rewards.filter((id) => {
      const reward = out.quest.get(id);
      if (!reward) return false;
      const loops = [...list(reward.preQuestSingle), ...list(reward.preQuestGroup)].includes(
        handed.questId,
      );
      if (loops) cycles.push({ item: itemId, quest: handed.questId, reward: id });
      return !loops;
    });
    if (rewards.length) item.rewardOf = win('item', 'rewardOf', rewards);
  }
}

/**
 * The ids each kind ships: every quest and NPC (any NPC can be asked for by id); the objects a quest, a quest item or
 * `extraObjectIds` names, and those named in OBJECT_NAMES; the items a quest names, that start a quest or that a vendor
 * sells. Everything else QuestieDB holds no QuestSource method reads.
 */
function keptIds(rows, extraObjectIds) {
  const objects = new Set(extraObjectIds),
    items = new Set();
  for (const r of rows.quest.values()) {
    const o = r.objectives,
      sb = r.startedBy,
      fb = r.finishedBy;
    for (const x of list(at(o, 2))) objects.add(at(x, 1));
    for (const x of list(at(sb, 2))) objects.add(x);
    for (const x of list(at(fb, 2))) objects.add(x);
    for (const x of list(at(o, 3))) items.add(at(x, 1));
    for (const x of list(at(o, 6))) items.add(at(x, 3));
    for (const x of list(at(sb, 3))) items.add(x);
    items.add(r.sourceItemId);
    for (const x of list(r.requiredSourceItems)) items.add(x);
  }
  for (const [id, r] of rows.item) {
    if (positive(r.startQuest) || list(r.vendors).length) items.add(id);
  }
  for (const id of [...items]) for (const x of list(rows.item.get(id)?.itemDrops)) items.add(x);
  for (const id of items) for (const x of list(rows.item.get(id)?.objectDrops)) objects.add(x);
  for (const [id, r] of rows.object) if (OBJECT_NAMES.includes(r.name)) objects.add(id);
  return {
    quest: new Set(rows.quest.keys()),
    npc: new Set(rows.npc.keys()),
    object: objects,
    item: items,
  };
}

const same = (a, b) => JSON.stringify(a ?? null) === JSON.stringify(b ?? null);

/**
 * QuestieDB's rows for each faction (readQuestieFaction) and the vetted store (`store`: kind -> Map<id, record>) as the
 * quests domain: { rows, skipped, base, factions, stats, cycles, first, npcFlags, drops }. `base` holds kind -> Map<id, row>
 * of the values both factions agree on; `factions[faction]` kind -> Map<id, { field: value }> the values only that
 * faction has (QuestieDB applies faction fixes); `places` false leaves out questMaps' startMaps and endMaps. `rows` lists the quest ids; `stats` counts store wins per field;
 * `cycles` the start items whose reward quest waits on their own quest (startItems).
 */
export function compileQuests({
  factions,
  store = {},
  areaToMap = new Map(),
  extraObjectIds = [],
  entrances = new Map(),
  places = true,
  cleanNames = true,
}) {
  const names = Object.keys(factions);
  const stats = {};
  const cycles = [];
  const perFaction = Object.fromEntries(
    names.map((f, i) => [
      f,
      factionRows(factions[f], {
        store,
        areaToMap,
        stats: i === 0 ? stats : {},
        entrances,
        cycles: i === 0 ? cycles : [],
        places,
        cleanNames,
      }),
    ]),
  );
  const kept = names.map((f) => keptIds(perFaction[f], extraObjectIds));
  const base = {},
    delta = Object.fromEntries(names.map((f) => [f, {}]));
  for (const kind of KINDS) {
    base[kind] = new Map();
    for (const f of names) delta[f][kind] = new Map();
    const ids = new Set(
      kept
        .flatMap((k) => [...k[kind]])
        .filter((id) => names.some((f) => perFaction[f][kind].has(id))),
    );
    for (const id of [...ids].sort((a, b) => a - b)) {
      const rows = names.map((f) =>
        kept[names.indexOf(f)][kind].has(id) ? perFaction[f][kind].get(id) : undefined,
      );
      if (rows.every(Boolean)) {
        const row = {};
        for (const field of FIELDS[kind]) {
          if (rows.every((r) => same(r[field], rows[0][field]))) row[field] = rows[0][field];
          else
            names.forEach((f, i) => {
              if (rows[i][field] != null)
                (delta[f][kind].get(id) ?? delta[f][kind].set(id, {}).get(id))[field] =
                  rows[i][field];
            });
        }
        base[kind].set(id, row);
      } else {
        names.forEach((f, i) => {
          if (rows[i]) delta[f][kind].set(id, { ...rows[i] });
        });
      }
    }
  }
  const first = factions[names[0]].first ?? {};
  const drops = new Map();
  for (const [item, byNpc] of entries(factions[names[0]].drops))
    drops.set(Number(item), new Map(entries(byNpc).map(([n, r]) => [Number(n), r])));
  for (const [npcId, record] of store.npc ?? new Map()) {
    const loot = storeWinner(record, 'loot');
    if (!Array.isArray(loot)) continue;
    for (const { itemId, chance } of loot) {
      const byNpc = drops.get(itemId);
      if (byNpc && typeof chance === 'number' && chance > 0) {
        byNpc.set(npcId, chance);
        stats['drop.rate'] = (stats['drop.rate'] ?? 0) + 1;
      }
    }
  }
  return {
    rows: [...base.quest.keys(), ...names.flatMap((f) => [...delta[f].quest.keys()])].filter(
      (id, i, a) => a.indexOf(id) === i,
    ),
    skipped: 0,
    base,
    factions: delta,
    stats,
    cycles,
    first,
    npcFlags: factions[names[0]].npcFlags ?? {},
    drops,
  };
}

const luaKey = (k) =>
  typeof k === 'number' ? `[${k}]` : /^[A-Za-z_][A-Za-z0-9_]*$/.test(k) ? k : `[${luaString(k)}]`;
const luaString = (s) =>
  `"${s.replace(/[\\"]/g, '\\$&').replace(/\n/g, '\\n').replace(/\r/g, '\\r')}"`;

/** A JSON-shaped value as a Lua literal: an array with its holes as nil, an object with numeric-looking keys as numbers. */
export function luaValue(v) {
  if (v == null) return 'nil';
  if (typeof v === 'string') return luaString(v);
  if (typeof v === 'number') return Number.isFinite(v) ? String(v) : 'nil';
  if (typeof v === 'boolean') return String(v);
  if (Array.isArray(v)) {
    let end = v.length;
    while (end > 0 && v[end - 1] == null) end -= 1;
    return `{${v.slice(0, end).map(luaValue).join(',')}}`;
  }
  return `{${Object.entries(v)
    .filter(([, x]) => x != null)
    .map(([k, x]) => `${luaKey(/^-?\d+$/.test(k) ? Number(k) : k)}=${luaValue(x)}`)
    .join(',')}}`;
}

const rowLua = (kind, row) => luaValue(FIELDS[kind].map((f) => row[f]));
const sparseLua = (kind, row) =>
  `{${FIELDS[kind]
    .map((f, i) => (row[f] != null ? `[${i + 1}]=${luaValue(row[f])}` : null))
    .filter(Boolean)
    .join(',')}}`;

export function renderQuestsLua(_rows, { base, factions, first, npcFlags, drops }) {
  const lines = [
    '-- Generated by tools/data.mjs from the vetted Forever store and QuestieDB. Do not edit; rerun the tool.',
    '-- Each row is the source of a Lua table, loaded when first read; fields[kind] names its positions. spawns and',
    '-- waypoints are { [uiMapId] = packed } (a waypoint list',
    `-- of packed paths), each point four digits (base ${DIGITS.length}, digits): x then y in tenths of a map percent plus offset.`,
    '-- factions[faction][kind][id] holds the fields whose value differs by faction, by position.',
    'TauracleData.quests = {',
    `digits = ${luaString(DIGITS)},`,
    `offset = ${OFFSET},`,
    `fields = ${luaValue(FIELDS)},`,
    `first = ${luaValue(Object.fromEntries(entries(first).map(([k, ids]) => [k, Object.fromEntries(entries(ids).filter(([, on]) => on === true))])))},`,
    `npcFlags = ${luaValue(npcFlags)},`,
    'drops = {',
    ...[...drops]
      .filter(([, m]) => m.size)
      .map(([item, m]) => `[${item}]={${[...m].map(([n, r]) => `[${n}]=${r}`).join(',')}},`),
    '},',
  ];
  for (const kind of KINDS) {
    lines.push(`${kind} = {`);
    for (const [id, row] of base[kind]) lines.push(`[${id}]=${luaString(rowLua(kind, row))},`);
    lines.push('},');
  }
  lines.push('factions = {');
  for (const [faction, kinds] of Object.entries(factions)) {
    lines.push(`${faction} = {`);
    for (const kind of KINDS)
      lines.push(
        `${kind} = {`,
        ...[...kinds[kind]].map(([id, row]) => `[${id}]=${sparseLua(kind, row)},`),
        '},',
      );
    lines.push('},');
  }
  lines.push('},', '}', '');
  return lines.join('\n');
}

const QUEST_ITEM_CLASS = 12;
const STORE_PATHS = [
  'name',
  'level',
  'minLevel',
  'class',
  'spawns',
  'loot',
  'sources',
  'objectives',
  'extra.xp',
  'extra.envChangeLines',
  'extra.startQuestId',
  'extra.wants',
  'extra.zone',
  'faction',
];
const CONFLICT_PATHS = new Set(['level', 'minLevel', 'spawns', 'objectives']);

/** The store's records of `type` as Map<id, record>, each cut to the STORE_PATHS fields; empty without the file. */
export async function storeRecords(storeDir, type) {
  const path = join(storeDir, `${type}.jsonl`);
  const out = new Map();
  if (!existsSync(path)) return out;
  for await (const r of readJsonl(path)) {
    const fields = {},
      sources = {},
      unresolved = {};
    for (const p of STORE_PATHS) {
      const value = p.split('.').reduce((v, k) => (v == null ? undefined : v[k]), r.fields);
      if (value !== undefined) {
        const parts = p.split('.');
        let target = fields;
        for (let i = 0; i < parts.length - 1; i += 1) {
          target[parts[i]] ??= {};
          target = target[parts[i]];
        }
        target[parts.at(-1)] = value;
      }
      if (r.sources?.[p]) sources[p] = r.sources[p];
      if (r.unresolved && Object.hasOwn(r.unresolved, p)) unresolved[p] = true;
    }
    const conflicts = (r.conflicts ?? []).filter((c) => CONFLICT_PATHS.has(c.field));
    if (Object.keys(sources).length)
      out.set(r.id, { fields, sources, unresolved, ...(conflicts.length && { conflicts }) });
  }
  return out;
}

/**
 * The quests domain from QuestieDB under `addonsDir` and the store at `storeDir`: compileQuests' result, or null
 * without a QuestieDB that loads. `zoneRows` (compileZones) maps areas to uiMaps; `factions` the faction names to load.
 */
export async function buildQuests({
  storeDir,
  addonsDir,
  zoneRows,
  factionNames,
  extraObjectIds = [],
  log = () => {},
}) {
  if (!addonsDir || !existsSync(join(addonsDir, 'QuestieDB'))) return null;
  const factions = {};
  for (const f of factionNames) {
    const started = Date.now();
    try {
      factions[f] = await readQuestieFaction(addonsDir, f);
    } catch (error) {
      log(`questiedb faction=${f} did not load: ${error.message.split('\n')[0]}`);
      return null;
    }
    log(
      `questiedb=${factions[f].build} faction=${f} quests=${Object.keys(factions[f].quest).length} npcs=${Object.keys(factions[f].npc).length} ms=${Date.now() - started}`,
    );
  }
  const store = {};
  for (const kind of KINDS) store[kind] = await storeRecords(storeDir, kind);
  const areaToMap = new Map(zoneRows.filter((r) => r[1]).map((r) => [r[0], r[1]]));
  const compiled = compileQuests({
    factions,
    store,
    areaToMap,
    extraObjectIds,
    entrances: readEntrances(),
  });
  for (const c of compiled.cycles)
    log(
      `start item ${c.item} of quest ${c.quest}: reward quest ${c.reward} waits on quest ${c.quest}, so it is not where the item is had`,
    );
  return compiled;
}

export function readEntrances(path = join(repoRoot, 'data', 'overrides', 'entrances.json')) {
  if (!existsSync(path)) return new Map();
  return new Map(
    Object.entries(JSON.parse(readFileSync(path, 'utf8')).areas ?? {}).map(([area, a]) => [
      Number(area),
      a.points,
    ]),
  );
}
