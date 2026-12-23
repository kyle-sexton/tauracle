import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { createEngine, globalAsJson } from '../tools/lua.mjs';
import { defaultFrames } from '../tools/route-audit.mjs';
import { readForeverFacts } from '../tools/route.mjs';
import { XP_TO_LEVEL } from '../tools/route-bench.mjs';

export const root = join(import.meta.dirname, '..');
export const storeDir = join(root, 'data/forever/store');
export const aggregateFile = (faction) =>
  join(root, `addon/Tauracle_Route${faction}/Aggregate.lua`);
const questDir = (faction) => join(root, 'data/quests', faction);

export const walkInputs = (faction) => [
  aggregateFile(faction),
  questDir(faction),
  join(storeDir, 'zone.jsonl'),
];

const WALK = String.raw`
local faction, race, class, k, start, stop = __args[1], __args[2], __args[3], __args[4], __args[5], __args[6]
local Port, source = NS.RoutePort, NS.SourceAdapters.Aggregate.provides.RouteSource
local NEED = {} for i = 1, 59 do NEED[i] = __xp[i + 1] end
local function rulesXp(base, ql, pl)
  if not base or base <= 0 or not ql or ql <= 0 or pl >= 60 then return 0 end
  local m = math.max(5, math.min(10, 2 * (ql - pl) + 20))
  local xp = base * m / 10
  if xp <= 100 then xp = 5 * math.floor((xp + 2) / 5) elseif xp <= 500 then xp = 10 * math.floor((xp + 5) / 10)
  elseif xp <= 1000 then xp = 25 * math.floor((xp + 12) / 25) else xp = 50 * math.floor((xp + 25) / 50) end
  return math.floor(xp)
end
local base = {}
for _, g in ipairs(NS.GeneratedAggregate.factions[faction]) do
  for _, step in ipairs(g.steps) do
    for _, e in ipairs(step.elements) do
      local n = e.kind == "accept" and e.text and tonumber(string.match(e.text, "%((%d+) xp%)$"))
      if n then base[e.questId] = n end
    end
  end
end
local S = { done = {}, inlog = {}, complete = {}, level = start, into = 0, map = __startMap }
for q, l in pairs(QL) do if l < start then S.done[q] = true end end
NS.ClientApi.QuestLogIds = function()
  local ids = {}
  for q in pairs(S.inlog) do ids[#ids + 1] = q end
  return ids
end
NS.Sources = { Ask = function(_, _, _, q) return base[q] and { value = { xp = base[q], level = QL[q] } } or nil end }
local state = {
  Done = function(_, q) return S.done[q] == true end,
  InLog = function(_, q) return S.inlog[q] == true end,
  Complete = function(_, q) return S.complete[q] == true end,
  Objective = function(_, q) return S.complete[q] == true end,
  Objectives = function(_, q) return OBJ[q] end,
  Level = function() return S.level end,
  Xp = function() return S.into, NEED[S.level] or 1 end,
  QuestLevel = function(_, q) return QL[q] end,
  Gray = function(self, q) return self:GrayAt(q, S.level) end,
  GrayAt = function(_, q, L)
    local l = QL[q]
    if not l then return false end
    local range = L < 40 and (5 + math.floor(L / 10)) or (1 + math.floor(L / 5))
    return l < L - range
  end,
}
local out = { dry = 0, dryLevels = {}, crossings = 0, steps = 0, quests = 0, empty = 0, total = 0, kinds = {} }
for L = start, stop - 1 do out.total = out.total + NEED[L] end
local function gain(n)
  S.into = S.into + n
  while S.level < 60 and S.into >= NEED[S.level] do S.into = S.into - NEED[S.level]; S.level = S.level + 1 end
end
local ctx = { class = class, race = race, faction = faction, game = "FOREVER", gender = "MALE", locale = "enUS", variant = "standard", state = state }
local guard = 0
while S.level < stop and guard < 20000 do
  guard = guard + 1
  ctx.level, ctx.uiMapId, ctx.x, ctx.y = S.level, S.map, S.x, S.y
  local step = Port.Current(source:StepsFor(ctx), ctx, state)
  if not step then
    out.empty = out.empty + 1
    gain(NEED[S.level] - S.into)
  else
    out.steps = out.steps + 1
    if step.point and step.point.uiMapId then
      local before, after = __continent[S.map], __continent[step.point.uiMapId]
      if before and after and before ~= after then
        out.crossings = out.crossings + 1
        out.crossed = out.crossed or {}
        out.crossed[#out.crossed + 1] = S.level .. " " .. S.map .. ">" .. step.id .. " " .. step.elements[1].kind .. " " .. step.point.uiMapId
      end
      S.map, S.x, S.y = step.point.uiMapId, step.point.zx, step.point.zy
    end
    for _, e in ipairs(step.elements) do
      local st = Port.Element(e, ctx, state)
      if st == "open" or (st == "unfinished" and not e.skipIfIncomplete) then
        local q = e.questId
        out.kinds[e.kind] = (out.kinds[e.kind] or 0) + 1
        if e.kind == "accept" then S.inlog[q] = true
        elseif e.kind == "complete" or e.kind == "turnin" then
          if not S.complete[q] then S.complete[q] = true; gain(math.floor((k - 1) * (base[q] or 0))) end
          if e.kind == "turnin" then
            S.done[q], S.inlog[q] = true, nil
            out.quests = out.quests + 1
            gain(rulesXp(base[q], QL[q], S.level))
          end
        elseif e.kind == "xp" then
          local left = NEED[S.level] - S.into
          if out.dryLevels[#out.dryLevels] ~= S.level then out.dryLevels[#out.dryLevels + 1] = S.level end
          out.dry = out.dry + left
          gain(left)
        end
        break
      end
    end
  end
end
__walk = out
`;

/**
 * A model walk of the real aggregate route from `start` to `stop` through the real Sources/Aggregate/Adapter.lua and
 * Features/Route/Port.lua: every quest below `start` done, the player standing where the last step pointed, each
 * quest paying its QuestXP formula on turn-in and `k - 1` times its base XP in kills. Returns what share of the XP
 * came from the route's grind steps (`dry`), how often it showed nothing (`empty`) and how often it crossed continents.
 */
export async function walkAggregate({
  faction,
  race,
  cls,
  k = 2,
  start = 30,
  stop = 60,
  startMap,
  files = {},
}) {
  const read = (rel) => files[rel] ?? readFileSync(join(root, rel), 'utf8');
  const levels = {};
  const objectives = {};
  for (const f of readdirSync(questDir(faction)).filter((x) => x.endsWith('.json'))) {
    for (const q of JSON.parse(readFileSync(join(questDir(faction), f), 'utf8')).quests ?? []) {
      if (q.level > 0) levels[q.id] ??= q.level;
      objectives[q.id] ??= (q.objectives ?? []).length;
    }
  }
  const { continents } = await readForeverFacts(storeDir);
  const lua = await createEngine();
  try {
    lua.global.set('__xp', XP_TO_LEVEL);
    await lua.doString(
      `OBJ = {${Object.entries(objectives)
        .map(([id, n]) => `[${id}]=${n}`)
        .join(',')}}`,
    );
    await lua.doString(
      `QL = {${Object.entries(levels)
        .map(([id, l]) => `[${id}]=${l}`)
        .join(',')}}`,
    );
    await lua.doString(
      `__continent = {${[...continents].map(([id, c]) => `[${id}]=${c}`).join(',')}}`,
    );
    await lua.doString(`__startMap = ${startMap}`);
    const frames = defaultFrames();
    const rows = (frames?.ids() ?? [])
      .map((id) => [id, frames.map(id).frame])
      .filter(([, f]) => f?.inst !== undefined);
    await lua.doString(
      `__frame = {${rows.map(([id, f]) => `[${id}]={${f.minX},${f.maxX},${f.minY},${f.maxY},${f.inst}}`).join(',')}}`,
    );
    await lua.doString(`NS = { Boot = { Step = function() end }, ClientApi = {
      QuestLogIds = function() return {} end, MapContinent = function(id) return __continent[id] end, MapZone = function(id) return id end,
      MapToWorld = function(id, x, y)
        local f = __frame[id]
        if not (f and x and y) then return nil end
        return f[4] - x * (f[4] - f[3]), f[2] - y * (f[2] - f[1]), f[5]
      end } }`);
    for (const rel of [
      'addon/Tauracle/Features/Route/Filter.lua',
      'addon/Tauracle/Features/Route/Port.lua',
      'addon/Tauracle/Features/Quests/Rules.lua',
      'addon/Tauracle/Features/Route/Fill.lua',
      'addon/Tauracle/Sources/Aggregate/Adapter.lua',
    ]) {
      lua.global.set('__src', read(rel));
      await lua.doString(`assert(load(__src, "@${rel}"))("Tauracle", NS)`);
    }
    lua.global.set('__src', files.aggregate ?? readFileSync(aggregateFile(faction), 'utf8'));
    await lua.doString(
      'local s = {}; assert(load(__src, "@Aggregate.lua"))("R", s); NS.GeneratedAggregate = s.GeneratedAggregate; __src = nil',
    );
    lua.global.set('__args', [faction, race, cls, k, start, stop]);
    await lua.doString(WALK);
    return await globalAsJson(lua, '__walk');
  } finally {
    lua.global.close();
  }
}

export const missingWalk = (faction) => walkInputs(faction).filter((f) => !existsSync(f));
