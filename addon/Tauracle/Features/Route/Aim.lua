local _, ns = ...

local api, Route, State, Trips = ns.ClientApi, ns.Facade.Route, ns.RouteState, ns.RouteTrips
local state, questInfo, npcInfo, talkIds, LETTER =
  State.Player, State.QuestInfo, State.NpcInfo, State.TalkIds, State.LETTER
local wants, objectiveDone, toFinish = State.Wants, State.ObjectiveDone, State.ToFinish
local zoneOf, world, yardsBetween, onMap, CAPITALS =
  Trips.ZoneOf, Trips.World, Trips.YardsBetween, Trips.OnMap, Trips.CAPITALS
local playerPoint, origin = Trips.PlayerPoint, Trips.Origin

local zoneAt, zoneBy = {}, nil
local function place(point, name, item)
  local m = point.uiMapId
  if zoneBy ~= api.MapZone then
    zoneAt, zoneBy = {}, api.MapZone
  end
  if m and not zoneAt[m] then zoneAt[m] = zoneOf(m) end
  return { point = point, world = world(point), name = name, item = item, zone = m and zoneAt[m] }
end

local function walks(list)
  local places, path, lines = {}, nil, nil
  for _, npc in ipairs(list) do
    if npc.paths then
      local own = not path
      if own then
        path, lines = npc.paths, {}
      end
      for _, line in ipairs(npc.paths) do
        local walk = {}
        for _, xy in ipairs(line.points) do
          walk[#walk + 1] = place({ uiMapId = line.uiMapId, x = xy[1], y = xy[2] }, npc.name)
          places[#places + 1] = walk[#walk]
        end
        if own then lines[#lines + 1] = walk end
      end
    else
      for _, p in ipairs(npc.points or {}) do
        places[#places + 1] = place(p, npc.name)
      end
    end
  end
  return places, path, lines
end

Route.CARAVAN = 0.1

local function caravanStop(stop, lines)
  for _, walk in ipairs(stop and lines or {}) do
    for _, p in ipairs(walk) do
      if
        p.point.uiMapId == stop.uiMapId
        and math.sqrt((p.point.x - stop.x) ^ 2 + (p.point.y - stop.y) ^ 2) > Route.CARAVAN
      then
        return stop
      end
    end
  end
  return nil
end

local function closestGiver(list, at)
  local best, bestD = nil, math.huge
  for _, npc in ipairs(list) do
    for _, p in ipairs((walks({ npc }))) do
      local d = yardsBetween(p.world, at)
      if d < bestD then
        best, bestD = npc, d
      end
    end
  end
  return best
end

local function stepTarget(step)
  for _, t in ipairs(step.elements) do
    if t.kind == "target" and t.name then return t.name end
  end
  return nil
end

local function filterNearGuide(places, guide)
  local area, near = ns.RouteGuide and ns.RouteGuide.AREA or 40, {}
  for _, p in ipairs(places) do
    if yardsBetween(p.world, guide) <= area then near[#near + 1] = p end
  end
  return #near > 0 and near or places
end

local function npcPlaces(step, e, info)
  local wanted = {}
  for _, t in ipairs(step.elements) do
    if t.kind == "target" and t.name then wanted[t.name] = true end
  end
  local found, named = {}, {}
  for _, id in ipairs(talkIds(e, info)) do
    local npc = npcInfo(id)
    if npc then
      found[#found + 1] = npc
      if wanted[npc.name] then named[#named + 1] = npc end
    end
  end
  local list = #named > 0 and named or found
  local guide = step.point and world((ns.RoutePort.MapPoint(step.point, api.MapPosFromWorld)))
  local giver = #list > 1 and closestGiver(list, guide or origin())
  local places, path, lines = walks(giver and { giver } or list)
  if guide and not path then places = filterNearGuide(places, guide) end
  return places, path, lines
end

local function sourcedBy(o, name)
  for _, id in ipairs(o.npcs or {}) do
    local npc = npcInfo(id)
    if npc and npc.name == name then return true end
  end
  for _, rows in ipairs({ o.objects or {}, o.mobs or {} }) do
    for _, row in ipairs(rows) do
      if row.name == name then return true end
    end
  end
  return false
end

local function aimsAtObjective(step, e, info)
  if not e.item then return true end
  local target = stepTarget(step)
  for _, o in ipairs(info.objectives or {}) do
    if o.kind == "item" and o.id == e.item then return not target or sourcedBy(o, target) end
  end
  return false
end

local function stepSpot(step)
  local spots = ns.QuestSpots
  if not spots then return nil end
  for _, e in ipairs(step.elements) do
    local info = e.kind == "complete" and e.questId and questInfo(e.questId)
    if
      e.kind == "complete"
      and e.questId
      and state:InLog(e.questId)
      and not (info and not aimsAtObjective(step, e, info))
    then
      local objectives = api.QuestObjectives(e.questId)
      local data = e.item and (questInfo(e.questId) or {}).objectives or {}
      for i = 1, math.max(#objectives, e.objective or 0, #data) do
        if wants(e, i, data[i]) and not objectiveDone(objectives, i) then
          local spot = spots:Best(e.questId, i)
          if spot then return spot end
        end
      end
    end
  end
  return nil
end

local WIDEN_REACH = 200

local function spotKey(p) return string.format("%d:%.4f:%.4f", p.uiMapId, p.x, p.y) end

local function classifyDropMobs(npcs, top, faction)
  local over, able = {}, {}
  for _, id in ipairs(npcs or {}) do
    local npc = npcInfo(id)
    if npc and npc.name then
      local friendly = npc.friendly == "AH" or (npc.friendly ~= nil and npc.friendly == LETTER[faction])
      if friendly or (npc.minLevel or 0) <= top then
        able[npc.name] = true
      else
        over[npc.name] = true
      end
    end
  end
  return over, able
end

local function markMobSpots(mobs, match, shut, value)
  for _, mob in ipairs(mobs) do
    if match(mob.name) then
      shut = shut or {}
      for _, p in ipairs(mob.points or {}) do
        shut[spotKey(p)] = value
      end
    end
  end
  return shut
end

local function beyondHim(o)
  if o.kind ~= "item" or not o.mobs then return nil end
  local top, faction = (api.PlayerLevel() or 60) + ns.RoutePort.REALIGN_RED, api.PlayerFaction and api.PlayerFaction()
  local over, able = classifyDropMobs(o.npcs, top, faction)
  local shut = markMobSpots(o.mobs, function(name) return over[name] and not able[name] end, nil, true)
  if not shut then return nil end
  markMobSpots(o.mobs, function(name) return able[name] end, shut, nil)
  for _, p in ipairs(o.points or {}) do
    if not shut[spotKey(p)] then return shut end
  end
  return nil
end

local function hasZonePlace(out, guideZone)
  for _, p in ipairs(out) do
    if p.zone == guideZone then return true end
  end
  return false
end

local function widenItemPlaces(o, rows, out, shut, guideZone, guideWorld)
  for _, mob in ipairs(o.mobs or {}) do
    for _, p in ipairs(mob.points or {}) do
      if not (shut and shut[spotKey(p)]) then out[#out + 1] = place(p, mob.name, o.name) end
    end
  end
  if rows then
    for _, p in ipairs(o.points or {}) do
      out[#out + 1] = place(p, o.name)
    end
  end
  local zone = {}
  for _, p in ipairs(out) do
    if p.zone == guideZone and yardsBetween(p.world, guideWorld) <= WIDEN_REACH then zone[#zone + 1] = p end
  end
  return zone
end

local function itemPlaces(o, src, guideZone, guideWorld)
  local rows = src and ((src.kind == "object" and src.objects) or (src.kind == "npc" and src.npcs))
  local out, shut = {}, beyondHim(o)
  if rows then
    for _, row in ipairs(rows) do
      for _, p in ipairs(row.points or {}) do
        out[#out + 1] = place(p, row.name, o.name)
      end
    end
  else
    for _, p in ipairs(o.points or {}) do
      if not (shut and shut[spotKey(p)]) then out[#out + 1] = place(p, o.name) end
    end
  end
  if not guideZone or o.kind ~= "item" or hasZonePlace(out, guideZone) then return out, rows end
  return widenItemPlaces(o, rows, out, shut, guideZone, guideWorld), nil
end

local CAPITAL = {}
for _, uiMapId in ipairs(CAPITALS) do
  CAPITAL[uiMapId] = true
end

local function cityCopies(found, guideZone)
  if not guideZone or CAPITAL[guideZone] then return found end
  local onZone = {}
  for _, p in ipairs(found) do
    if p.zone == guideZone and p.name then onZone[p.name] = true end
  end
  local out = {}
  for i, p in ipairs(found) do
    out[i] = p
    if p.name and onZone[p.name] and CAPITAL[p.point.uiMapId] and p.world then
      local at = onMap(p.world, guideZone)
      if at then out[i] = place(at, p.name, p.item) end
    end
  end
  return out
end

local function usesItem(step)
  for _, e in ipairs(step.elements) do
    if e.kind == "use" and e.itemId then return true end
  end
  return false
end

local function hasPendingObject(used, objectives, log)
  if not used then return false end
  for i, o in ipairs(objectives or {}) do
    if o.kind == "object" and #(o.points or {}) > 0 and not objectiveDone(log, i) then return true end
  end
  return false
end

local function addExtraObjectivePlaces(e, info, log, places, need)
  for _, o in ipairs(info.extraObjectives or {}) do
    if o.index and not e.item and (not e.objective or e.objective == o.index) and not objectiveDone(log, o.index) then
      need.count = need.count + 1
      for _, p in ipairs(o.points or {}) do
        places[#places + 1] = place(p, o.text)
      end
    end
  end
end

local function objectivePlaces(e, info, places, seen, need, guideZone, guideWorld, used)
  local log = api.QuestObjectives(e.questId)
  local objectFirst = hasPendingObject(used, info.objectives, log)
  for i, o in ipairs(info.objectives or {}) do
    local key = e.questId .. ":" .. tostring(i)
    if not seen[key] and wants(e, i, o) and not objectiveDone(log, i) and (not objectFirst or o.kind == "object") then
      seen[key] = true
      need.count = need.count + 1
      if o.vendors then need.sold = (need.sold or 0) + 1 end
      local src = o.kind == "item" and ns.QuestRules and ns.QuestRules.ItemSource(o, npcInfo)
      local found, rows = itemPlaces(o, src, guideZone, guideWorld)
      need.npc = rows and src.kind == "npc" and rows[1] or nil
      for _, p in ipairs(cityCopies(found, guideZone)) do
        places[#places + 1] = p
      end
    end
  end
  addExtraObjectivePlaces(e, info, log, places, need)
end

Route.sightings = {}
local function sighted(npcId, via)
  if npcId then Route.sightings[npcId] = { at = api.Now(), via = via } end
end

local function notePlate(npcId)
  if Route.friendlyPlates or not npcId then return end
  local npc = npcInfo(npcId)
  Route.friendlyPlates = npc ~= nil and npc.friendly ~= nil and npc.friendly == LETTER[api.PlayerFaction()] or nil
end

local FRIENDLY_NPC_PLATES = { "nameplateShowFriendlyNPCs", "nameplateShowFriends" }

local function nameplateHint()
  local c = ns.Plan:Character()
  if c.nameplateHint or Route.friendlyPlates or not api.GetCVar then return end
  local on
  for _, name in ipairs(FRIENDLY_NPC_PLATES) do
    on = on or api.GetCVar(name)
  end
  if on == nil or on == "1" then return end
  c.nameplateHint = api.Now()
  ns.Notices:Say(
    "Tauracle: turn on nameplates for friendly NPCs so the route can tell when a quest giver is away"
      .. " (look for Nameplates in the game's options)."
  )
  ns.Journal:Append("route-nameplates", "hint", { cvar = on })
end

local function absentTarget(step, ctx)
  for _, e in ipairs(step.elements or {}) do
    if (e.kind == "accept" or e.kind == "turnin") and e.questId and ns.RoutePort.Element(e, ctx, state) == "open" then
      local info = questInfo(e.questId)
      local ids = talkIds(e, info)
      local npc = ids[1] and npcInfo(ids[1])
      local why = info and ns.RoutePort.MayBeAbsent(step, e, info, npc)
      if not why or #ids == 0 then return nil end
      local places = npcPlaces(step, e, info)
      return {
        questId = e.questId,
        npcIds = ids,
        name = (places[1] and places[1].name) or (npc and npc.name),
        why = why,
        places = places,
      }
    end
  end
  return nil
end

local function refreshWatchSightings(watch, target, now)
  for _, id in ipairs(target.npcIds) do
    local s = Route.sightings[id]
    if s and (not watch.seen or s.at > watch.seen) then
      watch.seen, watch.via = s.at, s.via
    end
  end
  for _, shown in ipairs(api.NameplateNpcIds and api.NameplateNpcIds() or {}) do
    notePlate(shown)
    for _, id in ipairs(target.npcIds) do
      if shown == id then
        sighted(id, "nameplate")
        watch.seen, watch.via = now, "nameplate"
      end
    end
  end
  local sight = api.UnitInSight and target.name and api.UnitInSight(target.name)
  if sight then
    watch.seen, watch.via = now, sight
  end
end

local function isNearPlaces(places, player)
  if not player then return false end
  local limitSq = ns.RoutePort.ABSENT_YARDS ^ 2
  for _, p in ipairs(places) do
    local w = p.world
    if w and w.inst == player.inst and (w.x - player.x) ^ 2 + (w.y - player.y) ^ 2 <= limitSq then return true end
  end
  return false
end

local function recordAbsenceTransition(watch, step, verdict, now)
  watch.verdict = verdict
  if verdict and not watch.absent then
    watch.absent = now
    ns.Journal:Append("route-absent", watch.name or "?", {
      step = step.id,
      quest = watch.questId,
      why = watch.why,
      verdict = verdict,
      seconds = watch.since and (now - watch.since) or nil,
      seen = watch.via,
    })
  elseif not verdict and watch.absent then
    watch.absent, watch.taken = nil, nil
    ns.Journal:Append(
      "route-absent",
      watch.name or "?",
      { step = step.id, quest = watch.questId, verdict = "back", seen = watch.via }
    )
  end
end

local function absence(step, ctx)
  if step.variant == "inserted" then return nil end
  local target = absentTarget(step, ctx)
  if not target then
    Route.watch = nil
    return nil
  end
  if not (Route.watch and Route.watch.stepId == step.id and Route.watch.questId == target.questId) then
    Route.watch =
      { stepId = step.id, questId = target.questId, npcIds = target.npcIds, name = target.name, why = target.why }
    nameplateHint()
  end
  local watch, now = Route.watch, api.Now()
  refreshWatchSightings(watch, target, now)
  watch.since = isNearPlaces(target.places, playerPoint()) and (watch.since or now) or nil
  local verdict = ns.RoutePort.Absent(watch, now)
  if verdict == "unseen" and not Route.friendlyPlates then verdict = nil end
  recordAbsenceTransition(watch, step, verdict, now)
  return verdict and watch or nil
end

local function talked()
  local id = api.TalkingNpcId and api.TalkingNpcId("npc")
  sighted(id, "talk")
  local watch = Route.watch
  if not (watch and id) then return end
  local mine = false
  for _, n in ipairs(watch.npcIds) do
    mine = mine or n == id
  end
  if not mine then return end
  local offered = false
  local _, available = api.GossipQuests()
  local _, greeting = api.GreetingQuests()
  for _, list in ipairs({ available or {}, greeting or {} }) do
    for _, q in ipairs(list) do
      offered = offered or q.id == watch.questId
    end
  end
  if api.QuestId and api.QuestId() == watch.questId then offered = true end
  watch.taken = not offered and api.Now() or nil
end

local loopAt, trailAt = {}, {}

local function targetMacroSlot()
  local setup = ns.Facade.CombatSetup
  if not (setup and setup.SLOTS and setup.SlotLabel and api.MacroSlot) then return nil end
  if not (ns.Settings:Option("targetMacro") and ns.Features:IsOn("targetMacro")) then return nil end
  local slot = api.MacroSlot("TAUR_Target", setup.SLOTS)
  if not slot then return nil end
  return setup.SlotLabel(slot, setup.ClassPages(ns.GeneratedPlan and ns.GeneratedPlan.barRoles, api.PlayerClass()))
end

local function patrolTexts(aim, sight)
  local name = aim.name or "This NPC"
  if aim.mode == "sight" then
    local slot = targetMacroSlot()
    local brief = name .. " in sight" .. (slot and (", TAUR_Target on " .. slot) or "")
    local how = sight == "target" and "you have it targeted" or "its nameplate shows"
    return brief,
      name
        .. " in sight ("
        .. how
        .. "): the arrow stays on its path"
        .. (slot and ("; TAUR_Target on " .. slot .. " targets it") or "")
  end
  local brief = name .. " walks a path, following it"
  if aim.mode == "trail" then
    return brief,
      string.format(
        "%s walks a path: the arrow leads along its walk, point %d of %d; the line on the map shows the rest",
        name,
        aim.at,
        aim.count
      )
  end
  return brief,
    name
      .. " walks a path: the arrow points at its nearest point until you reach it, then leads along its walk; the line on the map shows the rest"
end

local function resolveNpcAim(step, e, info, guidePoint)
  local places, path, lines = npcPlaces(step, e, info)
  local waitFor
  local stand = e.kind == "accept"
    and math.floor((info.special or 0) / 2) % 2 == 1
    and info.starts
    and caravanStop(info.starts[1], lines)
  if stand then
    places, path, lines, waitFor =
      { place(stand, places[1] and places[1].name) }, nil, nil, places[1] and places[1].name or "the quest giver"
  end
  local ids = talkIds(e, info)
  if #places == 0 and #ids == 0 and not guidePoint and not (e.kind == "accept" and info.startItem) then
    for _, p in ipairs((e.kind == "accept" and info.starts or info.ends) or {}) do
      places[#places + 1] = place(p)
    end
  end
  return places, path, lines, waitFor
end

local function applyOpenElement(data, step, e, guidePoint, guideZone)
  local info = questInfo(e.questId)
  if e.kind == "complete" and not (info and not aimsAtObjective(step, e, info)) then
    data.area = true
    if info and data.kind ~= "npc" then
      data.kind = "area"
      objectivePlaces(
        e,
        info,
        data.places,
        data.seen,
        data.need,
        guideZone,
        guidePoint and world(guidePoint),
        usesItem(step)
      )
    end
  elseif (e.kind == "accept" or e.kind == "turnin") and not data.kind and info then
    data.places, data.path, data.lines, data.waitFor = resolveNpcAim(step, e, info, guidePoint)
    data.kind = #data.places > 0 and "npc" or nil
  end
end

local function collectFallbackFinish(data, step, ctx)
  for _, e in ipairs(step.elements) do
    local info = toFinish(e, ctx, state) and questInfo(e.questId)
    if info then
      objectivePlaces({ questId = e.questId }, info, data.places, data.seen, data.need)
      if #data.places > 0 then
        data.kind, data.area, data.finishing = "area", true, true
      end
    end
  end
end

local function collectAimData(step, ctx, guidePoint, guideZone)
  local data = { places = {}, seen = {}, area = false, need = { count = 0 } }
  local anyOpen = false
  for _, e in ipairs(step.elements) do
    if e.questId and ns.RoutePort.Element(e, ctx, state) == "open" then
      anyOpen = true
      applyOpenElement(data, step, e, guidePoint, guideZone)
    end
  end
  if not anyOpen then collectFallbackFinish(data, step, ctx) end
  if data.kind == "area" and data.need.count == 1 and data.need.npc and data.need.npc.paths then
    data.places, data.path, data.lines = walks({ data.need.npc })
    data.kind = "npc"
  end
  return data
end

local function buildStepLoop(step)
  local loop = {}
  local function add(p)
    local point = ns.RoutePort.MapPoint(p, api.MapPosFromWorld)
    if point then loop[#loop + 1] = place(point) end
  end
  add(step.point)
  for _, p in ipairs(step.points) do
    add(p)
  end
  return loop
end

local function annotateAim(aim, step, input, data, sight)
  aim.path, aim.finishing = data.path, data.finishing
  if data.waitFor then
    aim.brief, aim.text =
      data.waitFor .. " gives it here", data.waitFor .. " gives the quest at the arrow: if nobody is there, wait"
  end
  if aim.mode == "loop" then
    loopAt[step.id] = aim.at
    aim.text = string.format("Arrow: guide waypoint %d of %d", aim.at, aim.count)
  elseif input.lines then
    trailAt[step.id] = aim.trail
    aim.brief, aim.text = patrolTexts(aim, sight)
    aim.patrol = true
  elseif aim.mode == "spawn" and aim.name then
    local what = aim.item and (aim.name .. ", for " .. aim.item) or (aim.name .. " you still need")
    aim.text = (aim.area and "In the area: the arrow leads on to " or "Arrow: the nearest ") .. what
  end
  return aim
end

local function buildAimInput(step, ctx, data, guideZone)
  local input = {
    kind = data.kind,
    places = data.places,
    path = data.path ~= nil,
    player = origin(),
    zone = guideZone,
    hostile = data.kind == "area" and api.HostileTarget and api.HostileTarget() or false,
    stay = data.need.count > 0 and data.need.sold == data.need.count,
  }
  if data.kind == "area" and ns.ThreatHolds and ns.Features:IsOn("threatHold") then
    local level, faction = ctx.level or api.PlayerLevel() or 1, api.PlayerFaction()
    input.risky = function(p) return p.point ~= nil and ns.ThreatHolds:Nearby(p.point, level, faction) ~= nil end
  end
  local sight
  if data.kind == "npc" and data.lines then
    sight = api.UnitInSight and api.UnitInSight(data.places[1].name) or nil
    input.lines, input.trail, input.sight = data.lines, trailAt[step.id], sight ~= nil
  end
  if #data.places == 0 and step.points then
    input.loop, input.wrap, input.at = buildStepLoop(step), data.area, loopAt[step.id]
  end
  return input, sight
end

function Route:Aim(step, ctx)
  if not ns.RouteGuide then return nil end
  ctx = ctx or self:Context()
  local guidePoint = step.point and ns.RoutePort.MapPoint(step.point, api.MapPosFromWorld)
  local guideZone = guidePoint and zoneOf(guidePoint.uiMapId)
  local data = collectAimData(step, ctx, guidePoint, guideZone)
  local input, sight = buildAimInput(step, ctx, data, guideZone)
  local aim = ns.RouteGuide.Aim(input)
  if not aim then return nil end
  return annotateAim(aim, step, input, data, sight)
end

local function openObjectives(step, ctx)
  local out, seen = {}, {}
  for _, e in ipairs(step.elements) do
    local info = e.questId
      and (e.kind == "complete" and ns.RoutePort.Element(e, ctx, state) == "open" or toFinish(e, ctx, state))
      and questInfo(e.questId)
    if info then
      local log = api.QuestObjectives(e.questId)
      for i, o in ipairs(info.objectives or {}) do
        local key = e.questId .. ":" .. i
        if not seen[key] and wants(e, i, o) and not objectiveDone(log, i) then
          seen[key] = true
          out[#out + 1] = { objective = o, required = log[i] and log[i].required or o.required or o.count }
        end
      end
    end
  end
  return out
end

function Route:Kills(step, ctx)
  local out = {}
  for _, row in ipairs(openObjectives(step, ctx or self:Context())) do
    local o = row.objective
    if o.kind == "creature" or o.kind == "killcredit" then
      out[#out + 1] = { name = o.name, points = o.points or {} }
    elseif o.kind == "item" then
      for _, mob in ipairs(o.mobs or {}) do
        out[#out + 1] = { name = mob.name or o.name, points = mob.points or {} }
      end
    end
  end
  return out
end

function Route:Targets(step, ctx)
  local out = {}
  for _, row in ipairs(openObjectives(step, ctx or self:Context())) do
    local kind, npcs = row.objective.kind, row.objective.npcs or {}
    local alone = kind == "creature" or kind == "killcredit" or nil
    if (alone or kind == "item") and #npcs == 1 and row.required == 1 then
      out[#out + 1] = { npcId = npcs[1], alone = alone }
    end
  end
  return out
end

ns.Events:On("NAME_PLATE_UNIT_ADDED", function(unit)
  local npcId = unit and api.UnitNpcId(unit)
  notePlate(npcId)
  sighted(npcId, "nameplate")
end)
ns.Events:On("UPDATE_MOUSEOVER_UNIT", function() sighted(api.UnitNpcId("mouseover"), "mouseover") end)
ns.Events:On("PLAYER_TARGET_CHANGED", function() sighted(api.UnitNpcId("target"), "target") end)
for _, event in ipairs({ "GOSSIP_SHOW", "QUEST_GREETING", "QUEST_DETAIL" }) do
  ns.Events:On(event, function()
    talked()
    Route:Schedule()
  end)
end

ns.RouteAim = { StepSpot = stepSpot, Absence = absence }
ns.Boot:Step("Features\\Route\\Aim.lua")
