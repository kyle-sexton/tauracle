local _, ns = ...

local api, Route, State, Trips = ns.ClientApi, ns.Facade.Route, ns.RouteState, ns.RouteTrips
local state, ask, questInfo, questName, npcInfo, LETTER =
  State.Player, State.Ask, State.QuestInfo, State.QuestName, State.NpcInfo, State.LETTER
local redPassed, logUnread, objectiveDone = State.RedPassed, State.LogUnread, State.ObjectiveDone
local zoneOf, world, onMap, CAPITALS = Trips.ZoneOf, Trips.World, Trips.OnMap, Trips.CAPITALS
local playerPoint, landingMaster, travelSeconds, secondsFrom =
  Trips.PlayerPoint, Trips.LandingMaster, Trips.TravelSeconds, Trips.SecondsFrom
local absence = ns.RouteAim.Absence

local function narrowest(point)
  local w = world(point)
  if not w then return point end
  for _, uiMapId in ipairs(CAPITALS) do
    local at = onMap(w, uiMapId)
    if at then return at end
  end
  return point
end

local trainersOf, trainersFor
local function classTrainers()
  local class, faction = api.PlayerClass() or "", api.PlayerFaction()
  local who = class .. ":" .. tostring(faction)
  if trainersOf and trainersFor == who then return trainersOf end
  local flags = ask("QuestSource", "NpcFlags")
  if not (flags and flags.TRAINER) then return {} end
  local found = ask("QuestSource", "NpcsWithFlags", { TRAINER = flags.TRAINER })
  local title = string.upper(string.sub(class, 1, 1)) .. string.lower(string.sub(class, 2)) .. " Trainer"
  trainersOf, trainersFor = {}, who
  for _, npc in ipairs(found and found.TRAINER or {}) do
    local friendly = npc.friendly == nil or npc.friendly == "AH" or npc.friendly == LETTER[faction]
    local point = npc.points and npc.points[1]
    if npc.subName == title and friendly and point then
      trainersOf[#trainersOf + 1] = { id = npc.id, name = npc.name, point = narrowest(point) }
    end
  end
  return trainersOf
end

local placesAt = {}
local function placesOn(uiMapId)
  if not placesAt[uiMapId] then
    local names = {}
    for _, areaId in ipairs(ns.Zones and ns.Zones:AreasOn(uiMapId) or {}) do
      local name = api.AreaName(areaId)
      if name then names[name] = true end
    end
    placesAt[uiMapId] = names
  end
  return placesAt[uiMapId]
end

local function actionable(q, st, level)
  local id, chain = q, {}
  for _ = 1, 10 do
    chain[#chain + 1] = id
    if st:Done(id) then return nil end
    if st:InLog(id) then return { questId = id, kind = st:Complete(id) and "turnin" or "complete", chain = chain } end
    local wait = st.Waits and st:Waits(id)
    if not wait then
      local info = questInfo(id)
      if info and (info.requiredLevel or 0) > level then return nil end
      return { questId = id, kind = "accept", chain = chain }
    end
    if wait.took then return nil end
    id = wait.needs
  end
  return nil
end

local namedAt = setmetatable({}, { __mode = "k" })
local FP_AHEAD = 5

local function fpAhead(steps, position)
  local out = {}
  for i = position or 1, math.min(#steps, (position or 1) + FP_AHEAD) do
    for _, e in ipairs(steps[i].elements) do
      if e.kind == "fp" and e.location then out[#out + 1] = e.location end
    end
  end
  return out
end

local function namedFrom(steps, position)
  local groups = state:GroupQuests()
  local seen = namedAt[steps] or {}
  namedAt[steps] = seen
  local last = seen[groups]
  if not last then
    last = {}
    for i, step in ipairs(steps) do
      if groups or not ns.RoutePort.GroupOnly(step) then
        for _, e in ipairs(step.elements) do
          if e.questId then last[e.questId] = i end
        end
      end
    end
    seen[groups] = last
  end
  return setmetatable({}, { __index = function(_, q) return last[q] ~= nil and last[q] >= position end })
end

local priorities, prioritiesAt
local function trainingPriorities(training, level)
  local now = api.Now()
  if not priorities or prioritiesAt ~= now or priorities.level ~= level then
    priorities, prioritiesAt = training:Priorities(level), now
    priorities.level = level
  end
  return priorities
end

local function finisherAt(info, point)
  local only, count = nil, 0
  for _, id in ipairs(info.finishers or {}) do
    local npc = npcInfo(id)
    if npc and npc.name then
      count, only = count + 1, npc.name
      for _, p in ipairs(npc.points or {}) do
        if p.uiMapId == point.uiMapId and math.abs(p.x - point.x) < 0.001 and math.abs(p.y - point.y) < 0.001 then
          return npc.name
        end
      end
    end
  end
  return count == 1 and only or nil
end

local function finished(player, skipped)
  local out, quests = {}, ns.Facade.Quests
  for _, id in ipairs(quests and quests.Finished and quests:Finished() or {}) do
    local info = not (skipped and skipped[id .. ":t"]) and questInfo(id)
    local best, bestWorld, bestYards = nil, nil, math.huge
    for _, p in ipairs(info and info.ends or {}) do
      local w = world(p)
      local yards = (w and player and w.inst == player.inst) and ((w.x - player.x) ^ 2 + (w.y - player.y) ^ 2)
        or math.huge
      if w and (not best or yards < bestYards) then
        best, bestWorld, bestYards = p, w, yards
      end
    end
    if best then
      out[#out + 1] = {
        questId = id,
        questName = info.name or questName(id),
        point = best,
        world = bestWorld,
        by = finisherAt(info, best),
        zone = api.MapName(best.uiMapId),
      }
    end
  end
  return out
end

local function tripTo(point, w, player)
  if not point then return nil, nil, nil end
  local town = api.MapName(point.uiMapId)
  local flies = ns.Flights and town and w and player and w.inst == player.inst
  local flight = flies and ns.Flights:Serving(w, town) or nil
  local master = flight and ns.Flights:Master(flight)
  return town, placesOn(point.uiMapId), flight, master and master.world
end

local function trainerInputs(uiMapId, player)
  local out = {}
  for _, t in ipairs(classTrainers()) do
    local w = world(t.point)
    local town, places, flight, landing = tripTo(t.point, w, player)
    out[#out + 1] = {
      id = t.id,
      name = t.name,
      point = t.point,
      world = w,
      town = town,
      here = t.point.uiMapId == uiMapId,
      places = places,
      flight = flight,
      landing = landing,
    }
  end
  return out
end

function Route:Chosen()
  local stop = ns.Plan:Character().chosenStop
  return type(stop) == "table" and type(stop.id) == "string" and stop or nil
end

function Route:SetChosen(stop) ns.Plan:Character().chosenStop = stop end

function Route:Train(name)
  local ctx, player = self:Context(), playerPoint()
  local guided = self.current and (self.current.guided or self.current.value)
  local stop = ns.RoutePort.TrainerStop({
    player = player,
    step = guided and world(self:Point(guided)),
    hearth = { ready = api.HearthReady() == true, place = api.BindLocation() },
    trainers = trainerInputs(ctx.uiMapId, player),
  }, name)
  self:SetChosen(stop)
  if not stop then
    ns.Notices:Say("Tauracle: no class trainer is known to point the arrow at.")
    return nil
  end
  self:Refresh()
  if not (self.current and self.current.value == stop) then
    self:SetChosen(nil)
    ns.Notices:Say(
      "Tauracle: the route shows no step now (switched off, ended, or the trainer's zone set aside), so the arrow cannot point at your trainer."
    )
    return nil
  end
  ns.Notices:Say("Tauracle: next step: " .. stop.text .. ".")
  return stop
end

ns.Events:On("TRAINER_SHOW", function()
  if Route:Chosen() and api.IsClassTrainer() then
    Route:SetChosen(nil)
    Route:Schedule()
  end
end)

local mapLevels = setmetatable({}, { __mode = "k" })
local function mapLevelOf(steps)
  local levels = mapLevels[steps]
  if not levels then
    levels = ns.RoutePort.MapLevels(steps)
    mapLevels[steps] = levels
  end
  return function(uiMapId) return levels[uiMapId] end
end

local function redBack(player, shown)
  local passed, here = redPassed(), {}
  for _, e in ipairs(shown.elements or {}) do
    if e.kind == "accept" then here[e.questId] = true end
  end
  for q in pairs(passed) do
    if state:Done(q) or state:InLog(q) or state:Gray(q) then passed[q] = nil end
  end
  local out = {}
  for _, q in ipairs(ns.RoutePort.RedBack(passed, state)) do
    if not here[q] then
      local info = questInfo(q)
      local point = info and info.starts and info.starts[1]
      local w = world(point)
      out[#out + 1] = {
        questId = q,
        questName = (info and info.name) or questName(q),
        point = point,
        world = w,
        zone = (tripTo(point, w, player)),
        why = passed[q],
      }
    end
  end
  return out
end

local function asideItems(player)
  local route = ns.Plan:Character().route
  local list = type(route) == "table" and route.aside
  if type(list) ~= "table" or logUnread() then return {} end
  local kept, out = {}, {}
  for _, q in ipairs(list) do
    if state:InLog(q) then
      kept[#kept + 1] = q
      local info = questInfo(q)
      local done = api.IsQuestComplete(q)
      local places = {}
      if done then
        places = info and info.ends or {}
      else
        local log = api.QuestObjectives(q)
        for i, o in ipairs(info and info.objectives or {}) do
          if not objectiveDone(log, i) then
            for _, p in ipairs(o.points or {}) do
              places[#places + 1] = p
            end
          end
        end
      end
      local best, seconds
      for _, p in ipairs(places) do
        local s = travelSeconds(player, world(p))
        if not best or (s and (not seconds or s < seconds)) then
          best, seconds = p, s
        end
      end
      out[#out + 1] = {
        questId = q,
        questName = (info and info.name) or questName(q),
        kind = done and "turnin" or "complete",
        point = best,
        seconds = seconds,
      }
    end
  end
  route.aside = #kept > 0 and kept or nil
  return out
end

local function fillLook(level)
  local quests = ns.Facade.Quests
  local who = quests and quests:Player()
  local green = api.QuestGreenRange and api.QuestGreenRange() or 5
  if who then who.level = level end
  return {
    quest = questInfo,
    xp = function(q) return quests and quests:Xp(q, level) or 0 end,
    doable = function(q, info)
      if not (who and ns.QuestRules) then return true end
      local rules = ask("QuestSource", "Rules", q) or {}
      return ns.QuestRules.Doable(info, rules, who)
        and ns.QuestRules.Shown(info, rules, who, { greenRange = green }, quests:Tag(q))
    end,
    held = function(q) return state:Held(q) ~= nil end,
    world = world,
    travel = travelSeconds,
    progress = function(q)
      local out = {}
      for i, o in ipairs(api.QuestObjectives(q)) do
        out[i] = { left = o.finished and 0 or math.max(1, (o.required or 0) - (o.fulfilled or 0)) }
      end
      return out
    end,
    mob = function(npcId) return ns.Mobs and ns.Mobs:Mob(npcId) end,
    source = ns.Mobs,
    size = api.MapSize,
    dropRate = function(itemId, npcId) return ask("QuestSource", "DropRate", itemId, npcId) end,
    zone = function(uiMapId) return api.MapName(uiMapId) end,
  }
end

local function killSeconds() return ns.RoutePace and ns.RoutePace:Kill() or nil end

local function restedXp() return api.RestedXP and api.RestedXP() or 0 end

local function grindRate(level, faction, spot)
  local uiMapId, x, y
  if spot then
    uiMapId, x, y = spot.uiMapId, spot.x, spot.y
  else
    uiMapId, x, y = api.PlayerMapPosition()
  end
  return ns.RouteFill
    and ns.Mobs
    and ns.RouteFill.GrindAt({
      source = ns.Mobs,
      size = api.MapSize,
      level = level,
      faction = faction,
      uiMapId = uiMapId,
      x = x,
      y = y,
      killSeconds = killSeconds(),
    })
end

local QUESTS_FIRST = 0.9

local function grindOr(level, faction, spot, share)
  return grindRate(level, faction, spot)
    or (ns.Mobs and ns.RouteFill and ns.RouteFill.EvenRate(level, killSeconds()) * (share or 1))
    or nil
end

local function xpToGo()
  local into, needed = state:Xp()
  return math.max(1, (needed or 1) - (into or 0))
end

local function campOn(uiMapId, x, y, level, faction)
  return ns.RouteFill.GrindCamp({
    source = ns.Mobs,
    size = api.MapSize,
    uiMapId = uiMapId,
    x = x,
    y = y,
    level = level,
    faction = faction,
    killSeconds = killSeconds(),
    toGo = xpToGo(),
    rested = restedXp(),
    risky = function(p) return ns.ThreatHolds ~= nil and ns.ThreatHolds:Nearby(p, level, faction) ~= nil end,
  })
end

local camps = {}
local function grindFrom()
  local taxi = api.OnTaxi and api.OnTaxi()
  local m = taxi and landingMaster()
  if m and m.point and m.world then return m.point.uiMapId, m.point.x, m.point.y, m.world, true end
  if taxi then return nil, nil, nil, nil, true end
  local uiMapId, x, y = api.PlayerMapPosition()
  return x and y and uiMapId or nil, x, y, playerPoint(), false
end

local function campHere()
  if not (ns.RouteFill and ns.Mobs) then return nil end
  local uiMapId, x, y, _, taxi = grindFrom()
  local level, faction = api.PlayerLevel() or 1, api.PlayerFaction()
  local toGo = xpToGo()
  local base = table.concat({ level, tostring(faction), math.floor(4 * math.min(restedXp(), toGo) / toGo) }, ":")
  if taxi and camps.base == base then return camps.camp end
  if not (uiMapId and x and y) then return nil end
  local key = uiMapId .. ":" .. base
  if camps.key ~= key then camps = { key = key, base = base, camp = campOn(uiMapId, x, y, level, faction) } end
  return camps.camp
end

local function campMinutes(camp, player)
  local seconds = travelSeconds(player, world(camp.point))
  return seconds and seconds / 60 + ns.RouteFill.RestedMinutes(camp.rate, restedXp(), camp.grind * camp.rate) or nil
end

local function guideCampMinutes(guide, level, faction, player, seen)
  if seen[guide.uiMapId] or guide.from > level or level > guide.to then return nil end
  local w = world({ uiMapId = guide.uiMapId, x = 0.5, y = 0.5 })
  if not (w and w.inst == player.inst) then return nil end
  seen[guide.uiMapId] = true
  local camp = campOn(guide.uiMapId, 0.5, 0.5, level, faction)
  return camp, camp and campMinutes(camp, player) or nil
end

local function bestNearbyCamp(here, current, player, taxi)
  local level, faction = api.PlayerLevel() or 1, api.PlayerFaction()
  local data, seen = ns.GeneratedAggregate, {}
  if here then
    seen[here.point.uiMapId] = true
  elseif not taxi then
    seen[current] = true
  end
  local best, least = here, here and player and campMinutes(here, player)
  for _, guide in ipairs(player and data and data.factions and data.factions[faction] or {}) do
    local camp, minutes = guideCampMinutes(guide, level, faction, player, seen)
    if minutes and (not best or (least and minutes < least)) then
      best, least = camp, minutes
    end
  end
  return best or false
end

local function campNear()
  local here = campHere()
  local current, _, _, player, taxi = grindFrom()
  if not camps.key then return here end
  if not current then
    if not taxi or camps.near == nil then return here end
    return camps.near or nil
  end
  if camps.near == nil then camps.near = bestNearbyCamp(here, current, player, taxi) end
  return camps.near or nil
end

function state:CampHere() return campHere() ~= nil end
function state:CampNear() return campNear() ~= nil end

local function grindCamp(step)
  local e = step.elements and step.elements[1]
  if not (e and e.kind == "xp" and #step.elements == 1) or ns.RoutePort.MapPoint(step.point, api.MapPosFromWorld) then
    return nil
  end
  return campNear()
end

local function grindSpot(step, ctx)
  return ns.RouteFill and ns.RouteFill.Grind(step, ctx, state) and Route:Point(step) or nil
end

local worthMemo = { key = nil, at = 0, bar = nil, worth = {} }

local function weighing(current, ctx, player)
  local step = current.guided or current.value
  local key =
    table.concat({ step.id, ctx.level, player.inst, math.floor(player.x / 100), math.floor(player.y / 100) }, "|")
  local now = api.Now()
  if worthMemo.key == key and now - worthMemo.at < ((ns.RouteFill and ns.RouteFill.TTL) or 10) then return worthMemo end
  local quests = ns.Facade.Quests
  local bar, grind
  if quests and quests.Xp then
    local xp, seen = 0, {}
    for _, e in ipairs(step.elements or {}) do
      local q = e.questId
      if q and not seen[q] and ns.RoutePort.Element(e, ctx, state) == "open" then
        seen[q], xp = true, xp + (quests:Xp(q, ctx.level) or 0)
      end
    end
    local here = xp > 0 and (travelSeconds(player, world(Route:Point(step))) or ns.RoutePort.REALIGN_FAR) or nil
    bar = here and xp * 60 / (here + ns.RoutePort.REALIGN_WORK) or 0
    grind = grindOr(ctx.level, ctx.faction, grindSpot(step, ctx), QUESTS_FIRST) or 0
  end
  worthMemo = { key = key, at = now, bar = bar, grind = grind, worth = {} }
  return worthMemo
end

local function sideWorth(q, ctx, player, w)
  if w.worth[q] == nil then
    local info = questInfo(q)
    local Fill, T, holds = ns.RouteFill, ns.Threat, ns.ThreatHolds
    local c = Fill
      and info
      and Fill.Candidate(
        q,
        api.IsQuestComplete(q) and "turnin" or "complete",
        info,
        { look = fillLook(ctx.level), player = player, ctx = ctx, killSeconds = killSeconds(), rested = restedXp() }
      )
    local a = not api.IsQuestComplete(q) and holds and holds:Assess(q, ctx.level) or nil
    local heavy, guarded = a and T and a.score >= T.SOLO_MAX * T.WARN_SHARE, c and c.warning ~= nil
    local grind = w.grind or 0
    if c and grind > 0 then
      local xp, max = api.PlayerXP()
      grind = Fill.Bar(grind, restedXp(), max - xp, c)
    end
    w.worth[q] =
      { perMinute = c and c.perMinute or 0, risky = heavy or guarded or nil, bar = w.bar and math.max(w.bar, grind) }
  end
  return w.worth[q]
end

local filled

local MEANWHILE_LOOK = 6

local function putAhead(current, step)
  current.guided, current.value, current.inserted = current.value, step, true
end

local SAME_SPOT_YARDS = 20

local WORK_POINTS = 60
local elsewhere = {}

local function indoorsOnly(o)
  for _, p in ipairs(o.points or {}) do
    if p.x >= 0 and p.y >= 0 then return false end
  end
  return #(o.points or {}) > 0
end

local function needsDungeon(info, log)
  if state:GroupQuests() then return false end
  for i, o in ipairs(info and info.objectives or {}) do
    if not objectiveDone(log, i) and indoorsOnly(o) then return true end
  end
  return false
end

local function bestWorkSpot(id, info, log, player, ctx)
  if needsDungeon(info, log) then return nil, false end
  local best, bestYards, nearOnMap, onMapYards, talk = nil, math.huge, nil, math.huge, false
  local function consider(point, name)
    local spotWorld = world(point)
    if not (spotWorld and spotWorld.inst == player.inst) then return end
    local d = (spotWorld.x - player.x) ^ 2 + (spotWorld.y - player.y) ^ 2
    local spot = { point = point, world = spotWorld, name = name }
    if d < bestYards then
      best, bestYards = spot, d
    end
    if d < onMapYards and point.uiMapId == ctx.uiMapId then
      nearOnMap, onMapYards = spot, d
    end
  end
  for i, o in ipairs(info and info.objectives or {}) do
    if not objectiveDone(log, i) then
      for _, p in ipairs(ns.RoutePort.Sample(o.points, WORK_POINTS)) do
        consider(p, o.name)
      end
    end
  end
  if not best and ns.GeneratedRoute then
    local key = tostring(ctx.variant) .. ":" .. id
    elsewhere[key] = elsewhere[key] or ns.RoutePort.Elsewhere(ns.GeneratedRoute.guides, ctx, id)
    for _, s in ipairs(elsewhere[key]) do
      local point, target = ns.RoutePort.MapPoint(s.point, api.MapPosFromWorld), nil
      for _, e in ipairs(s.elements) do
        if e.kind == "target" then target = target or e.name end
      end
      if point then
        consider(point, target)
        talk = talk or target ~= nil
      end
    end
  end
  if
    best
    and nearOnMap
    and nearOnMap.name == best.name
    and (nearOnMap.world.x - best.world.x) ^ 2 + (nearOnMap.world.y - best.world.y) ^ 2 <= SAME_SPOT_YARDS ^ 2
  then
    best = nearOnMap
  end
  return best, talk
end

local function openWork(player, current, ctx, w)
  local out = {}
  if not (player and ns.Facade.Quests) then return out end
  local here, named = {}, namedFrom(current.steps, 1)
  for _, e in ipairs(current.value.elements or {}) do
    if e.questId then here[e.questId] = true end
  end
  for _, id in ipairs(api.QuestLogIds()) do
    if
      not here[id]
      and not api.IsQuestComplete(id)
      and not (ctx.skipped and ctx.skipped[id .. ":o"])
      and not state:Held(id)
    then
      local info = questInfo(id)
      local best, talk = bestWorkSpot(id, info, api.QuestObjectives(id), player, ctx)
      if best then
        local weighed = w and sideWorth(id, ctx, player, w) or {}
        out[#out + 1] = {
          questId = id,
          questName = (info and info.name) or questName(id),
          world = best.world,
          point = best.point,
          place = best.name,
          talk = talk,
          why = named[id] and "nearby" or "off-route",
          perMinute = weighed.perMinute,
          risky = weighed.risky,
          bar = weighed.bar,
          zone = api.MapName(best.point.uiMapId),
        }
      end
    end
  end
  return out
end

local function fillCacheKey(stepId, ctx, player, log)
  local parts, skips = {}, 0
  for i, q in ipairs(log) do
    parts[i] = q .. (api.IsQuestComplete(q) and "c" or "")
  end
  for _ in pairs(ctx.skipped or {}) do
    skips = skips + 1
  end
  return table.concat({
    stepId,
    ctx.level,
    skips,
    player.inst,
    math.floor(player.x / 100),
    math.floor(player.y / 100),
    table.concat(parts, ","),
  }, "|")
end

local function cachedFillPlan(Fill, current, ctx, guides, player, grind)
  local log, now = api.QuestLogIds(), api.Now()
  local key = fillCacheKey(current.value.id, ctx, player, log)
  if filled and filled.key == key and now - filled.at < Fill.TTL then return filled.plan end
  local spot = Route:Point(current.value)
  local plan = Fill.Plan({
    guides = guides,
    ctx = ctx,
    state = state,
    log = log,
    player = player,
    look = fillLook(ctx.level),
    killSeconds = killSeconds(),
    rested = restedXp(),
    reach = ns.RoutePort.REALIGN_FAR,
    greenRange = api.QuestGreenRange and api.QuestGreenRange() or 5,
    back = world(spot),
    toGo = grind.toGo,
  }, grindOr(ctx.level, ctx.faction, spot))
  filled = { key = key, at = now, plan = plan }
  return plan
end

local function logFillChoice(stepId, plan, grind)
  local best = plan.best
  ns.Journal:AppendChanged("route-fill", best and best.questId or "grind", {
    step = stepId,
    kind = best and best.kind,
    perMinute = best and math.floor(best.perMinute),
    rate = plan.rate,
    offered = #plan.better,
    weighed = #plan.all,
    cover = plan.cover,
    toGo = grind.toGo,
  }, tostring(best and best.questId) .. "|" .. stepId)
end

local function fill(current, ctx)
  local Fill = ns.RouteFill
  if
    current.inserted
    or not Fill
    or (ns.ThreatHolds and ns.ThreatHolds.warming)
    or not ns.Features:IsOn("routeGrindFill")
  then
    return current
  end
  local grind = Fill.Grind(current.value, ctx, state)
  local data = ns.GeneratedAggregate
  local guides, player = data and data.factions and data.factions[ctx.faction], playerPoint()
  if not (grind and guides and player) then return current end
  local plan = cachedFillPlan(Fill, current, ctx, guides, player, grind)
  local stop = Fill.Stop(plan, grind)
  logFillChoice(current.value.id, plan, grind)
  if stop and not ns.RoutePort.Skipped(stop, ctx) then putAhead(current, stop) end
  return current
end

local function checkMeanwhile(self, current, ctx, st)
  self.watched = current.value.variant ~= "inserted" and current.value or nil
  local gone = absence(current.value, ctx)
  if not gone then return end
  local upcoming = ns.RoutePort.Upcoming(current.steps, ctx, st, MEANWHILE_LOOK)
  table.remove(upcoming, 1)
  local at = self:Point(current.value)
  local after = ns.RoutePort.MeanwhileStep(upcoming, {
    here = zoneOf(at and at.uiMapId or ctx.uiMapId),
    zone = function(s)
      local p = self:Point(s)
      return p and zoneOf(p.uiMapId)
    end,
    seconds = secondsFrom(world(at) or playerPoint()),
  })
  ns.Journal:AppendChanged(
    "route-meanwhile",
    after and after.step.id or "none",
    { step = current.value.id, looked = #upcoming, why = not after and "far" or nil },
    tostring(after and after.step.id) .. "|" .. current.value.id
  )
  if after then
    putAhead(
      current,
      ns.RoutePort.Meanwhile(
        current.value,
        after.step,
        gone.name,
        gone.why,
        self:View(after.step, ctx, st, nil, nil, true).text,
        gone.verdict
      )
    )
  end
end

local function sideStopFor(player, ctx, w)
  if not player then return nil end
  local worth = {}
  for _, it in ipairs(asideItems(player)) do
    local weighed = sideWorth(it.questId, ctx, player, w)
    it.perMinute, it.risky = weighed.perMinute, weighed.risky
    if ns.RoutePort.Worth(it, weighed.bar, ns.Plan:Goal()) then worth[#worth + 1] = it end
  end
  local side = ns.RoutePort.SideStop(worth)
  return side and not ns.RoutePort.Skipped(side, ctx) and side or nil
end

local function classQuestInputs(classQuests, p, st, ctx, player)
  local quests = {}
  for _, q in ipairs(classQuests and p.quests or {}) do
    local head = q.quests and q.quests[1] and actionable(q.quests[1], st, ctx.level)
    if head then
      local info = questInfo(head.questId)
      local point = info
          and (head.kind == "accept" and info.starts and info.starts[1] or head.kind == "turnin" and info.ends and info.ends[1])
        or nil
      local questWorld = world(point)
      local town, places, flight, landing = tripTo(point, questWorld, player)
      quests[#quests + 1] = {
        spellId = q.spellId,
        name = q.name,
        key = q.key,
        waited = q.waited,
        questId = head.questId,
        kind = head.kind,
        chain = head.chain,
        questName = questName(head.questId),
        point = point,
        world = questWorld,
        town = town,
        places = places,
        flight = flight,
        landing = landing,
      }
    end
  end
  return quests
end

local function logPriorityNotes(self, current, input, step)
  local far = input.farFlights[1]
  if far or self.farFlight then
    ns.Journal:AppendChanged(
      "route-fp-far",
      far and far.name or "none",
      { id = far and far.id, why = far and far.why, count = #input.farFlights, step = current.value.id },
      tostring(far and far.id) .. "|" .. tostring(far and far.why)
    )
  end
  self.farFlight = far
  local offered = step and step.why and step or nil
  if offered or self.offered then
    ns.Journal:AppendChanged("route-offer", offered and offered.id or "none", {
      why = offered and offered.why,
      candidates = #input.work,
      shown = offered ~= nil and current.value == offered or nil,
      step = (current.guided or current.value).id,
    }, tostring(offered and offered.id))
  end
  self.offered = offered
end

local function buildPriorityInput(self, current, ctx, st, flags, player, w, red, p)
  local maps, at = {}, current.value.point
  if ctx.uiMapId then maps[ctx.uiMapId] = true end
  if at and at.uiMapId then maps[at.uiMapId] = true end
  local unlearned = flags.flightPaths and ns.Flights:Unlearned(fpAhead(current.steps, current.position)) or {}
  local input = {
    stops = flags.stops,
    classQuests = flags.classQuests,
    turnIns = flags.turnIns,
    training = p,
    player = player,
    step = world(self:Point(current.value)),
    named = namedFrom(current.steps, current.position),
    trainers = flags.stops and trainerInputs(ctx.uiMapId, player) or {},
    quests = classQuestInputs(flags.classQuests, p, st, ctx, player),
    turnins = flags.turnIns and finished(player, ctx.skipped) or {},
    work = flags.turnIns and openWork(player, current, ctx, w) or {},
    goal = ns.Plan:Goal(),
    red = red,
    flightPaths = flags.flightPaths,
    unlearned = unlearned,
    learn = flags.flightPaths and self:LearnStop(self:Point(current.value), unlearned) or nil,
    shown = self.current and self.current.inserted and self.current.value.id or nil,
    maps = maps,
    level = ctx.level,
    mapLevel = mapLevelOf(current.steps),
    farFlights = {},
  }
  if flags.stops or flags.classQuests then
    input.hearth = { ready = api.HearthReady() == true, place = api.BindLocation() }
  end
  return input
end

local function applyChosenStop(self, current, ctx)
  local chosen = self:Chosen()
  if not chosen then return false end
  if ns.RoutePort.Skipped(chosen, ctx) then
    self:SetChosen(nil)
    if ns.RouteChoices then ns.RouteChoices:Forget(chosen) end
    return false
  end
  putAhead(current, chosen)
  return true
end

local function priorityFlags(training)
  return {
    stops = training ~= nil and ns.Features:IsOn("trainingStops"),
    classQuests = training ~= nil and ns.Settings:Get("classQuests") ~= "off" and ns.Settings:Get("classQuests") or nil,
    turnIns = ns.Features:IsOn("routeTurnIns"),
    flightPaths = ns.Flights ~= nil and ns.Features:IsOn("routeFlightPaths"),
  }
end

function Route:Prioritize(current, ctx, st)
  if st ~= state or applyChosenStop(self, current, ctx) then return current end
  checkMeanwhile(self, current, ctx, st)
  local training = ns.Facade.Training
  local flags = priorityFlags(training)
  current.later = (ns.ThreatHolds and ns.ThreatHolds:Later()) or ns.RoutePort.GroupLater(current.steps, ctx, st)
  local player = playerPoint()
  local w = player and weighing(current, ctx, player)
  local side, red = sideStopFor(player, ctx, w), redBack(player, current.value)
  if not (flags.stops or flags.classQuests or flags.turnIns or flags.flightPaths or #red > 0) then
    if side then putAhead(current, side) end
    return fill(current, ctx)
  end
  local p = (flags.stops or flags.classQuests) and trainingPriorities(training, ctx.level) or { quests = {} }
  local input = buildPriorityInput(self, current, ctx, st, flags, player, w, red, p)
  local step, note, later = ns.RoutePort.Priority(input)
  step = step or side
  current.note, current.later = note, later or current.later
  if step and not ns.RoutePort.Skipped(step, ctx) then putAhead(current, step) end
  logPriorityNotes(self, current, input, step)
  return fill(current, ctx)
end

for _, event in ipairs({ "SPELLS_CHANGED", "LEARNED_SPELL_IN_SKILL_LINE", "PLAYER_MONEY" }) do
  ns.Events:On(event, function()
    priorities = nil
    Route:Schedule()
  end)
end

ns.RouteStops = { GrindCamp = grindCamp, RestedXp = restedXp, Weighing = weighing, SideWorth = sideWorth }
ns.Boot:Step("Features\\Route\\Stops.lua")
