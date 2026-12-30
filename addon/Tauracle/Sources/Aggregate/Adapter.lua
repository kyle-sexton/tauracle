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
  grind[#grind + 1] = {
    id = "Grind#" .. level,
    guide = "Grind",
    index = level,
    variant = "aggregate",
    elements = { { kind = "xp", level = level, text = text } },
    guards = {},
    warnings = {},
    text = text,
  }
end

local RouteSource = {}

RouteSource.ABILITY_LEVELS_PAST_BAND = 5
RouteSource.CROSSING_YARDS = 10000
RouteSource.GRAY_SOON = 3
RouteSource.CARRIED = 2
RouteSource.CHAIN, RouteSource.TRIP_QUESTS = 4, 3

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

local questZones = setmetatable({}, { __mode = "k" })
local function zonesOf(guides, questId)
  local byQuest = questZones[guides]
  if not byQuest then
    byQuest = {}
    questZones[guides] = byQuest
    for _, guide in ipairs(guides) do
      for _, step in ipairs(guide.steps) do
        for _, e in ipairs(step.elements) do
          if e.questId then
            local list = byQuest[e.questId] or {}
            byQuest[e.questId] = list
            list[placeOf(step, guide)] = true
          end
        end
      end
    end
  end
  return byQuest[questId]
end

local ABILITY, DUE, OTHER = 1, 2, 3

local function held(step, e, st, ctx, zone)
  local back = e.kind == "accept" and not step.ability and st.Held and st:Held(e.questId)
  if zone and type(back) == "number" and back <= ctx.level + 1 and zone == zoneOf(ctx.uiMapId) then return false end
  return back
end

local function guideInReach(guide, ctx, far, current)
  if guide.from <= ctx.level then return true end
  return guide.from <= ctx.level + ns.RoutePort.REALIGN_RED
    and (far or (current and current.guide == guide.name) or rankOf(guide, ctx.uiMapId) <= 1)
end

local function openSteps(guides, ctx, st, hoisted, far, current)
  local open, busy, waiting = {}, {}, {}
  for _, guide in ipairs(guides) do
    if guideInReach(guide, ctx, far, current) then
      for _, step in ipairs(guide.steps) do
        local e = ns.RoutePort.Open(step, ctx, st, ctx.level)
        if e and held(step, e, st, ctx, placeOf(step, guide)) then
          waiting[step] = true
        elseif e then
          local zone = placeOf(step, guide)
          local due = e.kind ~= "accept" and st.GrayAt and st:GrayAt(e.questId, ctx.level + RouteSource.GRAY_SOON)
          open[#open + 1] =
            { step = step, element = e, zone = zone, rank = hoisted[step] and ABILITY or due and DUE or OTHER }
          busy[zone] = (busy[zone] or 0) + (e.kind == "accept" and 1 or 0)
        end
      end
    end
  end
  return open, busy, waiting
end

local function questPays(q, level)
  local answer = ns.Sources and ns.Sources:Ask("QuestSource", "Xp", q)
  local x = answer and answer.value
  return x and ns.QuestRules.Xp(x.xp, x.level, level, 60) or nil
end

local function grindRate(level)
  local F = ns.RouteFill
  return F.MobXp(level, level, "normal") / F.KillSeconds(level, level, ns.RoutePace and ns.RoutePace:Kill())
end

local function paysTrip(o, zone, quests, level, pays)
  if pays == nil then return true end
  local P, from, to = ns.RoutePort, world(o.zone, 0.5, 0.5), world(zone, 0.5, 0.5)
  local away = yards(from, to)
  local trip = away and math.min(away / ns.RouteFill.WALK_SPEED, P.REALIGN_FAR) or P.REALIGN_FAR
  return pays >= grindRate(level) * (trip / (quests + 1) + 2 * P.REALIGN_WORK)
end

local function waits(o, guides, busy, st, here, level)
  if o.element.kind ~= "accept" or o.step.ability or o.step.mount then return false end
  if o.zone == here and st.Errand and st:Errand(o.element.questId) then return false end
  local pays = questPays(o.element.questId, level)
  if pays == 0 then return true end
  local fading = st.GrayAt and st:GrayAt(o.element.questId, level + RouteSource.GRAY_SOON)
  for zone in pairs(zonesOf(guides, o.element.questId)) do
    if zone ~= o.zone and (fading or not busy[zone] or not paysTrip(o, zone, busy[zone], level, pays)) then
      return true
    end
  end
  return false
end

local function collectHome(byZone)
  local home = {}
  for zone, z in pairs(byZone) do
    for _, o in ipairs(z) do
      home[o.element.questId or 0] = zone
    end
  end
  return home
end

local function recordFollowUps(found, byZone, home)
  for _, o in ipairs(found) do
    local z = byZone[o.zone]
    z.opens = z.opens or {}
    z.opens[#z.opens + 1], home[o.element.questId] = o, o.zone
  end
end

local function followUps(guides, ctx, st, byZone, busy, waiting)
  local home, tag = collectHome(byZone), nil
  local told = setmetatable({
    Done = function(_, q)
      if st:Done(q) then return true end
      local zone = home[q]
      if zone then tag = (tag == nil or tag == zone) and zone or false end
      return zone ~= nil
    end,
  }, { __index = st })
  for _ = 1, RouteSource.CHAIN do
    local found = {}
    for _, guide in ipairs(guides) do
      if guide.from <= ctx.level + ns.RoutePort.REALIGN_RED then
        for _, step in ipairs(guide.steps) do
          local first, zone = step.elements[1], placeOf(step, guide)
          local z = first and first.kind == "accept" and not home[first.questId] and not waiting[step] and byZone[zone]
          if z then
            tag = nil
            local e = ns.RoutePort.Open(step, ctx, told, ctx.level)
            local o = e and tag == zone and { step = step, element = e, zone = zone, rank = OTHER }
            if o and not held(step, e, st, ctx, zone) and not waits(o, guides, busy, st, nil, ctx.level) then
              found[#found + 1] = o
            end
          end
        end
      end
    end
    recordFollowUps(found, byZone, home)
    if #found == 0 then return end
  end
end

local function zoneWorth(z, at, level, rate)
  local P = ns.RoutePort
  local xp, quests, seen, far = 0, 0, {}, P.REALIGN_FAR
  for _, o in ipairs(z) do
    local q, p = o.element.questId, o.step.point
    if q and not seen[q] then
      local weight = o.element.kind ~= "accept" and RouteSource.CARRIED or 1
      seen[q], xp, quests = true, xp + (questPays(q, level) or 0) * weight, quests + 1
    end
    local d = p and yards(at, world(p.uiMapId, p.zx, p.zy))
    if d then far = math.min(far, d / ns.RouteFill.WALK_SPEED) end
  end
  for _, o in ipairs(z.opens or {}) do
    local q = o.element.questId
    if not seen[q] then
      seen[q], xp, quests = true, xp + (questPays(q, level) or 0), quests + 1
    end
  end
  local seconds = far + P.REALIGN_WORK * quests
  return (xp - rate * seconds) / seconds, quests
end

local function longGrind(level, st)
  if not st.Xp then return false end
  local into, needed = st:Xp()
  return ns.RouteFill.LongGrind((needed or 0) - (into or 0), level)
end

local function nearlyThere(level, st)
  return st.Xp ~= nil and st.CampNear ~= nil and not longGrind(level, st) and st:CampNear()
end

local function priorityZone(list, here)
  for _, z in ipairs(list) do
    if z.current then return z end
  end
  for _, z in ipairs(list) do
    if z.begun then return z end
  end
  for _, z in ipairs(list) do
    if z.late then return z end
  end
  for _, z in ipairs(list) do
    if z.zone == here then return z end
  end
  for _, z in ipairs(list) do
    if z.rank == ABILITY or z.mount then return z end
  end
  return nil
end

local function nextZone(list, here, ctx, st, far, opens)
  local urgent = priorityZone(list, here)
  if urgent then return urgent end
  local rate, at = grindRate(ctx.level), world(ctx.uiMapId, ctx.x, ctx.y)
  local due = false
  for _, z in ipairs(list) do
    due = due or z.rank == DUE
  end
  local best, most =
    nil, (due or (st.CampHere and not st:CampHere() and not nearlyThere(ctx.level, st))) and -math.huge or 0
  local function pick(least)
    for _, z in ipairs(list) do
      local worth, quests = zoneWorth(z, at, ctx.level, rate)
      if (due and z.rank ~= DUE) or quests < (least or 0) then worth = nil end
      if worth and worth > most then
        best, most = z, worth
      end
    end
    return best
  end
  if pick() or not far then return best end
  opens()
  most = -math.huge
  return pick(RouteSource.TRIP_QUESTS)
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
      if not best or rank < least[1] or (rank == least[1] and d < least[2]) then
        best, least = i, { rank, d }
      end
    end
    local o = table.remove(list, best)
    steps[#steps + 1] = o.step
    from = o.at or from
  end
  return steps
end

local function plan(guides, ctx, st, hoisted, current, far)
  local open, busy, waiting = openSteps(guides, ctx, st, hoisted, far, current)
  local list, byZone, here = {}, {}, zoneOf(ctx.uiMapId)
  for _, o in ipairs(open) do
    if o.step ~= current and waits(o, guides, busy, st, here, ctx.level) then
      waiting[o.step] = true
    else
      local z = byZone[o.zone]
      if not z then
        z = { zone = o.zone, rank = OTHER }
        byZone[o.zone], list[#list + 1] = z, z
      end
      z[#z + 1], z.rank = o, math.min(z.rank, o.rank)
      if o.step == current then z.current = o end
      if o.step.ability and o.element.kind ~= "accept" then z.begun = true end
      if
        o.rank == ABILITY
        and (
          ctx.level >= o.step.top - RouteSource.ABILITY_LEVELS_PAST_BAND
          or (st.GrayAt and st:GrayAt(o.element.questId, ctx.level + RouteSource.GRAY_SOON))
        )
      then
        z.late = true
      end
      if o.step.mount and o.element.kind == "accept" then z.mount = true end
    end
  end
  local z = nextZone(list, here, ctx, st, far, function() followUps(guides, ctx, st, byZone, busy, waiting) end)
  local short = not z and nearlyThere(ctx.level, st)
  if not z and not far and not short and (longGrind(ctx.level, st) or (st.CampHere and not st:CampHere())) then
    local steps, later = plan(guides, ctx, st, hoisted, current, true)
    return steps, later, not steps[1] and #list > 0
  end
  return z and inOrder(z, world(ctx.uiMapId, ctx.x, ctx.y)) or {}, waiting, not z and (short or #list > 0)
end

local function joined(first, lists, waiting)
  local steps, last, seen = {}, {}, {}
  for i, step in ipairs(first) do
    steps[i], seen[step] = step, true
  end
  for _, list in ipairs(lists) do
    for _, step in ipairs(list) do
      if waiting[step] then
        last[#last + 1] = step
      elseif not seen[step] then
        steps[#steps + 1] = step
      end
    end
  end
  for _, step in ipairs(last) do
    steps[#steps + 1] = step
  end
  return steps
end

local function byBand(guides, ctx, st)
  local hoisted, outleveled, rest, ahead = {}, {}, {}, {}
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
        outleveled[#outleveled + 1] = step
      elseif away then
        ahead[#ahead + 1] = step
      else
        rest[#rest + 1] = step
      end
    end
  end
  return { hoisted, outleveled, rest, ahead, grind }
end

local function answering(st, unknown, asked)
  local answers = {}
  return setmetatable({
    Held = function(_, q)
      if answers[q] == nil then
        if (asked and asked[q]) or st:HoldKnown(q) then
          answers[q] = st:Held(q) or false
        else
          answers[q] = unknown(q)
        end
      end
      return answers[q] or nil
    end,
  }, { __index = st })
end

local function leadFirst(missing, first)
  local wanted, out = {}, {}
  for _, q in ipairs(missing) do
    wanted[q] = true
  end
  local function take(q)
    if q and wanted[q] then
      out[#out + 1], wanted[q] = q, nil
    end
  end
  for _, step in ipairs(first or {}) do
    for _, e in ipairs(step.elements) do
      take(e.questId)
    end
  end
  for _, q in ipairs(missing) do
    take(q)
  end
  return out
end

local function checked(st, first, run)
  if not st.HoldKnown then return run(st) end
  local asked = {}
  while true do
    local missing = {}
    local result = run(answering(st, function(q)
      missing[#missing + 1] = q
      return false
    end, asked))
    if #missing == 0 then return result end
    for _, q in ipairs(missing) do
      asked[q] = true
    end
    if not st:CheckHolds(leadFirst(missing, first)) then return nil end
  end
end

local function grindFirst(first, lists) return joined(first, { grind, lists[1], lists[2], lists[3], lists[4] }, {}) end

local function meanwhile(before, lists, ctx, st)
  if not before.planned then return nil end
  local first = before.trip and { before.trip } or before.first
  local steps, known = {}, answering(st, function() return true end)
  for i, step in ipairs(first) do
    local asked = i == 1 and answering(st, function() return false end) or known
    if ns.RoutePort.Open(step, ctx, asked, ctx.level) then steps[#steps + 1] = step end
  end
  if first[1] and not steps[1] then return nil end
  return grindFirst(steps, lists)
end

local function copied(guides)
  local out = {}
  for i, guide in ipairs(guides) do
    local copy = {}
    for k, v in pairs(guide) do
      copy[k] = v
    end
    copy.steps = {}
    for n, step in ipairs(guide.steps) do
      local s = {}
      for k, v in pairs(step) do
        s[k] = v
      end
      copy.steps[n] = s
    end
    out[i] = copy
  end
  return out
end

local function trip(guides, ctx, st, hoisted, steps, waiting)
  local tried = {}
  for _, step in ipairs(steps) do
    local e = ns.RoutePort.Open(step, ctx, st, ctx.level)
    if e and not (step.away and held(step, e, st)) then return step.away and step or nil end
    local there = e and step.point and step.point.uiMapId
    local land = there and (continent(there) or there)
    if e then waiting[step] = true end
    if there and not tried[land] then
      tried[land] = true
      local landed = setmetatable({ uiMapId = there, x = step.point.zx, y = step.point.zy }, { __index = ctx })
      local lead = plan(guides, landed, st, hoisted)[1]
      if lead then return lead end
    end
  end
end

local function order(guides, ctx, st, lists, current)
  local first, waiting, stay = plan(guides, ctx, st, lists[1], current)
  if stay then return { stay = true, first = {}, steps = grindFirst({}, lists) } end
  local lead = not first[1] and trip(guides, ctx, st, lists[1], joined(first, lists, waiting), waiting) or nil
  return { first = first, steps = joined(lead and { lead } or first, lists, waiting), trip = lead }
end

local function savedLead(lists, key)
  for _, list in ipairs(key and lists or {}) do
    for _, step in ipairs(list) do
      if ns.RoutePort.LeadKey(step) == key then return step end
    end
  end
end

local function logKey()
  local log = api.QuestLogIds()
  table.sort(log)
  return table.concat(log, ",")
end

local function factionGuides(d, faction)
  local guides = d and d.factions and d.factions[faction]
  if not guides or #guides == 0 then return nil end
  return guides
end

local function previewSteps(guides, ctx, st, planned)
  local copy = copied(guides)
  local lists = byBand(copy, ctx, st)
  return planned and order(copy, ctx, st, lists).steps or joined({}, lists, {})
end

local function previousCache(d, faction)
  if cached.data == d and cached.faction == faction then return cached end
  return {}
end

local function missingMapHit(before, ctx, closed)
  return before.planned and not ctx.uiMapId and before.level == ctx.level and not closed
end

local function cacheKey(guides, ctx, st)
  return tostring(ctx.uiMapId)
    .. "|"
    .. tostring(ctx.level)
    .. "|"
    .. tostring(st.HoldLimit and st:HoldLimit())
    .. "|"
    .. begunAway(guides, ctx.uiMapId, ctx.level, st)
    .. "|"
    .. tostring(ctx.level ~= nil and longGrind(ctx.level, st))
end

local function sameCache(before, key, log) return before.key == key and (not before.stay or before.log == log) end

local function chooseLead(before, lists, ctx)
  local saved = not before.planned and savedLead(lists, ctx.lead)
  if saved then return saved end
  if ctx.led == nil or ctx.led == "Aggregate" then return before.step or before.trip end
  return nil
end

local function planSteps(guides, ctx, st, before, lists)
  local lead = chooseLead(before, lists, ctx)
  return checked(st, before.first, function(s) return order(guides, ctx, s, lists, lead) end)
end

local function buildCache(d, ctx, planned, key, lists, result, log)
  return {
    data = d,
    faction = ctx.faction,
    level = ctx.level,
    planned = planned and not ctx.unread,
    key = not ctx.unread and key,
    lists = lists,
    first = result.first,
    steps = result.steps,
    step = result.first[1],
    trip = result.trip,
    stay = result.stay,
    log = log,
  }
end

function RouteSource:StepsFor(ctx)
  local d = data()
  local guides = factionGuides(d, ctx.faction)
  if not guides then return nil end
  local st = ctx.state or live
  local planned = ctx.state and ctx.level and ctx.uiMapId
  if ctx.preview then return previewSteps(guides, ctx, st, planned) end
  local before = previousCache(d, ctx.faction)
  local closed = before.step and not ns.RoutePort.Open(before.step, ctx, st, ctx.level)
  if missingMapHit(before, ctx, closed) then return before.steps end
  local key = cacheKey(guides, ctx, st)
  local log = before.stay and logKey()
  local same = sameCache(before, key, log)
  if same and not closed then return before.steps end
  log = log or logKey()
  local lists = same and before.lists or byBand(guides, ctx, st)
  local result = { first = {}, steps = joined({}, lists, {}) }
  if planned then
    result = planSteps(guides, ctx, st, before, lists)
    if not result then return meanwhile(before, lists, ctx, st) end
  end
  cached = buildCache(d, ctx, planned, key, lists, result, log)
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
      return false,
        "aggregate route not loaded (/taur dump quests all, node tools/snapshot.mjs --all, node tools/route.mjs --aggregate)"
    end
    local guides = d.factions[api.PlayerFaction()] or {}
    if #guides == 0 then return false, "no aggregate guide for faction " .. tostring(api.PlayerFaction()) end
    local steps = 0
    for _, guide in ipairs(guides) do
      steps = steps + #guide.steps
    end
    return true, string.format("guides=%d steps=%d asOf=%s", #guides, steps, tostring(d.asOf))
  end,
}
ns.Boot:Step("Sources\\Aggregate\\Adapter.lua")
