local _, ns = ...

local api = ns.ClientApi

local function data() return ns.GeneratedAggregate end

local continents = {}
local function continent(uiMapId)
  if uiMapId == nil then return nil end
  if continents[uiMapId] == nil then continents[uiMapId] = api.MapContinent(uiMapId) or false end
  return continents[uiMapId] or nil
end

local zones = {}
local function zoneOf(uiMapId)
  if uiMapId ~= nil and zones[uiMapId] == nil then zones[uiMapId] = api.MapZone(uiMapId) or uiMapId end
  return zones[uiMapId]
end

local function world(uiMapId, x, y)
  local wx, wy, instance = api.MapToWorld(uiMapId, x, y)
  return wx and { x = wx, y = wy, instance = instance } or nil
end

local function yards(a, b)
  if not (a and b) or a.instance ~= b.instance then return nil end
  return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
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
RouteSource.CROSSING_YARDS = 10000
RouteSource.GREY_SOON = 2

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

local function placeOf(step, guide) return zoneOf(step.point and step.point.uiMapId or guide.uiMapId) end

local questZones = {}
local function zonesOf(guides, questId)
  if questZones.guides ~= guides then
    questZones = { guides = guides, zones = {} }
    for _, guide in ipairs(guides) do
      for _, step in ipairs(guide.steps) do
        for _, e in ipairs(step.elements) do
          if e.questId then
            local list = questZones.zones[e.questId] or {}
            questZones.zones[e.questId] = list
            list[placeOf(step, guide)] = true
          end
        end
      end
    end
  end
  return questZones.zones[questId]
end

local ABILITY, DUE, OTHER = 1, 2, 3

local function held(step, e, st)
  return e.kind == "accept" and not step.ability and st.Held and st:Held(e.questId)
end

local function openSteps(guides, ctx, st, hoisted)
  local open, busy, waiting = {}, {}, {}
  for _, guide in ipairs(guides) do
    if guide.from <= ctx.level or (guide.from <= ctx.level + ns.RoutePort.REALIGN_RED and rankOf(guide, ctx.uiMapId) <= 1) then
      for _, step in ipairs(guide.steps) do
        local e = ns.RoutePort.Open(step, ctx, st, ctx.level)
        if e and held(step, e, st) then
          waiting[step] = true
        elseif e then
          local zone = placeOf(step, guide)
          local due = e.kind ~= "accept" and st.GreyAt and st:GreyAt(e.questId, ctx.level + RouteSource.GREY_SOON)
          open[#open + 1] = { step = step, element = e, zone = zone, rank = hoisted[step] and ABILITY or due and DUE or OTHER }
          busy[zone] = true
        end
      end
    end
  end
  return open, busy, waiting
end

local function waits(o, guides, busy)
  if o.element.kind ~= "accept" or o.step.ability then return false end
  for zone in pairs(zonesOf(guides, o.element.questId)) do
    if zone ~= o.zone and not busy[zone] then return true end
  end
  return false
end

local function nextZone(list, here)
  local rank = OTHER
  for _, z in ipairs(list) do rank = math.min(rank, z.rank) end
  local best, most
  for _, z in ipairs(list) do
    if z.rank == rank then
      local trip = yards(world(here, 0.5, 0.5), world(z.zone, 0.5, 0.5)) or RouteSource.CROSSING_YARDS
      local worth = z.current and math.huge or z.zone == here and 1e9 or #z / trip
      if not best or worth > most then best, most = z, worth end
    end
  end
  return best
end

local function inOrder(list, from)
  for _, o in ipairs(list) do
    local p = o.step.point
    o.at = p and world(p.uiMapId, p.zx, p.zy)
  end
  local steps = {}
  while #list > 0 do
    local best, least
    for i, o in ipairs(list) do
      local rank, d = o == list.current and 0 or o.rank, yards(from, o.at) or math.huge
      if not best or rank < least[1] or (rank == least[1] and d < least[2]) then best, least = i, { rank, d } end
    end
    local o = table.remove(list, best)
    steps[#steps + 1] = o.step
    from = o.at or from
  end
  return steps
end

local function plan(guides, ctx, st, hoisted, current)
  local open, busy, waiting = openSteps(guides, ctx, st, hoisted)
  local list, byZone = {}, {}
  for _, o in ipairs(open) do
    if waits(o, guides, busy) then
      waiting[o.step] = true
    else
      local z = byZone[o.zone]
      if not z then
        z = { zone = o.zone, rank = OTHER }
        byZone[o.zone], list[#list + 1] = z, z
      end
      z[#z + 1], z.rank = o, math.min(z.rank, o.rank)
      if o.step == current then z.current = o end
    end
  end
  local z = nextZone(list, zoneOf(ctx.uiMapId))
  return z and inOrder(z, world(ctx.uiMapId, ctx.x, ctx.y)) or {}, waiting
end

local function joined(first, lists, waiting)
  local steps, last, seen = {}, {}, {}
  for i, step in ipairs(first) do steps[i], seen[step] = step, true end
  for _, list in ipairs(lists) do
    for _, step in ipairs(list) do
      if waiting[step] then
        last[#last + 1] = step
      elseif not seen[step] then
        steps[#steps + 1] = step
      end
    end
  end
  for _, step in ipairs(last) do steps[#steps + 1] = step end
  return steps
end

local function byBand(guides, ctx, st)
  local hoisted, outlevelled, rest, ahead = {}, {}, {}, {}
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
      if window and step.ability and (near or step.sole or ctx.level >= guide.to or begun(step, st)) then
        step.top = lastLevel
        hoisted[#hoisted + 1], hoisted[step] = step, true
      elseif behind then
        outlevelled[#outlevelled + 1] = step
      elseif away then
        ahead[#ahead + 1] = step
      else
        rest[#rest + 1] = step
      end
    end
  end
  return { hoisted, outlevelled, rest, ahead, grind }
end

function RouteSource:StepsFor(ctx)
  local d = data()
  local guides = d and d.factions and d.factions[ctx.faction]
  if not guides or #guides == 0 then return nil end
  local st = ctx.state or live
  local key = tostring(ctx.faction) .. "|" .. tostring(ctx.uiMapId) .. "|" .. tostring(ctx.level)
    .. "|" .. begunAway(guides, ctx.uiMapId, ctx.level, st)
  local before = cached.data == d and cached or {}
  local same = before.key == key
  if same and not (before.step and not ns.RoutePort.Open(before.step, ctx, st, ctx.level)) then return before.steps end
  local lists = same and before.lists or byBand(guides, ctx, st)
  local first, waiting = {}, {}
  if ctx.state and ctx.level and ctx.uiMapId then first, waiting = plan(guides, ctx, st, lists[1], before.step) end
  cached = { data = d, key = key, lists = lists, steps = joined(first, lists, waiting), step = first[1] }
  return cached.steps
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
