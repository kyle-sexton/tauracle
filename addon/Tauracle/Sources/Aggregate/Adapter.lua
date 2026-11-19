-- RouteSource over the faction's Aggregate.lua (tools/route.mjs --aggregate: QuestieDB quests per faction, level band
-- and zone, nearest-first; loaded after login with the faction's route data, Features/Route/Data.lua). It answers for every character of the faction (race and class filters sit on the
-- steps) and both modes; the route service asks it when RestedXP has no guide for the player's level.
-- Inside a band, the zone the player stands in comes first, then the band's zones on the player's continent.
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

local function ordered(guides, here)
  local index, hereContinent, list = {}, continent(here), {}
  for i, guide in ipairs(guides) do
    index[guide] = i
    if #guide.steps > 0 then list[#list + 1] = guide end
  end
  local function rank(guide)
    if guide.uiMapId == here then return 0 end
    if hereContinent and continent(guide.uiMapId) == hereContinent then return 1 end
    return 2
  end
  table.sort(list, function(a, b)
    if a.from ~= b.from then return a.from < b.from end
    local ra, rb = rank(a), rank(b)
    if ra ~= rb then return ra < rb end
    return index[a] < index[b]
  end)
  return list
end

local RouteSource = {}

function RouteSource:StepsFor(ctx)
  local d = data()
  local guides = d and d.factions and d.factions[ctx.faction]
  if not guides or #guides == 0 then return nil end
  local key = tostring(ctx.faction) .. "|" .. tostring(ctx.uiMapId)
  if cached.data == d and cached.key == key then return cached.steps end
  local steps = {}
  for _, guide in ipairs(ordered(guides, ctx.uiMapId)) do
    for i, step in ipairs(guide.steps) do
      step.id, step.guide, step.index, step.variant = guide.name .. "#" .. i, guide.name, i, "aggregate"
      step.first, step.top = guide.from, guide.to
      steps[#steps + 1] = step
    end
  end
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
