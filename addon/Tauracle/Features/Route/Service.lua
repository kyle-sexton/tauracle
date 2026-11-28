local _, ns = ...

local api = ns.ClientApi

local turnedIn, levelUp = {}, nil

local before, beforeFrom = {}, nil
local function prerequisites(q)
  if beforeFrom ~= ns.Sources then before, beforeFrom = {}, ns.Sources end
  if before[q] == nil and ns.Sources then
    local answer = ns.Sources:Ask("QuestSource", "Prerequisites", q)
    before[q] = answer and answer.value or false
  end
  return before[q] or nil
end

local function questName(q)
  local p = prerequisites(q)
  return p and p.name or ("quest " .. q)
end

local state = {
  Done = function(_, q) return turnedIn[q] == true or api.IsQuestCompleted(q) end,
  InLog = function(_, q) return not turnedIn[q] and api.IsQuestInLog(q) end,
  Complete = function(_, q) return api.IsQuestComplete(q) end,
  Objective = function(_, q, i) return api.QuestObjectiveDone(q, i) end,
  Level = function() return math.max(levelUp or 0, api.PlayerLevel() or 1) end,
  Xp = function() return api.PlayerXP() end,
  Bound = function(_, areaId) return api.BoundAt(areaId) end,
  KnowsFlight = function(_, location) return ns.Flights and ns.Flights:Knows(location) end,
  Waits = function(self, q)
    local p = prerequisites(q)
    if not p then return nil end
    for _, id in ipairs(p.exclusive) do
      if self:Done(id) or self:InLog(id) then return { took = id } end
    end
    for _, id in ipairs(p.group) do
      if not self:Done(id) then return { needs = id } end
    end
    if #p.single == 0 then return nil end
    local needs = p.single[1]
    for _, id in ipairs(p.single) do
      if self:Done(id) then return nil end
      if self:InLog(id) then needs = id end
    end
    return { needs = needs }
  end,
}

local Route = {}

function Route:Context()
  local safe, choices = ns.Plan:Safe(), ns.RouteChoices
  return {
    class = api.PlayerClass(), race = api.PlayerRaceFile(), faction = api.PlayerFaction(), level = state:Level(),
    game = "FOREVER", gender = api.PlayerGender(), locale = api.Locale(), uiMapId = (api.PlayerMapPosition()),
    mode = ns.Plan:Mode(), safe = safe, variant = safe and "survival" or "standard",
    skipped = choices and choices:Skipped(), excluded = choices and choices:Excluded(),
  }
end

function Route:Current(ctx, st)
  ctx, st = ctx or self:Context(), st or state
  if ctx.mode == "complete" or not ns.Sources then return nil end
  for _, answer in ipairs(ns.Sources:Answers("RouteSource", "StepsFor", ctx)) do
    if ns.RoutePort.Serves(answer.value, ctx.level) then
      local step, position, waiting = ns.RoutePort.Current(answer.value, ctx, st)
      if step then
        return self:Prioritize({ value = step, position = position, provenance = answer.provenance, steps = answer.value, waiting = waiting }, ctx, st)
      end
    end
  end
  return nil
end

function Route:Window(ctx, st)
  ctx, st = ctx or self:Context(), st or state
  local current = self:Current(ctx, st)
  if not current then return nil end
  return ns.RoutePort.Window(current.steps, ctx, st), ctx, st
end

function Route:GuideReward(questId, ctx)
  ctx = ctx or self:Context()
  if not ns.Sources then return nil end
  for _, answer in ipairs(ns.Sources:Answers("RouteSource", "StepsFor", ctx)) do
    for _, step in ipairs(answer.value) do
      for _, element in ipairs(step.elements) do
        if element.reward and element.kind == "turnin" and element.questId == questId and ns.RouteFilter.Applies(element.filter, ctx)
          and ns.RouteFilter.Applies(step.filter, ctx) then
          return element.reward
        end
      end
    end
  end
  return nil
end

function Route:Point(step) return (ns.RoutePort.MapPoint(step.point, api.MapPosFromWorld)) end

local function stepSpot(step)
  local spots = ns.QuestSpots
  if not spots then return nil end
  for _, e in ipairs(step.elements) do
    if e.kind == "complete" and e.questId and state:InLog(e.questId) then
      local objectives = api.QuestObjectives(e.questId)
      for i = 1, math.max(#objectives, e.objective or 0) do
        if (not e.objective or e.objective == i) and not (objectives[i] and objectives[i].finished) then
          local spot = spots:Best(e.questId, i)
          if spot then return spot end
        end
      end
    end
  end
  return nil
end

local function world(point)
  if not point then return nil end
  local x, y, inst = api.MapToWorld(point.uiMapId, point.x, point.y)
  return x and { x = x, y = y, inst = inst } or nil
end

local travel
local function travelData()
  if travel then return travel end
  local function ask(method, ...)
    local answer = ns.Sources and ns.Sources:Ask("SpotSource", method, ...)
    return answer and answer.value or {}
  end
  travel = { ports = {}, crossings = {} }
  for _, p in ipairs(ask("Ports", api.PlayerFaction())) do
    p.world = world(p.point)
    if p.world then travel.ports[#travel.ports + 1] = p end
  end
  for _, c in ipairs(ask("Crossings")) do
    c.world = world(c.point)
    if c.world then travel.crossings[#travel.crossings + 1] = c end
  end
  return travel
end

local LETTER = { Horde = "H", Alliance = "A" }
local trainersOf
local function classTrainers()
  if trainersOf then return trainersOf end
  local flags = ns.Sources and ns.Sources:Ask("QuestSource", "NpcFlags")
  flags = flags and flags.value
  if not (flags and flags.TRAINER) then return {} end
  local answer = ns.Sources:Ask("QuestSource", "NpcsWithFlags", { TRAINER = flags.TRAINER })
  local class, faction = api.PlayerClass() or "", api.PlayerFaction()
  local title = string.upper(string.sub(class, 1, 1)) .. string.lower(string.sub(class, 2)) .. " Trainer"
  trainersOf = {}
  for _, npc in ipairs(answer and answer.value and answer.value.TRAINER or {}) do
    local friendly = npc.friendly == nil or npc.friendly == "AH" or npc.friendly == LETTER[faction]
    local point = npc.points and npc.points[1]
    if npc.subName == title and friendly and point then trainersOf[#trainersOf + 1] = { id = npc.id, name = npc.name, point = point } end
  end
  return trainersOf
end

local placesAt = {}
local function placesOn(uiMapId)
  if not placesAt[uiMapId] then
    local names = {}
    for areaId, on in pairs(ns.AreaToUiMap or {}) do
      local name = on == uiMapId and api.AreaName(areaId)
      if name then names[name] = true end
    end
    placesAt[uiMapId] = names
  end
  return placesAt[uiMapId]
end

local quests = {}
local function questInfo(q)
  if quests[q] == nil then
    local answer = ns.Sources and ns.Sources:Ask("QuestSource", "Quest", q)
    quests[q] = answer and answer.value or false
  end
  return quests[q] or nil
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
local function namedFrom(steps, position)
  local last = namedAt[steps]
  if not last then
    last = {}
    for i, step in ipairs(steps) do
      for _, e in ipairs(step.elements) do if e.questId then last[e.questId] = i end end
    end
    namedAt[steps] = last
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

local function finished(player, skipped)
  local out, quests = {}, ns.Facade.Quests
  for _, id in ipairs(quests and quests.Finished and quests:Finished() or {}) do
    local info = not (skipped and skipped[id .. ":t"]) and questInfo(id)
    local best, bestWorld, bestYards = nil, nil, math.huge
    for _, p in ipairs(info and info.ends or {}) do
      local w = world(p)
      local yards = (w and player and w.inst == player.inst) and ((w.x - player.x) ^ 2 + (w.y - player.y) ^ 2) or math.huge
      if w and (not best or yards < bestYards) then best, bestWorld, bestYards = p, w, yards end
    end
    if best then out[#out + 1] = { questId = id, questName = info.name or questName(id), point = best, world = bestWorld } end
  end
  return out
end

function Route:Prioritize(current, ctx, st)
  if st ~= state then return current end
  local training = ns.Facade.Training
  local stops = training ~= nil and ns.Features:IsOn("trainingStops")
  local classQuests = training ~= nil and ns.Features:IsOn("classQuests")
  local turnIns = ns.Features:IsOn("routeTurnIns")
  if not (stops or classQuests or turnIns) then return current end
  local p = (stops or classQuests) and trainingPriorities(training, ctx.level) or { quests = {} }
  local px, py, pinst = api.PlayerWorldPosition()
  local player = px and { x = px, y = py, inst = pinst } or nil
  local input = { stops = stops, classQuests = classQuests, turnIns = turnIns, training = p, player = player,
    step = world(self:Point(current.value)), named = namedFrom(current.steps, current.position), trainers = {}, quests = {},
    turnins = turnIns and finished(player, ctx.skipped) or {} }
  if stops then
    input.hearth = { ready = api.HearthReady() == true, place = api.BindLocation() }
    for _, t in ipairs(classTrainers()) do
      local town = api.MapName(t.point.uiMapId)
      input.trainers[#input.trainers + 1] = { id = t.id, name = t.name, point = t.point, world = world(t.point), town = town,
        places = placesOn(t.point.uiMapId), flight = town ~= nil and ns.Flights ~= nil and ns.Flights:Knows(town) == true }
    end
  end
  for _, q in ipairs(classQuests and p.quests or {}) do
    local head = q.quests and q.quests[1] and actionable(q.quests[1], st, ctx.level)
    if head then
      local info, point = questInfo(head.questId), nil
      if info and head.kind == "accept" then point = info.starts and info.starts[1] end
      if info and head.kind == "turnin" then point = info.ends and info.ends[1] end
      input.quests[#input.quests + 1] = { spellId = q.spellId, name = q.name, key = q.key, waited = q.waited, questId = head.questId,
        kind = head.kind, chain = head.chain, questName = questName(head.questId), point = point, world = world(point) }
    end
  end
  local step, note = ns.RoutePort.Priority(input)
  current.note = note
  if step and not ns.RoutePort.Skipped(step, ctx) then current.guided, current.value, current.inserted = current.value, step, true end
  return current
end

local npcs = {}
local function npcInfo(id)
  if npcs[id] == nil then
    local answer = ns.Sources and ns.Sources:Ask("QuestSource", "Npc", id)
    npcs[id] = answer and answer.value or false
  end
  return npcs[id] or nil
end

local function place(point, name, item) return { point = point, world = world(point), name = name, item = item } end

local function walks(list)
  local places, path, lines = {}, nil, nil
  for _, npc in ipairs(list) do
    if npc.paths then
      local own = not path
      if own then path, lines = npc.paths, {} end
      for _, line in ipairs(npc.paths) do
        local walk = {}
        for _, xy in ipairs(line.points) do
          walk[#walk + 1] = place({ uiMapId = line.uiMapId, x = xy[1], y = xy[2] }, npc.name)
          places[#places + 1] = walk[#walk]
        end
        if own then lines[#lines + 1] = walk end
      end
    else
      for _, p in ipairs(npc.points or {}) do places[#places + 1] = place(p, npc.name) end
    end
  end
  return places, path, lines
end

local function npcPlaces(step, e, info)
  local wanted
  for _, t in ipairs(step.elements) do if t.kind == "target" then wanted = wanted or t.name end end
  local found, named = {}, {}
  for _, id in ipairs((e.kind == "accept" and info.starters or info.finishers) or {}) do
    local npc = npcInfo(id)
    if npc then
      found[#found + 1] = npc
      if npc.name == wanted then named[#named + 1] = npc end
    end
  end
  return walks(#named > 0 and named or found)
end

local function objectivePlaces(e, info, places, seen, need)
  local log = api.QuestObjectives(e.questId)
  local function needed(i)
    local key = e.questId .. ":" .. tostring(i)
    if seen[key] or (e.objective and e.objective ~= i) or (log[i] and log[i].finished) then return false end
    seen[key] = true
    return true
  end
  for i, o in ipairs(info.objectives or {}) do
    if needed(i) then
      need.count = need.count + 1
      local src = o.kind == "item" and ns.QuestRules and ns.QuestRules.ItemSource(o, npcInfo)
      local rows = src and ((src.kind == "object" and src.objects) or (src.kind == "npc" and src.npcs))
      need.npc = rows and src.kind == "npc" and rows[1] or nil
      if rows then
        for _, row in ipairs(rows) do
          for _, p in ipairs(row.points or {}) do places[#places + 1] = place(p, row.name, o.name) end
        end
      else
        for _, p in ipairs(o.points or {}) do places[#places + 1] = place(p, o.name) end
      end
    end
  end
  for _, o in ipairs(info.extraObjectives or {}) do
    if o.index and (not e.objective or e.objective == o.index) and not (log[o.index] and log[o.index].finished) then
      need.count = need.count + 1
      for _, p in ipairs(o.points or {}) do places[#places + 1] = place(p, o.text) end
    end
  end
end

local loopAt, trailAt = {}, {}

local function targetMacroSlot()
  local setup = ns.Facade.CombatSetup
  if not (setup and setup.SLOTS and setup.SlotLabel and api.MacroSlot) then return nil end
  if not (ns.Settings:Option("targetMacro") and ns.Features:IsOn("targetMacro")) then return nil end
  local slot = api.MacroSlot("TAUR_Target", setup.SLOTS)
  return slot and setup.SlotLabel(slot) or nil
end

local function patrolTexts(aim, sight)
  local name = aim.name or "This NPC"
  if aim.mode == "sight" then
    local slot = targetMacroSlot()
    local brief = name .. " in sight" .. (slot and (", TAUR_Target on " .. slot) or "")
    local how = sight == "target" and "you have it targeted" or "its nameplate shows"
    return brief, name .. " in sight (" .. how .. "): the arrow stays on its path" .. (slot and ("; TAUR_Target on " .. slot .. " targets it") or "")
  end
  local brief = name .. " walks a path, following it"
  if aim.mode == "trail" then
    return brief, string.format("%s walks a path: the arrow leads along its walk, point %d of %d; the line on the map shows the rest", name, aim.at, aim.count)
  end
  return brief, name .. " walks a path: the arrow points at its nearest point until you reach it, then leads along its walk; the line on the map shows the rest"
end

function Route:Aim(step, ctx)
  if not ns.RouteGuide then return nil end
  ctx = ctx or self:Context()
  local kind, places, path, lines, seen, area, need = nil, {}, nil, nil, {}, false, { count = 0 }
  for _, e in ipairs(step.elements) do
    if e.questId and ns.RoutePort.Element(e, ctx, state) == "open" then
      local info = questInfo(e.questId)
      if e.kind == "complete" then
        area = true
        if info and kind ~= "npc" then
          kind = "area"
          objectivePlaces(e, info, places, seen, need)
        end
      elseif (e.kind == "accept" or e.kind == "turnin") and not kind and info then
        places, path, lines = npcPlaces(step, e, info)
        kind = #places > 0 and "npc" or nil
      end
    end
  end
  if kind == "area" and need.count == 1 and need.npc and need.npc.paths then
    places, path, lines = walks({ need.npc })
    kind = "npc"
  end
  local px, py, pinst = api.PlayerWorldPosition()
  local input = { kind = kind, places = places, path = path ~= nil, player = px and { x = px, y = py, inst = pinst } or nil,
    hostile = kind == "area" and api.HostileTarget and api.HostileTarget() or false }
  local sight
  if kind == "npc" and lines then
    sight = api.UnitInSight and api.UnitInSight(places[1].name) or nil
    input.lines, input.trail, input.sight = lines, trailAt[step.id], sight ~= nil
  end
  if #places == 0 and step.points then
    input.loop, input.wrap, input.at = {}, area, loopAt[step.id]
    local function add(p)
      local point = ns.RoutePort.MapPoint(p, api.MapPosFromWorld)
      if point then input.loop[#input.loop + 1] = place(point) end
    end
    add(step.point)
    for _, p in ipairs(step.points) do add(p) end
  end
  local aim = ns.RouteGuide.Aim(input)
  if not aim then return nil end
  aim.path = path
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

function Route:Guide(step)
  local aim = self:Aim(step)
  local point, spot = aim and aim.point or self:Point(step), stepSpot(step)
  local guide = ns.RouteGuide
  if not guide then return point and { kind = "step", arrow = point, key = "step" } or nil end
  local planned = self:Plan(point, spot)
  if planned and step.travel and (planned.kind == "crossing" or planned.kind == "dock") then planned.text = step.travel end
  if planned and aim then
    planned.path = aim.path
    if planned.kind == "step" then
      planned.aim, planned.aimBrief = aim.text, aim.brief
      local mark = (aim.area and "area") or (aim.patrol and (aim.mode == "sight" and "sight" or "trail")) or nil
      if mark then
        local a = planned.arrow
        planned.arrow = { uiMapId = a.uiMapId, instance = a.instance, x = a.x, y = a.y, [mark] = true }
        planned.key = planned.key .. ":" .. mark
      end
    end
  end
  return planned
end

function Route:Plan(point, spot)
  local guide = ns.RouteGuide
  local input = { step = point, spot = spot, target = world(point) or spot, zoneName = api.MapName }
  local px, py, pinst = api.PlayerWorldPosition()
  if px then
    input.player = { x = px, y = py, inst = pinst }
    local data = travelData()
    input.ports, input.crossings = data.ports, data.crossings
    input.zone = api.MapZone(api.PlayerMapId())
    input.targetZone = point and (api.MapZone(point.uiMapId) or point.uiMapId)
    input.sub = api.SubZoneText()
    if spot and spot.sub then input.entrance = ns.QuestSpots:Entrance(spot.sub, spot) end
  end
  return guide.Plan(input)
end

local function deathskip(current, ctx)
  for _, item in ipairs(ns.RoutePort.Window(current.steps, ctx, state)) do
    for _, e in ipairs(item.step.elements) do
      if e.kind == "deathskip" and ns.RouteFilter.Applies(e.filter, ctx) then return true end
    end
  end
  return false
end

function Route:Death(current)
  if not (ns.Features:IsOn("deathArrow") and api.PlayerGhost and api.PlayerGhost() and ns.RouteGuide) then return nil end
  local input = { ghost = true, corpse = api.CorpsePoint() }
  local px, py, pinst = api.PlayerWorldPosition()
  if px then
    input.player = { x = px, y = py, inst = pinst }
    local answer = ns.Sources and ns.Sources:Ask("TravelSource", "SpiritHealers", pinst)
    input.healers = answer and answer.value
  end
  input.deathskip = current ~= nil and deathskip(current, self:Context())
  return ns.RouteGuide.Death(input)
end

local DANGER_LEVELS = 3

local function careful(step, level)
  local lines = {}
  for _, warning in ipairs(step.warnings) do lines[#lines + 1] = warning end
  for _, d in ipairs(step.dangers or {}) do
    if d.elite or (d.level or 0) >= level + DANGER_LEVELS then
      lines[#lines + 1] = string.format("%s (level %s%s) nearby", d.name or "?", tostring(d.level or "?"), d.elite and " elite" or "")
    end
  end
  return #lines > 0 and lines or nil
end

local function questText(element, level)
  local text, quests = element.text, ns.Facade.Quests
  if not (quests and element.questId and (element.kind == "accept" or element.kind == "turnin") and ns.Features:IsOn("questXp")) then return text end
  local xp = quests:Xp(element.questId, level)
  if xp <= 0 then return text end
  return (string.gsub(text, " %(%d+ xp%)$", "")) .. " (" .. xp .. " xp)"
end

local function waitText(q, st)
  local wait = st.Waits and st:Waits(q)
  if not wait then return nil end
  local name = questName(q)
  if wait.took then return name .. " is closed: you took " .. questName(wait.took) end
  if st:InLog(wait.needs) then return name .. " opens after you turn in " .. questName(wait.needs) end
  local deeper = st:Waits(wait.needs)
  if deeper and deeper.needs and st:InLog(deeper.needs) then
    return name .. " needs " .. questName(wait.needs) .. " first, which opens after you turn in " .. questName(deeper.needs)
  end
  return name .. " needs " .. questName(wait.needs) .. " first"
end

function Route:View(step, ctx, st, waiting, note)
  ctx, st = ctx or self:Context(), st or state
  local parts = {}
  if step.text then parts[1] = step.text end
  if step.reason then parts[#parts + 1] = step.reason end
  local quests, unavailable = {}, {}
  for _, element in ipairs(step.elements) do
    local status = element.text and ns.RoutePort.Element(element, ctx, st)
    if status == "open" then quests[#quests + 1] = questText(element, ctx.level) end
    if status == "unavailable" then unavailable[#unavailable + 1] = element end
  end
  if #quests > 0 then parts[#parts + 1] = table.concat(quests, ", ") end
  local reasons, seen = {}, {}
  for _, list in ipairs({ unavailable, waiting or {} }) do
    for _, element in ipairs(list) do
      local reason = not seen[element.questId] and waitText(element.questId, st)
      seen[element.questId] = true
      if reason then reasons[#reasons + 1] = reason end
    end
  end
  if #reasons > 0 then parts[#parts + 1] = table.concat(reasons, "; ") end
  if note then parts[#parts + 1] = note end
  local view = { text = #parts > 0 and table.concat(parts, " - ") or "Next route step", reason = step.reason }
  local point = self:Point(step)
  if point then
    view.where = string.format("%s %.1f, %.1f", api.MapName(point.uiMapId) or ("map " .. point.uiMapId), point.x * 100, point.y * 100)
  end
  view.careful = careful(step, ctx.level)
  return view
end

function Route:Ahead(count)
  local ctx = self:Context()
  local current = self:Current(ctx, state)
  if not current then return {} end
  local views, choices = {}, ns.RouteChoices
  if current.inserted then views[1] = self:View(current.value, ctx, state, nil, current.note) end
  for _, item in ipairs(ns.RoutePort.Upcoming(current.steps, ctx, state, count + 1 - #views)) do
    local view = self:View(item.step, ctx, state, item.passed, #views == 0 and current.note or nil)
    view.note = choices and choices:Note(item.step) or nil
    views[#views + 1] = view
  end
  local plan = views[1] and self:Guide(current.value)
  if plan then views[1].travel, views[1].aim, views[1].aimBrief = plan.text, plan.aim, plan.aimBrief end
  return views
end

function Route:Preview(level)
  local ctx = self:Context()
  ctx.level = level
  local st = setmetatable({ Level = function() return level end, Xp = function() return 0, 1 end }, { __index = state })
  local current = self:Current(ctx, st)
  local upcoming = current and ns.RoutePort.Upcoming(current.steps, ctx, st, 3) or {}
  local data = { level = level, count = #upcoming, source = current and current.provenance.sourceId or "none" }
  local variant
  for i, item in ipairs(upcoming) do
    data["s" .. i] = item.step.id
    variant = (variant == nil or variant == item.step.variant) and item.step.variant or "mixed"
  end
  data.variant = variant or "none"
  ns.Journal:Append("route-preview", "level:" .. level, data)
  return upcoming, ctx, st
end

local function questIds(step)
  local ids, seen = {}, {}
  for _, element in ipairs(step.elements) do
    local q = element.questId
    if q and not seen[q] then
      seen[q] = true
      ids[#ids + 1] = q
    end
  end
  return ids
end

function Route:Uses(ctx, st)
  ctx, st = ctx or self:Context(), st or state
  local current = self:Current(ctx, st)
  if not current then return nil end
  local used = {}
  for i = current.position, #current.steps do
    for _, element in ipairs(current.steps[i].elements) do
      if element.questId and ns.RoutePort.Element(element, ctx, st) ~= nil then used[element.questId] = true end
    end
  end
  return used, current
end

function Route:Orphans(ctx, st)
  local used = self:Uses(ctx, st)
  local out = {}
  for _, id in ipairs(api.QuestLogIds()) do
    if used and not used[id] then out[#out + 1] = id end
  end
  return out
end

function Route:Path(count)
  local ctx = self:Context()
  local current = self:Current(ctx, state)
  if not current then return {} end
  local px, py, pinst = api.PlayerWorldPosition()
  local out = { px and { x = px, y = py, inst = pinst } or nil }
  local function add(step)
    local w = world(self:Point(step))
    if w then out[#out + 1] = w end
  end
  if current.inserted then add(current.value) end
  for _, item in ipairs(ns.RoutePort.Upcoming(current.steps, ctx, state, count)) do add(item.step) end
  return out
end

local stepListeners = {}

function Route:Draw(current, plan)
  self.guideKey = plan and plan.key or nil
  local view = current and self:View(current.value, nil, nil, current.waiting, current.note) or nil
  if view and plan then view.travel, view.aim, view.aimBrief = plan.text, plan.aim, plan.aimBrief end
  ns.RouteLine:Show(view)
  ns.Arrow:SetTarget(plan and (plan.death or ns.Features:IsOn("routeArrow")) and plan.arrow or nil)
  local path = plan and plan.path or nil
  if path ~= self.path then
    self.path = path
    ns.CombatQueue:Run(function() ns.MapPins:SetLines("route-path", Route.path or {}) end)
  end
end

function Route:Follow()
  local current = self.current
  if not current then return end
  local plan = self:Death(current) or self:Guide(current.value)
  if (plan and plan.key or nil) ~= self.guideKey then self:Draw(current, plan) end
end
if ns.Arrow then ns.Arrow.follow = function() Route:Follow() end end

function Route:OnStep(fn) stepListeners[#stepListeners + 1] = fn end

function Route:Refresh()
  local current = ns.Features:IsOn("routeLine") and self:Current() or nil
  self.current = current
  local id = current and current.value.id or nil
  local moved = id ~= self.lastId
  local plan = self:Death(current) or (current and self:Guide(current.value)) or nil
  local key = plan and plan.key or nil
  if not moved then
    if key ~= self.guideKey then self:Draw(current, plan) end
    return current
  end
  self.lastId = id
  for _, fn in ipairs(stepListeners) do fn() end
  local highlight
  if current then
    local step, ctx = current.value, self:Context()
    local uiMapId, x, y = api.PlayerMapPosition()
    ns.Journal:Append("route-step", step.id, {
      guide = step.guide, index = step.index, variant = step.variant, level = ctx.level, quests = questIds(step),
      text = step.text, source = current.provenance.sourceId, uiMapId = uiMapId, x = x, y = y,
    })
    highlight = ns.RoutePort.Highlight(step, ctx, state)
  end
  self:Draw(current, plan)
  self.highlight = highlight
  if not self.highlightQueued then
    self.highlightQueued = true
    ns.CombatQueue:Run(function()
      Route.highlightQueued = false
      ns.MapPins:Highlight(Route.highlight)
    end)
  end
  return current
end

function Route:Schedule()
  if self.scheduled then return end
  self.scheduled = true
  api.After(0.2, function()
    Route.scheduled = false
    Route:Refresh()
  end)
end

local function schedule() Route:Schedule() end
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "QUEST_ACCEPTED",
  "QUEST_REMOVED", "QUEST_LOG_UPDATE", "PLAYER_XP_UPDATE", "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST" }) do
  ns.Events:On(event, schedule)
end
ns.Events:On("QUEST_TURNED_IN", function(questId)
  if questId then turnedIn[questId] = true end
  schedule()
end)
ns.Events:On("PLAYER_LEVEL_UP", function(level)
  levelUp = tonumber(level)
  schedule()
end)

function Route:Loading() return ns.RouteData ~= nil and ns.RouteData:Loading() end

local function redraw()
  Route.lastId = false
  Route:Refresh()
end
ns.Features:OnChange("routeLine", redraw)
ns.Features:OnChange("routeArrow", redraw)
ns.Features:OnChange("deathArrow", redraw)
ns.Features:OnChange("trainingStops", redraw)
ns.Features:OnChange("classQuests", redraw)
ns.Features:OnChange("routeTurnIns", redraw)
for _, event in ipairs({ "SPELLS_CHANGED", "LEARNED_SPELL_IN_SKILL_LINE", "PLAYER_MONEY" }) do
  ns.Events:On(event, function()
    priorities = nil
    schedule()
  end)
end
if ns.RouteData then ns.RouteData:OnLoaded(redraw) end

ns.Facade:Register("Route", Route)
ns.Boot:Step("Features\\Route\\Service.lua")
