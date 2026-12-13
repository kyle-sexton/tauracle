local _, ns = ...

local api = ns.ClientApi

local function data() return ns.GeneratedAggregate end

local continents = {}
local function continent(uiMapId)
  if uiMapId == nil then return nil end
  if continents[uiMapId] == nil then continents[uiMapId] = api.MapContinent(uiMapId) or false end
  return continents[uiMapId] or nil
end

local cached = {}

local function rankOf(guide, here)
  if guide.uiMapId == here then return 0 end
  local hereContinent = continent(here)
  if hereContinent and continent(guide.uiMapId) == hereContinent then return 1 end
  return 2
end

local function ordered(guides, here, level)
  local index, list = {}, {}
  for i, guide in ipairs(guides) do
    index[guide] = i
    if #guide.steps > 0 then list[#list + 1] = guide end
  end
  local function reached(guide) return level ~= nil and guide.from <= level end
  table.sort(list, function(a, b)
    local wa, wb = reached(a), reached(b)
    if wa ~= wb then return wa end
    local ra, rb = rankOf(a, here), rankOf(b, here)
    if wa and ra ~= rb then return ra < rb end
    if a.from ~= b.from then return a.from < b.from end
    if ra ~= rb then return ra < rb end
    return index[a] < index[b]
  end)
  return list
end

local grind = {}
for level = 2, 60 do
  local text = "Grind to level " .. level
  grind[#grind + 1] = { id = "Grind#" .. level, guide = "Grind", index = level, variant = "aggregate",
    elements = { { kind = "xp", level = level, text = text } }, guards = {}, warnings = {}, text = text }
end

local RouteSource = {}

RouteSource.ABILITY_LEVELS_PAST_BAND = 5

local function inWindow(guide, level)
  return level ~= nil and guide.from <= level and level <= guide.to + RouteSource.ABILITY_LEVELS_PAST_BAND
end

local live = {
  Done = function(_, questId) return api.IsQuestCompleted(questId) end,
  InLog = function(_, questId) return api.IsQuestInLog(questId) end,
}

local function begun(step, st)
  for _, questId in ipairs(step.chain or {}) do
    if st:Done(questId) or st:InLog(questId) then return true end
  end
  return false
end

local function begunAway(guides, here, level, st)
  local ids = {}
  for _, guide in ipairs(guides) do
    if inWindow(guide, level) and rankOf(guide, here) > 1 then
      for i, step in ipairs(guide.steps) do
        if step.ability and begun(step, st) then ids[#ids + 1] = guide.name .. "#" .. i end
      end
    end
  end
  table.sort(ids)
  return table.concat(ids, ",")
end

function RouteSource:StepsFor(ctx)
  local d = data()
  local guides = d and d.factions and d.factions[ctx.faction]
  if not guides or #guides == 0 then return nil end
  local st = ctx.state or live
  local key = tostring(ctx.faction) .. "|" .. tostring(ctx.uiMapId) .. "|" .. tostring(ctx.level)
    .. "|" .. begunAway(guides, ctx.uiMapId, ctx.level, st)
  if cached.data == d and cached.key == key then return cached.steps end
  local outlevelled, hoisted, rest, ahead = {}, {}, {}, {}
  for _, guide in ipairs(ordered(guides, ctx.uiMapId, ctx.level)) do
    local reached = ctx.level ~= nil and guide.from <= ctx.level
    local lastLevel = guide.to + RouteSource.ABILITY_LEVELS_PAST_BAND
    local window = inWindow(guide, ctx.level)
    local near = rankOf(guide, ctx.uiMapId) <= 1
    local behind = reached and guide.uiMapId == ctx.uiMapId and guide.to < ctx.level
    local away = ctx.level ~= nil and not reached and not near or nil
    for i, step in ipairs(guide.steps) do
      step.id, step.guide, step.index, step.variant = guide.name .. "#" .. i, guide.name, i, "aggregate"
      step.first, step.top, step.away, step.near = guide.from, guide.to, away, ctx.level ~= nil and near or nil
      if window and step.ability and (near or step.sole or begun(step, st)) then
        step.top = lastLevel
        hoisted[#hoisted + 1] = step
      elseif behind then
        outlevelled[#outlevelled + 1] = step
      elseif away then
        ahead[#ahead + 1] = step
      else
        rest[#rest + 1] = step
      end
    end
  end
  local steps = outlevelled
  for _, step in ipairs(hoisted) do steps[#steps + 1] = step end
  for _, step in ipairs(rest) do steps[#steps + 1] = step end
  for _, step in ipairs(ahead) do steps[#steps + 1] = step end
  for _, step in ipairs(grind) do steps[#steps + 1] = step end
  cached.data, cached.key, cached.steps = d, key, steps
  return steps
end

ns.SourceAdapters = ns.SourceAdapters or {}
ns.SourceAdapters.Aggregate = {
  id = "Aggregate",
  trust = "verified",
  provides = { RouteSource = RouteSource },
  probe = function()
    local d = data()
    if not (d and d.factions) then
      if ns.RouteData and ns.RouteData:Loading() then return false, "route loading" end
      return false, "aggregate route not loaded (/taur dump quests all, node tools/snapshot.mjs --all, node tools/route.mjs --aggregate)"
    end
    local guides = d.factions[api.PlayerFaction()] or {}
    if #guides == 0 then return false, "no aggregate guide for faction " .. tostring(api.PlayerFaction()) end
    local steps = 0
    for _, guide in ipairs(guides) do steps = steps + #guide.steps end
    return true, string.format("guides=%d steps=%d asOf=%s", #guides, steps, tostring(d.asOf))
  end,
}
ns.Boot:Step("Sources\\Aggregate\\Adapter.lua")
