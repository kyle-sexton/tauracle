import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { createEngine, globalAsJson } from '../tools/lua.mjs';
import { readForeverFacts } from '../tools/route.mjs';

export const root = join(import.meta.dirname, '..');
export const storeDir = join(root, 'data/forever/store');
export const aggregateFile = (faction) => join(root, `addon/Tauracle_Route${faction}/Aggregate.lua`);
const questDir = (faction) => join(root, 'data/quests', faction);

export const walkInputs = (faction) => [aggregateFile(faction), questDir(faction), join(storeDir, 'zone.jsonl')];

const XP_TO_LEVEL = [0, 400, 900, 1400, 2100, 2800, 3600, 4500, 5400, 6500, 7600, 8800, 10100, 11400, 12900, 14400, 16000, 17700, 19400,
  21300, 23200, 25200, 27300, 29400, 31700, 34000, 36400, 38900, 41400, 44300, 47400, 50800, 54500, 58600, 62800, 67100, 71600, 76100,
  80800, 85700, 90700, 95800, 101000, 106300, 111800, 117500, 123200, 129100, 135100, 141200, 147500, 153900, 160400, 167100, 173900,
  180800, 187900, 195000, 202300, 209800];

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
local state = {
  Done = function(_, q) return S.done[q] == true end,
  InLog = function(_, q) return S.inlog[q] == true end,
  Complete = function(_, q) return S.complete[q] == true end,
  Objective = function(_, q) return S.complete[q] == true end,
  Objectives = function(_, q) return OBJ[q] end,
  Level = function() return S.level end,
  Xp = function() return S.into, NEED[S.level] or 1 end,
  QuestLevel = function(_, q) return QL[q] end,
  Grey = function(_, q)
    local l, L = QL[q], S.level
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
local ctx = { class = class, race = race, faction = faction, game = "FOREVER", gender = "MALE", locale = "enUS", variant = "standard" }
local guard = 0
while S.level < stop and guard < 20000 do
  guard = guard + 1
  ctx.level, ctx.uiMapId = S.level, S.map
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
      S.map = step.point.uiMapId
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
export async function walkAggregate({ faction, race, cls, k = 2, start = 30, stop = 60, startMap, files = {} }) {
  const read = (rel) => files[rel] ?? readFileSync(join(root, rel), 'utf8');
  const levels = {};
  const objectives = {};
  for (const f of readdirSync(questDir(faction)).filter((x) => x.endsWith('.json'))) {
    for (const q of JSON.parse(readFileSync(join(questDir(faction), f), "utf8")).quests ?? []) {
      if (q.level > 0) levels[q.id] ??= q.level;
      objectives[q.id] ??= (q.objectives ?? []).length;
    }
  }
  const { continents } = await readForeverFacts(storeDir);
  const lua = await createEngine();
  try {
    lua.global.set('__xp', XP_TO_LEVEL);
    await lua.doString(`OBJ = {${Object.entries(objectives).map(([id, n]) => `[${id}]=${n}`).join(",")}}`);
    await lua.doString(`QL = {${Object.entries(levels).map(([id, l]) => `[${id}]=${l}`).join(',')}}`);
    await lua.doString(`__continent = {${[...continents].map(([id, c]) => `[${id}]=${c}`).join(',')}}`);
    await lua.doString(`__startMap = ${startMap}`);
    await lua.doString('NS = { Boot = { Step = function() end }, ClientApi = { MapContinent = function(id) return __continent[id] end } }');
    for (const rel of ['addon/Tauracle/Features/Route/Filter.lua', 'addon/Tauracle/Features/Route/Port.lua', 'addon/Tauracle/Sources/Aggregate/Adapter.lua']) {
      lua.global.set('__src', read(rel));
      await lua.doString(`assert(load(__src, "@${rel}"))("Tauracle", NS)`);
    }
    lua.global.set('__src', files.aggregate ?? readFileSync(aggregateFile(faction), 'utf8'));
    await lua.doString('local s = {}; assert(load(__src, "@Aggregate.lua"))("R", s); NS.GeneratedAggregate = s.GeneratedAggregate; __src = nil');
    lua.global.set('__args', [faction, race, cls, k, start, stop]);
    await lua.doString(WALK);
    return await globalAsJson(lua, '__walk');
  } finally {
    lua.global.close();
  }
}

export const missingWalk = (faction) => walkInputs(faction).filter((f) => !existsSync(f));
