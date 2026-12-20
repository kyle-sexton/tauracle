/**
 * Loads the installed QuestieDB in wasmoon the way the game loads it (its Forever TOC's files in order, its corrections
 * applied for one faction) and runs Tauracle's own quest dump over it (Sources/Quests/Port.lua, Sources/QuestieDB/Adapter.lua,
 * Features/Quests/Dump.lua), writing data/quests/<faction>/<uiMapId>.json without the game, once per faction: QuestieDB
 * applies its faction fixes at load, so the factions' rows differ. Usage:
 *   node tools/questie.mjs [--faction Horde|Alliance] [--out data/quests] [--addons <AddOns>]
 *                          [--data-addon <Tauracle_Data folder>] [--plan <Generated/Plan.lua>]
 *   node tools/questie.mjs --compare <in-game dump folder> [--out <headless folder>]
 * Without --faction every faction is written. The rows are QuestieDB's own; --plan lays the aggregated quest data over
 * them as the addon does in game (route.mjs and consensus.mjs apply data/overrides themselves). A file whose rows are
 * unchanged is not rewritten; map files left directly in --out by the single-folder layout are removed.
 * --compare prints, per field, how the headless rows differ from an in-game dump (tools/snapshot.mjs --all).
 */
import { existsSync, readdirSync, readFileSync, rmSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { isDeepStrictEqual, parseArgs } from 'node:util';
import { inflateRawSync, inflateSync } from 'node:zlib';
import { addonRoot, loadConfig, repoRoot, tocInterface } from './config.mjs';
import { tocMetadata } from './forever/extract/lib.mjs';
import { createEngine, globalAsJson } from './lua.mjs';
import { FACTIONS, questDataDir } from './route.mjs';
import { questRows, writeQuestData } from './snapshot.mjs';

export const TOC = 'QuestieDB_Forever.toc';

/**
 * The WoW API QuestieDB reads while it loads, as headless stand-ins. GetBuildInfo answers as the client of the
 * addon's TOC; UnitFactionGroup and UnitClassBase as the chosen character (QuestieDB's correction files pick a
 * faction's fixes with them); GetLocale enUS; C_AddOns.GetAddOnMetadata reads the TOC; C_EncodingUtil is Base64,
 * CBOR (RFC 8949) and deflate. `bit`, `unpack` and `loadstring` are the Lua 5.1 names the game has and Lua 5.4 lacks.
 * Every other undefined global read lands in __missing.
 */
const STUBS = String.raw`
unpack = table.unpack
loadstring = load
local function int(n) return math.tointeger(n) or error("bit: " .. tostring(n) .. " is not an integer", 2) end
bit = {
  band = function(a, b) return int(a) & int(b) end,
  bor = function(a, b) return int(a) | int(b) end,
  bxor = function(a, b) return int(a) ~ int(b) end,
}
GetBuildInfo = function() return ("%d.%d.%d"):format(__interface // 10000, __interface // 100 % 100, __interface % 100), "0", "", __interface end
UnitFactionGroup = function() return __faction, __faction end
UnitClassBase = function() return __class end
GetLocale = function() return "enUS" end
C_AddOns = { GetAddOnMetadata = function(addon, key) return __metadata(addon, key) end }

local B64 = {}
local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
for i = 1, 64 do B64[alphabet:byte(i)] = i - 1 end
local char, concat, unpackBytes = string.char, table.concat, string.unpack

local function decodeBase64(s)
  local out, n = {}, 0
  local bits, count = 0, 0
  for i = 1, #s do
    local v = B64[s:byte(i)]
    if v then
      bits, count = ((bits << 6) | v) & 0xFFFFFF, count + 6
      if count >= 8 then
        count = count - 8
        n = n + 1
        out[n] = char((bits >> count) & 255)
      end
    end
  end
  return concat(out)
end

-- The game's Lua 5.1 has one number type: a whole float is the integer it equals.
local function number(v)
  if v == math.floor(v) and v > -2^53 and v < 2^53 then return math.tointeger(v) end
  return v
end

local function half(h)
  local exp, mant = (h >> 10) & 31, h & 1023
  local v
  if exp == 0 then v = mant * 2.0^-24
  elseif exp == 31 then v = mant == 0 and math.huge or 0/0
  else v = (mant + 1024) * 2.0^(exp - 25) end
  return (h & 32768) ~= 0 and -v or v
end

local function deserializeCbor(s)
  local pos = 1
  local function length(info)
    if info < 24 then return info end
    local fmt = ({ [24] = ">I1", [25] = ">I2", [26] = ">I4", [27] = ">i8" })[info]
    if not fmt then error("CBOR length code " .. info) end
    local v
    v, pos = unpackBytes(fmt, s, pos)
    return v
  end
  local item
  item = function()
    local head = s:byte(pos)
    pos = pos + 1
    local major, info = head >> 5, head & 31
    if major == 7 then
      if info == 20 then return false end
      if info == 21 then return true end
      if info == 22 or info == 23 then return nil end
      local v
      if info == 25 then v, pos = unpackBytes(">I2", s, pos) return number(half(v)) end
      if info == 26 then v, pos = unpackBytes(">f", s, pos) return number(v) end
      if info == 27 then v, pos = unpackBytes(">d", s, pos) return number(v) end
      error("CBOR simple value " .. info)
    end
    local n = length(info)
    if major == 0 then return n end
    if major == 1 then return -1 - n end
    if major == 2 or major == 3 then
      local v = s:sub(pos, pos + n - 1)
      pos = pos + n
      return v
    end
    if major == 4 then
      local t = {}
      for i = 1, n do t[i] = item() end
      return t
    end
    if major == 5 then
      local t = {}
      for _ = 1, n do
        local k = item()
        t[k] = item()
      end
      return t
    end
    return item()
  end
  return item()
end

local function hex(s) return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end)) end
local function unhex(s) return (s:gsub("..", function(h) return char(tonumber(h, 16)) end)) end

C_EncodingUtil = {
  DecodeBase64 = decodeBase64,
  DeserializeCBOR = deserializeCbor,
  DecompressString = function(bytes) return unhex(__inflate(hex(bytes))) end,
}

__missing = {}
setmetatable(_G, { __index = function(_, k)
  __missing[k] = (__missing[k] or 0) + 1
  return nil
end })
`;

const luaString = (s) => {
  let eq = '';
  while (s.includes(`]${eq}]`)) eq += '=';
  return `[${eq}[${s}]${eq}]`;
};

/** The Lua files a TOC loads, in order, as paths relative to its folder. */
export const tocFiles = (toc) =>
  toc
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter((l) => l && !l.startsWith('#'))
    .map((l) => l.replaceAll('\\', '/'));

export async function run(lua, file, name, ...args) {
  await lua.doString(
    `assert(load(${luaString(readFileSync(file, 'utf8'))}, ${luaString(`@${name}`)}))(${args.join(', ')})`,
  );
}

/** A wasmoon engine with the WoW API stand-ins of STUBS installed; `metadata` answers C_AddOns.GetAddOnMetadata. */
export async function stubEngine({
  metadata = () => undefined,
  faction = FACTIONS[0],
  className = 'DRUID',
} = {}) {
  const lua = await createEngine();
  lua.global.set('__metadata', metadata);
  lua.global.set('__inflate', (hex) => {
    const bytes = Buffer.from(hex, 'hex');
    let raw;
    try {
      raw = inflateSync(bytes);
    } catch {
      raw = inflateRawSync(bytes);
    }
    return raw.toString('hex');
  });
  lua.global.set('__interface', tocInterface());
  lua.global.set('__faction', faction);
  lua.global.set('__class', className);
  await lua.doString(STUBS);
  return lua;
}

/**
 * A wasmoon engine holding QuestieDB loaded from `addonsDir`/QuestieDB as `faction` (and `className`) in the Forever
 * client: LibQuestieDB (also TauracleQuestieDB) with every QuestieDB correction applied. Resolves { lua, build, missing },
 * `missing` the undefined globals QuestieDB read while loading ({ <name>: reads }). Close the engine when done.
 */
/** The installed QuestieDB's toc Version, or null. */
export const questieVersion = (addonsDir) =>
  tocMetadata(readFileSync(join(addonsDir, 'QuestieDB', TOC), 'utf8')).get('Version') ?? null;

export async function loadQuestieDB(addonsDir, { faction, className = 'DRUID' } = {}) {
  if (!FACTIONS.includes(faction))
    throw new Error(`QuestieDB loads for one of ${FACTIONS.join(', ')}, not ${faction}`);
  const dir = join(addonsDir, 'QuestieDB');
  const toc = readFileSync(join(dir, TOC), 'utf8');
  const meta = tocMetadata(toc);
  const lua = await stubEngine({
    metadata: (addon, key) => (addon === 'QuestieDB' ? meta.get(key) : undefined),
    faction,
    className,
  });
  await lua.doString('__questiedb = {}');
  for (const file of tocFiles(toc))
    await run(lua, join(dir, file), `QuestieDB/${file}`, '"QuestieDB"', '__questiedb');
  await lua.doString('TauracleQuestieDB = LibQuestieDB');
  const missing = await globalAsJson(lua, '__missing');
  return { lua, build: meta.get('Version') ?? null, missing };
}

export const TAURACLE_FILES = ['Core/Boot.lua', 'Core/ClientApi/Base.lua'];
export const SOURCE_FILES = [
  'Sources/Quests/Port.lua',
  'Sources/QuestieDB/Adapter.lua',
  'Sources/TauracleData/Adapter.lua',
  'Features/Quests/Dump.lua',
];

const HOST = String.raw`
__tauracle_said, __tauracle_errors, __tauracle_frames = {}, {}, {}
local ns = __tauracle
local api = ns.ClientApi
api.Global = function(name) return rawget(_G, name) end
api.After = function(_, fn) __tauracle_frames[#__tauracle_frames + 1] = fn end
api.Now = function() return 0 end
api.OnError = function(where, message) __tauracle_errors[#__tauracle_errors + 1] = where .. ": " .. message end
ns.Notices = { Say = function(_, text) __tauracle_said[#__tauracle_said + 1] = text end }
ns.Events = { On = function() end }
`;

const SOURCES = String.raw`
local ns = __tauracle
local port = ns.SourceAdapters.QuestieDB.provides.QuestSource
__tauracle_quests = port
ns.Sources = { Ask = function(_, portName, method, ...)
  if portName ~= "QuestSource" then return nil end
  local value = port[method](port, ...)
  return value ~= nil and { value = value } or nil
end }
`;

/**
 * Loads Tauracle's QuestieDB adapter and quest dump into an engine from loadQuestieDB, as the game loads them:
 * `plan` the Generated/Plan.lua whose aggregated quest data the adapter lays over QuestieDB's (null for none),
 * `dataAddon` the Tauracle_Data folder whose zone table maps QuestieDB areas to maps (null: no quest gets a point).
 * Sets the global __tauracle_quests to the adapter's QuestSource port.
 */
export async function loadAdapter(
  lua,
  { plan = null, dataAddon = null, tauracleDir = join(addonRoot, 'Tauracle') } = {},
) {
  await lua.doString('__tauracle = {}');
  for (const file of TAURACLE_FILES)
    await run(lua, join(tauracleDir, file), `Tauracle/${file}`, '"Tauracle"', '__tauracle');
  await lua.doString(HOST);
  if (plan) await run(lua, plan, 'Tauracle/Generated/Plan.lua', '"Tauracle"', '__tauracle');
  if (dataAddon)
    for (const file of ['Begin.lua', 'Zones.lua', 'End.lua'])
      await run(lua, join(dataAddon, file), `Tauracle_Data/${file}`, '"Tauracle_Data"', '{}');
  for (const file of SOURCE_FILES)
    await run(lua, join(tauracleDir, file), `Tauracle/${file}`, '"Tauracle"', '__tauracle');
  await lua.doString(SOURCES);
}

const DRIVER = String.raw`
local frames = __tauracle_frames
__tauracle.QuestDump:Start()
local i = 1
while frames[i] do
  frames[i]()
  frames[i] = false
  i = i + 1
end
`;

/**
 * TauracleDump as the game writes it after /taur dump quests all, from QuestieDB loaded headlessly:
 * { dump, build, missing, errors } (loadQuestieDB, loadAdapter for `plan` and `dataAddon`).
 */
export async function headlessDump({
  addonsDir,
  dataAddon = join(addonRoot, 'Tauracle_Data'),
  plan = null,
  faction,
  tauracleDir,
}) {
  if (!existsSync(join(dataAddon, 'Zones.lua')))
    throw Object.assign(new Error(`no zone table at ${dataAddon}: run node tools/data.mjs`), {
      code: 'NO_ZONES',
    });
  const { lua, build, missing } = await loadQuestieDB(addonsDir, { faction });
  try {
    await loadAdapter(lua, { plan, dataAddon, tauracleDir });
    await lua.doString(DRIVER);
    const dump = await globalAsJson(lua, 'TauracleDump');
    const errors = await globalAsJson(lua, '__tauracle_errors');
    return { dump, build, missing, errors: Array.isArray(errors) ? errors : [] };
  } finally {
    lua.global.close();
  }
}

const DATA_SOURCES = String.raw`
local ns = __tauracle
ns.ClientApi.PlayerFaction = function() return __faction end
local port = ns.SourceAdapters.TauracleData.provides.QuestSource
__tauracle_quests = port
ns.Sources = { Ask = function(_, portName, method, ...)
  if portName ~= "QuestSource" then return nil end
  local value = port[method](port, ...)
  return value ~= nil and { value = value } or nil
end }
`;

const GIVERS = String.raw`
local dump, port = TauracleDump, __tauracle_quests
local function add(id)
  if dump.npcs[id] then return end
  local row = port:Npc(id)
  if not (row and #row.points > 0) then return end
  dump.npcs[id] = row
  local seen = {}
  for _, p in ipairs(row.points) do
    if not seen[p.uiMapId] then
      seen[p.uiMapId] = true
      local entry = dump.maps[p.uiMapId] or { quests = {}, npcs = {} }
      dump.maps[p.uiMapId] = entry
      entry.npcs[#entry.npcs + 1] = id
    end
  end
end
local ids = {}
for _, q in pairs(dump.quests) do
  for _, id in ipairs(q.starters or {}) do ids[id] = true end
  for _, id in ipairs(q.finishers or {}) do ids[id] = true end
  for _, o in ipairs(q.objectives or {}) do for _, id in ipairs(o.npcs or {}) do ids[id] = true end end
end
local sorted = {}
for id in pairs(ids) do sorted[#sorted + 1] = id end
table.sort(sorted)
for _, id in ipairs(sorted) do add(id) end
local lib = port.lib()
dump.objects = {}
for _, id in ipairs(lib.Object.GetAllIds()) do
  local points, spawns, maps = {}, lib.Object.Get(id, "spawns") or {}, {}
  for uiMapId in pairs(spawns) do maps[#maps + 1] = uiMapId end
  table.sort(maps)
  for _, uiMapId in ipairs(maps) do
    local list = spawns[uiMapId]
    local stride = math.max(1, math.ceil(#list / 20))
    for i = 1, #list, stride do
      local p = list[i]
      if p[1] ~= 0 or p[2] ~= 0 then points[#points + 1] = { uiMapId = uiMapId, x = p[1] / 100, y = p[2] / 100 } end
    end
  end
  if #points > 0 then
    dump.objects[id] = { id = id, name = lib.Object.Get(id, "name"), points = points }
    local seen = {}
    for _, p in ipairs(points) do
      if not seen[p.uiMapId] then
        seen[p.uiMapId] = true
        local entry = dump.maps[p.uiMapId] or { quests = {}, npcs = {} }
        dump.maps[p.uiMapId] = entry
        entry.objects = entry.objects or {}
        entry.objects[#entry.objects + 1] = id
      end
    end
  end
end
`;

export async function tauracleDataRows({
  dataAddon = join(addonRoot, 'Tauracle_Data'),
  faction,
  tauracleDir = join(addonRoot, 'Tauracle'),
  plan = join(tauracleDir, 'Generated', 'Plan.lua'),
}) {
  for (const file of ['Zones.lua', 'Quests.lua']) {
    if (!existsSync(join(dataAddon, file)))
      throw Object.assign(new Error(`no ${file} at ${dataAddon}: run node tools/data.mjs`), {
        code: 'NO_DATA',
      });
  }
  if (!existsSync(plan))
    throw Object.assign(new Error(`no ${plan}: run node tools/plan.mjs`), { code: 'NO_DATA' });
  const lua = await stubEngine({ faction });
  try {
    await lua.doString('__tauracle = {}');
    for (const file of TAURACLE_FILES)
      await run(lua, join(tauracleDir, file), `Tauracle/${file}`, '"Tauracle"', '__tauracle');
    await lua.doString(HOST);
    await run(lua, plan, 'Tauracle/Generated/Plan.lua', '"Tauracle"', '__tauracle');
    for (const file of ['Begin.lua', 'Zones.lua', 'Quests.lua', 'End.lua'])
      await run(lua, join(dataAddon, file), `Tauracle_Data/${file}`, '"Tauracle_Data"', '{}');
    for (const file of [
      'Sources/Quests/Port.lua',
      'Sources/TauracleData/Adapter.lua',
      'Sources/TauracleData/Quests.lua',
      'Features/Quests/Dump.lua',
    ]) {
      await run(lua, join(tauracleDir, file), `Tauracle/${file}`, '"Tauracle"', '__tauracle');
    }
    await lua.doString(DATA_SOURCES);
    await lua.doString(DRIVER);
    await lua.doString(GIVERS);
    const dump = await globalAsJson(lua, 'TauracleDump');
    const errors = await globalAsJson(lua, '__tauracle_errors');
    if (Array.isArray(errors) && errors.length)
      throw new Error(`the Tauracle_Data quest dump failed: ${errors[0]}`);
    return questRows(dump).sort((a, b) => `${a.uiMapId}.json`.localeCompare(`${b.uiMapId}.json`));
  } finally {
    lua.global.close();
  }
}

export const CAUSES = Object.freeze({
  float:
    'a number differs below 1e-9: the last binary digit of a quotient as the client writes it to SavedVariables',
  order:
    "the same points in another order: pairs() over a spawn or waypoint table of several areas visits them in hash order, which differs between the client's Lua 5.1 and wasmoon's Lua 5.4",
});
const PRECISION = 1e9;

const rounded = (v) =>
  typeof v === 'number' && !Number.isInteger(v)
    ? Math.round(v * PRECISION) / PRECISION
    : Array.isArray(v)
      ? v.map(rounded)
      : v && typeof v === 'object'
        ? Object.fromEntries(Object.entries(v).map(([k, x]) => [k, rounded(x)]))
        : v;
const isPlaced = (x) =>
  x &&
  typeof x === 'object' &&
  !Array.isArray(x) &&
  Number.isFinite(x.uiMapId) &&
  ('x' in x || 'points' in x);
const unordered = (v) =>
  Array.isArray(v)
    ? v.length && v.every(isPlaced)
      ? v.map((x) => JSON.stringify(unordered(x))).sort()
      : v.map(unordered)
    : v && typeof v === 'object'
      ? Object.fromEntries(Object.entries(v).map(([k, x]) => [k, unordered(x)]))
      : v;

/** How two values of one field differ: null (equal), 'float', 'order' (CAUSES) or 'value'. */
export function difference(a, b) {
  if (isDeepStrictEqual(a, b)) return null;
  const ra = rounded(a),
    rb = rounded(b);
  if (isDeepStrictEqual(ra, rb)) return 'float';
  return isDeepStrictEqual(unordered(ra), unordered(rb)) ? 'order' : 'value';
}

const mapFiles = (dir) =>
  readdirSync(dir)
    .filter((f) => /^\d+\.json$/.test(f))
    .sort((a, b) => parseInt(a, 10) - parseInt(b, 10));

/**
 * Two data/quests folders compared per map, row (quest or NPC, by id) and field: { maps, rows, fields, unexplained }.
 * `fields` counts { '<quests|npcs>.<field>': { float, order } }; `unexplained` lists every other difference
 * ({ map, kind, id?, field?, actual?, expected? }): a map, a row or a field only one side has, or a value that differs.
 */
export function compareQuestDirs(actualDir, expectedDir) {
  const result = { maps: 0, rows: 0, fields: {}, unexplained: [] };
  const actualMaps = mapFiles(actualDir),
    expectedMaps = mapFiles(expectedDir);
  for (const map of [
    ...actualMaps.filter((f) => !expectedMaps.includes(f)),
    ...expectedMaps.filter((f) => !actualMaps.includes(f)),
  ])
    result.unexplained.push({ map, kind: 'map' });
  for (const map of actualMaps.filter((f) => expectedMaps.includes(f))) {
    result.maps += 1;
    const actual = JSON.parse(readFileSync(join(actualDir, map), 'utf8'));
    const expected = JSON.parse(readFileSync(join(expectedDir, map), 'utf8'));
    for (const kind of ['quests', 'npcs']) {
      const rows = new Map((expected[kind] ?? []).map((r) => [r.id, r]));
      const ids = (actual[kind] ?? []).map((r) => r.id);
      for (const id of [
        ...ids.filter((id) => !rows.has(id)),
        ...[...rows.keys()].filter((id) => !ids.includes(id)),
      ])
        result.unexplained.push({ map, kind, id });
      if (
        !isDeepStrictEqual(
          ids.filter((id) => rows.has(id)),
          [...rows.keys()].filter((id) => ids.includes(id)),
        )
      )
        result.unexplained.push({ map, kind, field: '(row order)' });
      for (const a of actual[kind] ?? []) {
        const e = rows.get(a.id);
        if (!e) continue;
        result.rows += 1;
        for (const field of new Set([...Object.keys(a), ...Object.keys(e)])) {
          const how = difference(a[field], e[field]);
          if (!how) continue;
          if (how === 'value') {
            result.unexplained.push({
              map,
              kind,
              id: a.id,
              field,
              actual: a[field],
              expected: e[field],
            });
            continue;
          }
          const fieldKey = `${kind}.${field}`;
          result.fields[fieldKey] ??= { float: 0, order: 0 };
          result.fields[fieldKey][how] += 1;
        }
      }
    }
  }
  return result;
}

if (import.meta.main) {
  const { values } = parseArgs({
    options: {
      faction: { type: 'string' },
      out: { type: 'string' },
      addons: { type: 'string' },
      'data-addon': { type: 'string' },
      plan: { type: 'string' },
      compare: { type: 'string' },
    },
  });
  const out = resolve(values.out ?? join(repoRoot, 'data', 'quests'));
  if (values.compare) {
    const r = compareQuestDirs(out, resolve(values.compare));
    console.log(`maps=${r.maps} rows=${r.rows} unexplained=${r.unexplained.length}`);
    for (const [field, c] of Object.entries(r.fields).sort())
      console.log(`field=${field} float=${c.float} order=${c.order}`);
    for (const d of r.unexplained.slice(0, 50))
      console.log(`unexplained ${JSON.stringify(d).slice(0, 400)}`);
    if (r.unexplained.length) process.exitCode = 1;
  } else {
    const addonsDir = values.addons ?? join(loadConfig().wowRoot, 'Interface', 'AddOns');
    if (values.faction && !FACTIONS.includes(values.faction))
      throw new Error(`--faction is one of ${FACTIONS.join(', ')}`);
    for (const faction of values.faction ? [values.faction] : FACTIONS) {
      const started = Date.now();
      const dir = questDataDir(out, faction);
      const { dump, build, missing, errors } = await headlessDump({
        addonsDir,
        dataAddon: values['data-addon'] ? resolve(values['data-addon']) : undefined,
        plan: values.plan ? resolve(values.plan) : null,
        faction,
      });
      const written = writeQuestData(dump, dir, { prune: true });
      console.log(
        `questiedb=${build} faction=${faction} maps=${written.length} quests=${Object.keys(dump.quests ?? {}).length} npcs=${Object.keys(dump.npcs ?? {}).length} errors=${errors.length} ms=${Date.now() - started} out=${dir}`,
      );
      if (Object.keys(missing).length)
        console.log(`unstubbed globals read: ${Object.keys(missing).sort().join(', ')}`);
      for (const e of errors) console.error(`error ${e}`);
      if (errors.length) process.exitCode = 1;
    }
    for (const name of mapFiles(out)) rmSync(join(out, name));
  }
}
