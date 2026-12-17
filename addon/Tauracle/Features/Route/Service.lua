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

-- QuestSource:Quest per quest (false: no source knows it); defined with the class trainers below.
local questInfo

local function questName(q)
  local p = prerequisites(q)
  return p and p.name or ("quest " .. q)
end

-- The game as the route rules read it. A quest turned in this session counts as done at once, and the level
-- from PLAYER_LEVEL_UP before UnitLevel has caught up. Waits reads QuestieDB's prerequisites as Questie does
-- (Features/Quests/Rules.lua): every group quest and one single quest turned in, no exclusive quest taken.
-- The quests the player abandoned (left the log without a turn-in): TauracleCharacter.route.abandoned = { [questId] =
-- when }. Their accepts are left (RoutePort.Element) until the player takes the quest again by hand.
local function abandoned()
  local c = ns.Plan:Character()
  c.route = type(c.route) == "table" and c.route or {}
  c.route.abandoned = type(c.route.abandoned) == "table" and c.route.abandoned or {}
  return c.route.abandoned
end

local SKILL_LINES = { firstaid = 129, blacksmithing = 164, leatherworking = 165, alchemy = 171, herbalism = 182, cooking = 185,
  mining = 186, tailoring = 197, engineering = 202, enchanting = 333, fishing = 356, skinning = 393, lockpicking = 633 }

local loggingIn = false

local function unlisted(q)
  if not loggingIn or api.IsQuestComplete(q) or not api.QuestObjectiveCount or (api.QuestObjectiveCount(q) or 0) > 0 then return false end
  local info = questInfo(q)
  return info ~= nil and #(info.objectives or {}) > 0
end

local function logUnread()
  if not loggingIn then return false end
  local log = api.QuestLogIds()
  for _, q in ipairs(log) do if unlisted(q) then return true end end
  return #log == 0
end

local zoneStarts = setmetatable({}, { __mode = "k" })
local function zoneFrom(uiMapId)
  local data = ns.GeneratedAggregate
  local guides = data and data.factions and data.factions[api.PlayerFaction()]
  if not guides then return nil end
  local starts = zoneStarts[guides]
  if not starts then
    starts = {}
    zoneStarts[guides] = starts
    for _, g in ipairs(guides) do
      if g.uiMapId and g.from and (not starts[g.uiMapId] or g.from < starts[g.uiMapId]) then starts[g.uiMapId] = g.from end
    end
  end
  return starts[uiMapId]
end

local function errand(info)
  return info ~= nil and info.objectives ~= nil and #info.objectives == 0 and not info.startItem and math.floor((info.special or 0) / 2) % 2 == 0
end

local function handedInAtGiver(info)
  for _, giver in ipairs(info.starters or {}) do
    for _, finisher in ipairs(info.finishers or {}) do if giver == finisher then return true end end
  end
  return false
end

local function opensWork(self, q, level)
  local opener = questInfo(q)
  if not errand(opener) or not handedInAtGiver(opener) then return false end
  local answer = ns.Sources:Ask("QuestSource", "Followers", q)
  for _, f in ipairs(answer and answer.value or {}) do
    local info = questInfo(f)
    local top = info and tonumber(info.level)
    if top and top > 0 and (info.requiredLevel or 0) <= level and ns.QuestRules.AllowedFor(info) and not self:Done(f) and not self:InLog(f)
      and not ns.QuestRules.IsGrey(nil, top, level) then return true end
  end
  return false
end

local state = {
  -- Grey as the Quests slice judges it (Features/Quests/Rules.lua IsGrey: the game's difficulty when the client gives
  -- one, else the level rule); a quest of unknown level is never grey by level.
  Grey = function(self, q)
    local info = questInfo(q)
    local level = info and tonumber(info.level)
    if ns.QuestRules and ns.QuestRules.IsGrey then return ns.QuestRules.IsGrey(q, level, self:Level()) and not opensWork(self, q, self:Level()) end
    if not level or level <= 0 then return false end
    return level < self:Level() - ((api.QuestGreenRange and api.QuestGreenRange()) or 5)
  end,
  -- The quest's level as the Quests slice knows it, for the walk's red rule (D51); nil when unknown.
  QuestLevel = function(_, q)
    local info = questInfo(q)
    local level = info and tonumber(info.level)
    return level and level > 0 and level or nil
  end,
  RequiredLevel = function(_, q)
    local info = questInfo(q)
    return info and tonumber(info.requiredLevel)
  end,
  GreyAt = function(self, q, level)
    local info = questInfo(q)
    return ns.QuestRules ~= nil and ns.QuestRules.IsGrey(nil, info and tonumber(info.level), level) and not opensWork(self, q, level)
  end,
  Abandoned = function(_, q) return abandoned()[q] ~= nil end,
  Held = function(_, q) return ns.ThreatHolds and ns.ThreatHolds:Held(q) or nil end,
  HoldKnown = function(_, q) return ns.ThreatHolds == nil or ns.ThreatHolds:Known(q) end,
  CheckHolds = function(_, quests) return ns.ThreatHolds == nil or ns.ThreatHolds:Warm(quests) end,
  HoldLimit = function() return ns.ThreatHolds and ns.ThreatHolds:Limit() or nil end,
  -- The experience a quest pays now (the Quests slice's Xp), for the walk's grey-section weighing; nil without it.
  Worth = function(self, q)
    local quests = ns.Facade.Quests
    return quests and quests.Xp and quests:Xp(q, self:Level()) or nil
  end,
  Done = function(_, q) return turnedIn[q] == true or api.IsQuestCompleted(q) end,
  InLog = function(_, q) return not turnedIn[q] and api.IsQuestInLog(q) end,
  Complete = function(_, q) return api.IsQuestComplete(q) end,
  Objective = function(_, q, i) return api.QuestObjectiveDone(q, i) end,
  Objectives = function(_, q)
    if unlisted(q) then return nil end
    return api.QuestObjectiveCount and api.QuestObjectiveCount(q) or nil
  end,
  Fulfilled = function(_, q, i)
    local _, n = api.QuestObjectiveProgress(q, i)
    return n
  end,
  Items = function(_, itemId) return api.ItemCount and api.ItemCount(itemId) or nil end,
  Money = function() return api.Money and api.Money() or nil end,
  Skill = function(_, name)
    local line = SKILL_LINES[name]
    if not line or not api.SkillRank then return nil end
    return api.SkillRank(line) or -1
  end,
  KnowsSpell = function(_, spellId) return api.HasSpell ~= nil and api.HasSpell(spellId) end,
  GroupQuests = function() return ns.Features ~= nil and ns.Features:IsOn("routeGroupQuests") == true end,
  MapId = function() return api.PlayerMapId and api.PlayerMapId() or nil end,
  InArea = function(_, areaId, mapless)
    local name = api.AreaName and api.AreaName(areaId)
    if not name or not (api.ZoneText and api.SubZoneText) then return nil end
    if mapless and api.PlayerMapId() then return false end
    return name == api.ZoneText() or name == api.SubZoneText()
  end,
  Level = function() return math.max(levelUp or 0, api.PlayerLevel() or 1) end,
  Xp = function() return api.PlayerXP() end,
  Bound = function(_, areaId) return api.BoundAt(areaId) end,
  Standing = function(_, factionId) return api.FactionStanding and (api.FactionStanding(factionId)) or nil end,
  Errand = function(_, q)
    return errand(questInfo(q))
  end,
  ZoneFrom = function(_, uiMapId) return zoneFrom(uiMapId) end,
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
    if p.parent and not self:InLog(p.parent) then return self:Done(p.parent) and { took = p.parent } or { needs = p.parent } end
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
  local uiMapId, x, y = api.PlayerMapPosition()
  return {
    class = api.PlayerClass(), race = api.PlayerRaceFile(), faction = api.PlayerFaction(), level = state:Level(),
    game = "FOREVER", gender = api.PlayerGender(), locale = api.Locale(), uiMapId = uiMapId, x = x, y = y,
    mode = ns.Plan:Mode(), safe = safe, variant = safe and "survival" or "standard",
    skipped = choices and choices:Skipped(), excluded = choices and choices:Excluded(), state = state,
  }
end

--- Sourced<RouteStep>?: the step to do now, with `waiting`: the accepts passed on the way because the player cannot take
--- them yet (RoutePort.Upcoming `passed`); nil when the route is off, no source answers, or the route ends. For the
--- player, a training stop or class quest may come first (Route:Prioritize): then `inserted` is true, `guided` holds the
--- guide's step and `position` stays the guide's.
--- Sources are asked in plan order (RestedXP, then Aggregate); the first with a guide for the level and a step
--- left wins, so the aggregate fills every level RestedXP has no guide for. `ctx` and `st` default to the player. The
--- walk starts from ctx.mark, else the character's saved mark (Route:Mark; Route:Refresh saves where it stands).
local function zoneOf(uiMapId) return uiMapId and (api.MapZone(uiMapId) or uiMapId) end

local function questing()
  local c = ns.Plan:Character()
  c.route = type(c.route) == "table" and c.route or {}
  return c.route
end

local function stepZone(step) return step.point and zoneOf(step.point.uiMapId) or nil end

local function finishes(step, ctx, st)
  local route = questing()
  if not ns.RouteFill.Grind(step, ctx, st) and stepZone(step) and stepZone(step) == route.questsZone then return true end
  if ctx.uiMapId and not logUnread() then route.questsFrom, route.questsZone = nil, nil end
  return false
end

local function handsOver(steps, step, ctx, st)
  local Fill = ns.RouteFill
  local grind = Fill and step.variant ~= "aggregate" and Fill.Grind(step, ctx, st)
  if not grind or ns.RoutePort.Serves(steps, grind.level + 1) then return false end
  if st ~= state then return Fill.LongGrind(grind.toGo, ctx.level) end
  local route = questing()
  if Fill.LongGrind(grind.toGo, ctx.level) then route.questsFrom = ctx.level end
  return route.questsFrom == ctx.level
end

function Route:Current(ctx, st)
  ctx, st = ctx or self:Context(), st or state
  if ctx.mode == "complete" or not ns.Sources then return nil end
  if ctx.mark == nil then ctx.mark = self:Mark(ctx.variant) or {} end
  if ctx.state == nil then ctx.state = st end
  if st == state then ctx.led, ctx.lead, ctx.unread = self.ledBy or "none", questing().lead, logUnread() end
  local function leads(current)
    if st == state then self.ledBy = current.provenance and current.provenance.sourceId end
    if st == state and ctx.uiMapId and not ctx.unread then questing().lead = current.value.variant == "aggregate" and ns.RoutePort.LeadKey(current.value) or nil end
    return self:Prioritize(current, ctx, st)
  end
  local guided, finishing, answered
  for _, answer in ipairs(ns.Sources:Answers("RouteSource", "StepsFor", ctx)) do
    answered = answered or (answer.value[1] and answer.value[1].variant == "aggregate")
    if ns.RoutePort.Serves(answer.value, ctx.level) then
      local step, position, waiting, skipped, start = ns.RoutePort.Current(answer.value, ctx, st)
      local current = step and { value = step, position = position, provenance = answer.provenance, steps = answer.value, waiting = waiting,
        skipped = skipped, start = start }
      if current and not guided then
        local own = step.variant == "aggregate"
        local over = not own and handsOver(answer.value, step, ctx, st)
        local from = not own and st == state and questing().questsFrom
        finishing = not over and from and from < ctx.level
        if not (over or finishing) then return leads(current) end
        guided = current
      elseif current and finishing then
        if finishes(step, ctx, st) then return leads(current) end
      elseif current and not ns.RouteFill.Grind(step, ctx, st) then
        if st == state then questing().questsZone = stepZone(step) end
        return leads(current)
      end
    end
  end
  if guided and not answered and st == state and ns.ThreatHolds and ns.ThreatHolds.warming then return nil end
  return guided and leads(guided)
end

-- The saved route marks: TauracleCharacter.route.mark = { [variant] = { id = the step the route showed last, from = the
-- one before it (RoutePort.Upcoming `passed`), undo = the mark before the last realign } }.
local function marks()
  local c = ns.Plan:Character()
  c.route = type(c.route) == "table" and c.route or {}
  c.route.mark = type(c.route.mark) == "table" and c.route.mark or {}
  return c.route.mark
end

--- The saved mark of a route variant ({ id, from?, undo? }), or nil before the route has saved one.
function Route:Mark(variant)
  local m = marks()[variant or "standard"]
  return type(m) == "table" and m or nil
end

local function guideLabel(steps, i)
  local step = steps and i and steps[i]
  return step and ((step.guide or "?") .. " #" .. tostring(step.index or i)) or "the start"
end

local function redPassed()
  local c = ns.Plan:Character()
  c.route = type(c.route) == "table" and c.route or {}
  c.route.red = type(c.route.red) == "table" and c.route.red or {}
  return c.route.red
end

-- Steps a `route-skip` line names by id. Basis: judgment (enough to check in the journal, short enough for one line).
local SKIP_NAMED = 5

-- Saves the route's mark at the guide step it shows now, journalling one `route-mark` line when it moves: from, to and
-- why ("migrated": the first mark saved, where the route stood before; "passed": the walk went through done or
-- left-out steps; "resumed": the saved step is no longer in the route). The accepts passed on the way that may open
-- later are kept (redPassed), to come back as stops (Route:Prioritize).
local function remember(current, ctx)
  local step = current and current.steps and current.steps[current.position]
  if not step or step.variant == "aggregate" or step.variant == "inserted" then return end
  local saved = marks()
  local old = saved[step.variant]
  local at, shown = ns.RoutePort.MarkAt(current.steps, type(old) == "table" and old or nil, current.position, current.skipped)
  local before = type(old) == "table" and old.led == step.id
  local led = ns.RoutePort.FlightOnly(step, ctx or Route:Context(), state) and (before or state:MapId()) and step.id or nil
  if not at then
    old.led = led
    return
  end
  local mark = { id = current.steps[at].id, shown = shown, led = led }
  if type(old) == "table" and old.id == mark.id then
    old.shown, old.led = shown, led
    return
  end
  local known = type(old) == "table" and old.id and ns.RoutePort.Find(current.steps, old.id)
  local why = type(old) ~= "table" and "migrated" or (known and "passed" or "resumed")
  mark.from, mark.undo = known and old.id or nil, type(old) == "table" and old.undo or nil
  saved[step.variant] = mark
  local red = redPassed()
  for q, reason in pairs(ns.RoutePort.Passed(current.steps, current.start, at, ctx or Route:Context(), state)) do red[q] = red[q] or reason end
  ns.Journal:Append("route-mark", step.id, { from = type(old) == "table" and old.id or nil, to = mark.id, why = why,
    level = state:Level() })
  -- The steps the walk left for speed on the way: how many for each reason, and the first few.
  local left = current.skipped or {}
  if #left > 0 then
    local counts, first = {}, {}
    for i, s in ipairs(left) do
      counts[s.why] = (counts[s.why] or 0) + 1
      if i <= SKIP_NAMED then first[#first + 1] = s.id .. "=" .. s.why end
    end
    ns.Journal:Append("route-skip", step.id, { grey = counts.grey, red = counts.red, abandoned = counts.abandoned, section = counts.section, threat = counts.threat,
      first = table.concat(first, "; ") })
  end
end

--- The steps the automations and helpers act on now (RoutePort.Window), with the context and state used and the
--- route's current step (Route:Current, an inserted stop included); nil when there is no route step (route off,
--- complete mode, no source, route ended). Each item is { step, part }.
function Route:Window(ctx, st)
  ctx, st = ctx or self:Context(), st or state
  local current = self:Current(ctx, st)
  if not current then return nil end
  return ns.RoutePort.Window(current.steps, ctx, st), ctx, st, current
end

--- Shows `text` as the current step's travel leg (the flight automation took a flight, or none, and says why) until the
--- flight master's map closes, or with `landing` (a flight taken) until the player has control again; nil clears it.
function Route:FlightNote(text, landing)
  self.flightNote = text and { id = self.current and self.current.value.id, text = text, landing = landing == true } or nil
  self.guideKey = nil
  self:Schedule()
end
ns.Events:On("TAXIMAP_CLOSED", function() if Route.flightNote and not Route.flightNote.landing then Route:FlightNote(nil) end end)
ns.Events:On("PLAYER_CONTROL_GAINED", function() if Route.flightNote and Route.flightNote.landing then Route:FlightNote(nil) end end)

--- The reward the guide picks when it hands in `questId` (`.turnin id,N`), from the first route that names one
--- for this character; nil when none does. Shown beside Tauracle's own pick, never clicked.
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

local grindCamp
function Route:Point(step)
  local point = ns.RoutePort.MapPoint(step.point, api.MapPosFromWorld)
  local camp = not point and grindCamp(step)
  return point or (camp and camp.point) or nil
end

local function wants(e, i, o)
  if e.item then return o ~= nil and o.kind == "item" and o.id == e.item end
  return not e.objective or e.objective == i
end
local aimsAtObjective

local function stepSpot(step)
  local spots = ns.QuestSpots
  if not spots then return nil end
  for _, e in ipairs(step.elements) do
    local info = e.kind == "complete" and e.questId and questInfo(e.questId)
    if e.kind == "complete" and e.questId and state:InLog(e.questId) and not (info and not aimsAtObjective(step, e, info)) then
      local objectives = api.QuestObjectives(e.questId)
      local data = e.item and (questInfo(e.questId) or {}).objectives or {}
      for i = 1, math.max(#objectives, e.objective or 0, #data) do
        if wants(e, i, data[i]) and not (objectives[i] and objectives[i].finished) then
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

local function indoors() return api.Indoors and api.Indoors() or nil end

local function legSeconds(yards, inside)
  local P, run = ns.RoutePace, Route.WALK_SPEED
  if not P then return yards / run end
  return P.Seconds(yards, P:Live(run), run, inside, P.BUILDS[api.PlayerRaceFile and api.PlayerRaceFile()])
end

--- Where the route plans a step from: the player's world point with `zone` and `sub` (the sub-zone), or on a taxi the
--- flight master the flight lands at (Flights.flying), so the step frame shows the legs left after landing; nil on a
--- taxi whose landing is not known, or with the player's position hidden.
local function origin()
  if api.OnTaxi and api.OnTaxi() then
    local F = ns.Flights
    local m = F and F.flying and F.flying.to and F:Master(F.flying.to)
    if not m then return nil end
    return { x = m.world.x, y = m.world.y, inst = m.world.inst, zone = zoneOf(m.point and m.point.uiMapId), sub = "" }
  end
  local px, py, pinst = api.PlayerWorldPosition()
  if not px then return nil end
  return { x = px, y = py, inst = pinst, zone = zoneOf(api.PlayerMapId()), sub = api.SubZoneText(), indoors = indoors() }
end

-- Next Step's docks and crossings with their world points, built once.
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
  local function more(method)
    local answer = ns.Sources and ns.Sources:Ask("TravelSource", method)
    return answer and answer.value or {}
  end
  local joined, docked = {}, {}
  for _, c in ipairs(travel.crossings) do joined[c.a .. ":" .. c.b], joined[c.b .. ":" .. c.a] = true, true end
  for _, c in ipairs(more("Roads")) do
    c.world = world(c.point)
    if c.world and not joined[c.a .. ":" .. c.b] then travel.crossings[#travel.crossings + 1] = c end
  end
  for _, p in ipairs(travel.ports) do docked[p.name] = true end
  for _, p in ipairs(more("Boats")) do
    p.world = world(p.point)
    if p.world and not docked[p.name] then travel.ports[#travel.ports + 1] = p end
  end
  for _, p in ipairs(travel.ports) do p.zone = zoneOf(p.point.uiMapId) end
  return travel
end

local paths, pathsLevel = {}, nil
local function roadTo(fromZone, toZone)
  local level = api.PlayerLevel and api.PlayerLevel()
  if pathsLevel ~= level then paths, pathsLevel = {}, level end
  local key = tostring(fromZone) .. ":" .. tostring(toZone)
  if not paths[key] then
    local crossings = travelData().crossings
    local path, past = ns.RouteGuide.Path(crossings, fromZone, toZone, Route.Shut)
    paths[key] = { path = path, past = past and path ~= nil, none = #crossings > 0 and not path and fromZone ~= nil and toZone ~= nil and fromZone ~= toZone }
  end
  return paths[key]
end

Route.RIDE_SECONDS, Route.PAST_SECONDS, Route.ROADLESS_SECONDS = 300, 3600, 36000

function Route.Shut(uiMapId)
  local floor = ns.Zones and ns.Zones.Floor and ns.Zones:Floor(uiMapId)
  return floor ~= nil and floor > (api.PlayerLevel() or 60) + ns.RoutePort.REALIGN_RED
end

local function walkSeconds(from, fromZone, to, toZone, inside)
  local road = roadTo(fromZone, toZone)
  return legSeconds(ns.RouteGuide.WalkYards(nil, from, fromZone, to, toZone, road.path), inside)
    + (road.past and Route.PAST_SECONDS or road.none and Route.ROADLESS_SECONDS or 0)
end

-- Training stops and class quests (RoutePort.Priority, the trainingStops switch and the classQuests choice). The class trainers
-- friendly to the player: QuestieDB NPCs with the trainer flag whose title is "<Class> Trainer", read once.
local LETTER = { Horde = "H", Alliance = "A" }

-- `point` on the capital's map (1453-1458) that holds it, else as given: QuestieDB places some city NPCs on the zone
-- around the city, and a stop names, pins and points at the city.
local CAPITALS = { 1453, 1454, 1455, 1456, 1457, 1458 }

local function narrowest(point)
  local w = world(point)
  if not w then return point end
  for _, uiMapId in ipairs(CAPITALS) do
    local x, y = api.WorldToMap(w.inst, w.x, w.y, uiMapId)
    if x and y and x >= 0 and x <= 1 and y >= 0 and y <= 1 then return { uiMapId = uiMapId, x = x, y = y } end
  end
  return point
end

local trainersOf, trainersFor
local function classTrainers()
  local class, faction = api.PlayerClass() or "", api.PlayerFaction()
  local who = class .. ":" .. tostring(faction)
  if trainersOf and trainersFor == who then return trainersOf end
  local flags = ns.Sources and ns.Sources:Ask("QuestSource", "NpcFlags")
  flags = flags and flags.value
  if not (flags and flags.TRAINER) then return {} end
  local answer = ns.Sources:Ask("QuestSource", "NpcsWithFlags", { TRAINER = flags.TRAINER })
  local title = string.upper(string.sub(class, 1, 1)) .. string.lower(string.sub(class, 2)) .. " Trainer"
  trainersOf, trainersFor = {}, who
  for _, npc in ipairs(answer and answer.value and answer.value.TRAINER or {}) do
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

local quests = {}
questInfo = function(q)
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
-- Steps from the guide's place on whose own flight path step the route leaves a flight master (the guide gets it there).
local FP_AHEAD = 5

-- The `.fp` locations of the guide's steps from `position` on, FP_AHEAD of them.
local function fpAhead(steps, position)
  local out = {}
  for i = position or 1, math.min(#steps, (position or 1) + FP_AHEAD) do
    for _, e in ipairs(steps[i].elements) do if e.kind == "fp" and e.location then out[#out + 1] = e.location end end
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
        for _, e in ipairs(step.elements) do if e.questId then last[e.questId] = i end end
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

-- The finished quests in the log (the Quests slice's Finished), each with its finisher's point nearest the player, for
-- the turn-in stop: { { questId, questName, point, world } }; {} without the Quests slice. One the player skipped (its
-- Port.Key, "<questId>:t") is left out.
local npcs = {}
local function npcInfo(id)
  if npcs[id] == nil then
    local answer = ns.Sources and ns.Sources:Ask("QuestSource", "Npc", id)
    npcs[id] = answer and answer.value or false
  end
  return npcs[id] or nil
end

-- The name of the NPC who takes quest `info` at `point`: the finisher standing there, else its only finisher; nil when
-- the data names none (an object, say).
local function finisherAt(info, point)
  local only, count = nil, 0
  for _, id in ipairs(info.finishers or {}) do
    local npc = npcInfo(id)
    if npc and npc.name then
      count, only = count + 1, npc.name
      for _, p in ipairs(npc.points or {}) do
        if p.uiMapId == point.uiMapId and math.abs(p.x - point.x) < 0.001 and math.abs(p.y - point.y) < 0.001 then return npc.name end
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
      local yards = (w and player and w.inst == player.inst) and ((w.x - player.x) ^ 2 + (w.y - player.y) ^ 2) or math.huge
      if w and (not best or yards < bestYards) then best, bestWorld, bestYards = p, w, yards end
    end
    if best then
      out[#out + 1] = { questId = id, questName = info.name or questName(id), point = best, world = bestWorld,
        by = finisherAt(info, best), zone = api.MapName(best.uiMapId) }
    end
  end
  return out
end

-- How RoutePort.Priority's quick trip reaches map point `point` (world point `w`): its town (the map's name), the
-- places on that map a hearth may be bound in, and the known flight master serving it (on the player's continent
-- only: Flights:Serving) with its world point. Returns town, places, flight, landing.
local function tripTo(point, w, player)
  if not point then return nil, nil, nil end
  local town = api.MapName(point.uiMapId)
  local flies = ns.Flights and town and w and player and w.inst == player.inst
  local flight = flies and ns.Flights:Serving(w, town) or nil
  local master = flight and ns.Flights:Master(flight)
  return town, placesOn(point.uiMapId), flight, master and master.world
end

-- The class trainers as RoutePort.Priority reads them: { id, name, point, world, town, here (on map `uiMapId`), places,
-- flight }.
local function trainerInputs(uiMapId, player)
  local out = {}
  for _, t in ipairs(classTrainers()) do
    local w = world(t.point)
    local town, places, flight, landing = tripTo(t.point, w, player)
    out[#out + 1] = { id = t.id, name = t.name, point = t.point, world = w, town = town, here = t.point.uiMapId == uiMapId,
      places = places, flight = flight, landing = landing }
  end
  return out
end

local function playerPoint()
  local px, py, pinst = api.PlayerWorldPosition()
  return px and { x = px, y = py, inst = pinst, indoors = indoors() } or nil
end

--- The stop at the trainer the player chose in the Training tab (Route:Train), kept in the character's saved state
--- (TauracleCharacter.chosenStop) so it lasts through a /reload and a relog; nil when none.
function Route:Chosen()
  local stop = ns.Plan:Character().chosenStop
  return type(stop) == "table" and type(stop.id) == "string" and stop or nil
end

function Route:SetChosen(stop) ns.Plan:Character().chosenStop = stop end

--- Points the route, and so the arrow, at the class trainer nearest the player for `name` (the spell of a Training
--- tab row): a stop ahead of the guide's step until a class trainer's window opens or the player skips it, shown while
--- the route has a step. Says so in a notice. Returns the stop, nil when no trainer is known.
function Route:Train(name)
  local ctx, player = self:Context(), playerPoint()
  local guided = self.current and (self.current.guided or self.current.value)
  local stop = ns.RoutePort.TrainerStop({ player = player, step = guided and world(self:Point(guided)),
    hearth = { ready = api.HearthReady() == true, place = api.BindLocation() }, trainers = trainerInputs(ctx.uiMapId, player) }, name)
  self:SetChosen(stop)
  if not stop then
    ns.Notices:Say("Tauracle: no class trainer is known to point the arrow at.")
    return nil
  end
  self:Refresh()
  if not (self.current and self.current.value == stop) then
    self:SetChosen(nil)
    ns.Notices:Say("Tauracle: the route shows no step now (switched off, ended, or the trainer's zone set aside), so the arrow cannot point at your trainer.")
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

-- RoutePort.MapLevels per route, built once.
local mapLevels = setmetatable({}, { __mode = "k" })
local function mapLevelOf(steps)
  local levels = mapLevels[steps]
  if not levels then
    levels = ns.RoutePort.MapLevels(steps)
    mapLevels[steps] = levels
  end
  return function(uiMapId) return levels[uiMapId] end
end

-- D47's watch over an absent giver and D46's open objectives on the way; defined with the NPC places below.
local absence, openWork, redBack

-- D51: the accepts passed earlier that the player can take now (RoutePort.RedBack), as RoutePort.Priority's
-- input.red, with where each starts; a quest done or taken since is let go.
redBack = function(player, shown)
  local passed, here = redPassed(), {}
  for _, e in ipairs(shown.elements or {}) do if e.kind == "accept" then here[e.questId] = true end end
  for q in pairs(passed) do
    if state:Done(q) or state:InLog(q) or state:Grey(q) then passed[q] = nil end
  end
  local out = {}
  for _, q in ipairs(ns.RoutePort.RedBack(passed, state)) do
    if not here[q] then
      local info = questInfo(q)
      local point = info and info.starts and info.starts[1]
      local w = world(point)
      out[#out + 1] = { questId = q, questName = (info and info.name) or questName(q), point = point, world = w, zone = (tripTo(point, w, player)),
        why = passed[q] }
    end
  end
  return out
end

local function travelSeconds(a, b)
  if not (a and b) or a.inst ~= b.inst then return nil end
  local yards = math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
  local walk, F = legSeconds(yards, a.indoors), ns.Flights
  if not F or walk < Route.FLY_FROM / Route.WALK_SPEED then return walk end
  local landing, near
  for _, l in ipairs(F:Landings(a.inst)) do
    local d = math.sqrt((l.world.x - b.x) ^ 2 + (l.world.y - b.y) ^ 2)
    if not near or d < near then landing, near = l, d end
  end
  local from = landing and F:From(a, landing.names[1])
  if not from then return walk end
  local to = math.sqrt((from.world.x - a.x) ^ 2 + (from.world.y - a.y) ^ 2)
  return math.min(walk, legSeconds(to, a.indoors) + legSeconds(near) + F.Seconds(from, landing))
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
          if not (log[i] and log[i].finished) then
            for _, p in ipairs(o.points or {}) do places[#places + 1] = p end
          end
        end
      end
      local best, seconds
      for _, p in ipairs(places) do
        local s = travelSeconds(player, world(p))
        if not best or (s and (not seconds or s < seconds)) then best, seconds = p, s end
      end
      out[#out + 1] = { questId = q, questName = (info and info.name) or questName(q), kind = done and "turnin" or "complete",
        point = best, seconds = seconds }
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
      local answer = ns.Sources and ns.Sources:Ask("QuestSource", "Rules", q)
      local rules = answer and answer.value or {}
      return ns.QuestRules.Doable(info, rules, who) and ns.QuestRules.Shown(info, rules, who, { greenRange = green }, quests:Tag(q))
    end,
    held = function(q) return state:Held(q) ~= nil end,
    world = world, travel = travelSeconds,
    progress = function(q)
      local out = {}
      for i, o in ipairs(api.QuestObjectives(q)) do
        out[i] = { left = o.finished and 0 or math.max(1, (o.required or 0) - (o.fulfilled or 0)) }
      end
      return out
    end,
    mob = function(npcId) return ns.Mobs and ns.Mobs:Mob(npcId) end,
    source = ns.Mobs, size = api.MapSize,
    dropRate = function(itemId, npcId)
      local answer = ns.Sources and ns.Sources:Ask("QuestSource", "DropRate", itemId, npcId)
      return answer and answer.value
    end,
    zone = function(uiMapId) return api.MapName(uiMapId) end,
  }
end

local function killSeconds() return ns.RoutePace and ns.RoutePace:Kill() or nil end

local function restedXp() return api.RestedXP and api.RestedXP() or 0 end

local function grindRate(level, faction, spot)
  local uiMapId, x, y
  if spot then uiMapId, x, y = spot.uiMapId, spot.x, spot.y else uiMapId, x, y = api.PlayerMapPosition() end
  return ns.RouteFill and ns.Mobs and ns.RouteFill.GrindAt({ source = ns.Mobs, size = api.MapSize, level = level, faction = faction, uiMapId = uiMapId, x = x, y = y,
    killSeconds = killSeconds() })
end

local QUESTS_FIRST = 0.9

local function grindOr(level, faction, spot, share)
  return grindRate(level, faction, spot) or (ns.Mobs and ns.RouteFill and ns.RouteFill.EvenRate(level, killSeconds()) * (share or 1)) or nil
end

local function campOn(uiMapId, x, y, level, faction)
  local into, needed = state:Xp()
  return ns.RouteFill.GrindCamp({ source = ns.Mobs, size = api.MapSize, uiMapId = uiMapId, x = x, y = y, level = level, faction = faction,
    killSeconds = killSeconds(), toGo = math.max(1, (needed or 1) - (into or 0)), rested = restedXp(),
    risky = function(p) return ns.ThreatHolds ~= nil and ns.ThreatHolds:Nearby(p, level, faction) ~= nil end })
end

local camps = {}
local function grindFrom()
  local taxi = api.OnTaxi and api.OnTaxi()
  local F = taxi and ns.Flights
  local m = F and F.flying and F.flying.to and F:Master(F.flying.to)
  if m and m.point and m.world then return m.point.uiMapId, m.point.x, m.point.y, m.world, true end
  if taxi then return nil, nil, nil, nil, true end
  local uiMapId, x, y = api.PlayerMapPosition()
  return x and y and uiMapId or nil, x, y, playerPoint(), false
end

local function campHere()
  if not (ns.RouteFill and ns.Mobs) then return nil end
  local uiMapId, x, y, _, taxi = grindFrom()
  local level, faction = api.PlayerLevel() or 1, api.PlayerFaction()
  local into, needed = state:Xp()
  local toGo = math.max(1, (needed or 1) - (into or 0))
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

local function campNear()
  local here = campHere()
  local current, _, _, player, taxi = grindFrom()
  if not camps.key then return here end
  if not current then
    if not taxi or camps.near == nil then return here end
    return camps.near or nil
  end
  if camps.near == nil then
    local level, faction = api.PlayerLevel() or 1, api.PlayerFaction()
    local data, seen = ns.GeneratedAggregate, {}
    if here then seen[here.point.uiMapId] = true elseif not taxi then seen[current] = true end
    local best, least = here, here and player and campMinutes(here, player)
    for _, guide in ipairs(player and data and data.factions and data.factions[faction] or {}) do
      local w = not seen[guide.uiMapId] and guide.from <= level and level <= guide.to and world({ uiMapId = guide.uiMapId, x = 0.5, y = 0.5 })
      if w and w.inst == player.inst then
        seen[guide.uiMapId] = true
        local camp = campOn(guide.uiMapId, 0.5, 0.5, level, faction)
        local minutes = camp and campMinutes(camp, player)
        if minutes and (not best or (least and minutes < least)) then best, least = camp, minutes end
      end
    end
    camps.near = best or false
  end
  return camps.near or nil
end

function state:CampHere() return campHere() ~= nil end
function state:CampNear() return campNear() ~= nil end

grindCamp = function(step)
  local e = step.elements and step.elements[1]
  if not (e and e.kind == "xp" and #step.elements == 1) or ns.RoutePort.MapPoint(step.point, api.MapPosFromWorld) then return nil end
  return campNear()
end

local function grindText(step, ctx)
  local grind = ns.RouteFill and ns.RouteFill.Grind(step, ctx, state)
  local camp = grind and grindCamp(step)
  if not grind then return nil end
  if not camp then return string.format("%d xp to go", grind.toGo) end
  local text = string.format("%s (level %s) at the arrow, about %d kills", camp.name, camp.min == camp.max and camp.min or (camp.min .. "-" .. camp.max),
    ns.RouteFill.KillsLeft(grind.toGo, camp.each, restedXp()))
  local rares, all = {}, camp.rares or {}
  for i = 1, math.min(#all, ns.RouteFill.RARES_NAMED) do
    local r = all[i]
    rares[i] = string.format("%s (level %d %s)", r.name, r.level, r.rank == "rareelite" and "rare elite" or "rare")
  end
  if #rares > 0 then
    local more = #all - #rares
    text = text .. "; " .. table.concat(rares, ", ") .. (more > 0 and string.format(" and %d more rare%s", more, more == 1 and "" or "s") or "") .. " nearby"
  end
  return text
end

local RARE_PERCENT = 10

local function rareDrop(o)
  local best = 0
  for _, id in ipairs(o.npcs or {}) do
    local answer = ns.Sources:Ask("QuestSource", "DropRate", o.id, id)
    best = math.max(best, answer and answer.value or 0)
  end
  if best <= 0 or best >= RARE_PERCENT then return nil end
  return string.format("%s drops from about 1 in %d", o.name or "It", math.floor(100 / best + 0.5))
end

local function rareText(step, ctx, st)
  for _, e in ipairs(step.elements) do
    local info = e.questId and (e.kind == "complete" or e.kind == "accept") and ns.RoutePort.Element(e, ctx, st) == "open" and questInfo(e.questId)
    local starts = info and e.kind == "accept" and info.startItem
    if starts and starts.id then
      local npcs = {}
      for _, f in ipairs(starts.from or {}) do if f.kind == "npc" then npcs[#npcs + 1] = f.id end end
      local text = rareDrop({ id = starts.id, name = starts.name, npcs = npcs })
      if text and api.ItemCount(starts.id) == 0 then return text end
    end
    for i, o in ipairs(info and e.kind == "complete" and info.objectives or {}) do
      local text = o.kind == "item" and wants(e, i, o) and #(o.objects or {}) == 0 and rareDrop(o)
      local log = text and st:InLog(e.questId) and api.QuestObjectives(e.questId) or {}
      if text and not (log[i] and log[i].finished) then return text end
    end
  end
  return nil
end

local function grindSpot(step, ctx)
  return ns.RouteFill and ns.RouteFill.Grind(step, ctx, state) and Route:Point(step) or nil
end

local weighed = { key = nil, at = 0, bar = nil, worth = {} }

local function weighing(current, ctx, player)
  local step = current.guided or current.value
  local key = table.concat({ step.id, ctx.level, player.inst, math.floor(player.x / 100), math.floor(player.y / 100) }, "|")
  local now = api.Now()
  if weighed.key == key and now - weighed.at < ((ns.RouteFill and ns.RouteFill.TTL) or 10) then return weighed end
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
  weighed = { key = key, at = now, bar = bar, grind = grind, worth = {} }
  return weighed
end

local function sideWorth(q, ctx, player, w)
  if w.worth[q] == nil then
    local info = questInfo(q)
    local Fill, T, holds = ns.RouteFill, ns.Threat, ns.ThreatHolds
    local c = Fill and info and Fill.Candidate(q, api.IsQuestComplete(q) and "turnin" or "complete", info,
      { look = fillLook(ctx.level), player = player, ctx = ctx, killSeconds = killSeconds(), rested = restedXp() })
    local a = not api.IsQuestComplete(q) and holds and holds:Assess(q, ctx.level) or nil
    local heavy, guarded = a and T and a.score >= T.SOLO_MAX * T.WARN_SHARE, c and c.warning ~= nil
    local grind = w.grind or 0
    if c and grind > 0 then
      local xp, max = api.PlayerXP()
      grind = Fill.Bar(grind, restedXp(), max - xp, c)
    end
    w.worth[q] = { perMinute = c and c.perMinute or 0, risky = heavy or guarded or nil, bar = w.bar and math.max(w.bar, grind) }
  end
  return w.worth[q]
end

local filled

local MEANWHILE_LOOK = 6

local function fill(current, ctx)
  local Fill = ns.RouteFill
  if current.inserted or not Fill or (ns.ThreatHolds and ns.ThreatHolds.warming) or not ns.Features:IsOn("routeGrindFill") then return current end
  local grind = Fill.Grind(current.value, ctx, state)
  local data = ns.GeneratedAggregate
  local guides = data and data.factions and data.factions[ctx.faction]
  local player = playerPoint()
  if not (grind and guides and player) then return current end
  local log, skips = api.QuestLogIds(), 0
  local parts = {}
  for i, q in ipairs(log) do parts[i] = q .. (api.IsQuestComplete(q) and "c" or "") end
  for _ in pairs(ctx.skipped or {}) do skips = skips + 1 end
  local key = table.concat({ current.value.id, ctx.level, skips, player.inst, math.floor(player.x / 100), math.floor(player.y / 100),
    table.concat(parts, ",") }, "|")
  local now = api.Now()
  if not (filled and filled.key == key and now - filled.at < Fill.TTL) then
    local spot = Route:Point(current.value)
    local plan = Fill.Plan({ guides = guides, ctx = ctx, state = state, log = log, player = player, look = fillLook(ctx.level),
      killSeconds = killSeconds(), rested = restedXp(), reach = ns.RoutePort.REALIGN_FAR, greenRange = api.QuestGreenRange and api.QuestGreenRange() or 5, back = world(spot),
      toGo = grind.toGo }, grindOr(ctx.level, ctx.faction, spot))
    filled = { key = key, at = now, plan = plan }
  end
  local plan = filled.plan
  local stop = Fill.Stop(plan, grind)
  local best = plan.best
  ns.Journal:AppendChanged("route-fill", best and best.questId or "grind", { step = current.value.id, kind = best and best.kind,
    perMinute = best and math.floor(best.perMinute), rate = plan.rate, offered = #plan.better, weighed = #plan.all, cover = plan.cover,
    toGo = grind.toGo }, tostring(best and best.questId) .. "|" .. current.value.id)
  if stop and not ns.RoutePort.Skipped(stop, ctx) then current.guided, current.value, current.inserted = current.value, stop, true end
  return current
end

--- Puts the trainer the player chose (Route:Train), else a training stop, a class quest or a finished quest's turn-in
--- ahead of the guide's step (RoutePort.Priority), for the player's own state only, unless the player skipped it; sets
--- `note` when a key spell waits on money, and `later` to the class quest left for later (RoutePort.Priority's third
--- return: the step frame's dim line, Display/RouteLine.lua, and its map pin, Features/Route/Pins.lua). Returns `current`.
function Route:Prioritize(current, ctx, st)
  if st ~= state then return current end
  local chosen = self:Chosen()
  if chosen and ns.RoutePort.Skipped(chosen, ctx) then
    -- Skipped once, the chosen stop is gone: its skip is let go, so a later click on the same trainer shows it again.
    self:SetChosen(nil)
    if ns.RouteChoices then ns.RouteChoices:Forget(chosen) end
  elseif chosen then
    current.guided, current.value, current.inserted = current.value, chosen, true
    return current
  end
  -- D47: the guide's step waits on a giver who is not here; the walk's next step shows meanwhile, the mark stays.
  self.watched = current.value.variant ~= "inserted" and current.value or nil
  local gone = absence(current.value, ctx)
  if gone then
    local upcoming = ns.RoutePort.Upcoming(current.steps, ctx, st, MEANWHILE_LOOK)
    table.remove(upcoming, 1)
    local at = self:Point(current.value)
    local here = world(at) or playerPoint()
    local after = ns.RoutePort.MeanwhileStep(upcoming, { here = zoneOf(at and at.uiMapId or ctx.uiMapId),
      zone = function(s) local p = self:Point(s) return p and zoneOf(p.uiMapId) end,
      seconds = function(s)
        local w = world(self:Point(s))
        if not (here and w and w.inst == here.inst) then return nil end
        return legSeconds(math.sqrt((w.x - here.x) ^ 2 + (w.y - here.y) ^ 2), here.indoors)
      end })
    ns.Journal:AppendChanged("route-meanwhile", after and after.step.id or "none", { step = current.value.id, looked = #upcoming,
      why = not after and "far" or nil }, tostring(after and after.step.id) .. "|" .. current.value.id)
    if after then
      local meanwhile = ns.RoutePort.Meanwhile(current.value, after.step, gone.name, gone.why, self:View(after.step, ctx, st, nil, nil, true).text, gone.verdict)
      current.guided, current.value, current.inserted = current.value, meanwhile, true
    end
  end
  local training = ns.Facade.Training
  local stops = training ~= nil and ns.Features:IsOn("trainingStops")
  -- "now" or "way" (Training/Options.lua); nil when off.
  local classQuests = training ~= nil and ns.Settings:Get("classQuests") ~= "off" and ns.Settings:Get("classQuests") or nil
  local turnIns = ns.Features:IsOn("routeTurnIns")
  local flightPaths = ns.Flights ~= nil and ns.Features:IsOn("routeFlightPaths")
  current.later = (ns.ThreatHolds and ns.ThreatHolds:Later()) or ns.RoutePort.GroupLater(current.steps, ctx, st)
  local player = playerPoint()
  local w = player and weighing(current, ctx, player)
  local side
  if player then
    local worth = {}
    for _, it in ipairs(asideItems(player)) do
      local weighed = sideWorth(it.questId, ctx, player, w)
      it.perMinute, it.risky = weighed.perMinute, weighed.risky
      if ns.RoutePort.Worth(it, weighed.bar, ns.Plan:Goal()) then worth[#worth + 1] = it end
    end
    side = ns.RoutePort.SideStop(worth)
  end
  if side and ns.RoutePort.Skipped(side, ctx) then side = nil end
  local red = redBack(player, current.value)
  if not (stops or classQuests or turnIns or flightPaths or #red > 0) then
    if side then current.guided, current.value, current.inserted = current.value, side, true end
    return fill(current, ctx)
  end
  local p = (stops or classQuests) and trainingPriorities(training, ctx.level) or { quests = {} }
  -- A flight path stop serves the map the player is on or the guide step's (RoutePort.FarFlight).
  local maps, at = {}, current.value.point
  if ctx.uiMapId then maps[ctx.uiMapId] = true end
  if at and at.uiMapId then maps[at.uiMapId] = true end
  local unlearned = flightPaths and ns.Flights:Unlearned(fpAhead(current.steps, current.position)) or {}
  local input = { stops = stops, classQuests = classQuests, turnIns = turnIns, training = p, player = player,
    step = world(self:Point(current.value)), named = namedFrom(current.steps, current.position), trainers = {}, quests = {},
    turnins = turnIns and finished(player, ctx.skipped) or {}, work = turnIns and openWork(player, current, ctx, w) or {}, goal = ns.Plan:Goal(),
    red = red,
    flightPaths = flightPaths,
    unlearned = unlearned, learn = flightPaths and self:LearnStop(self:Point(current.value), unlearned) or nil,
    shown = self.current and self.current.inserted and self.current.value.id or nil,
    maps = maps, level = ctx.level, mapLevel = mapLevelOf(current.steps), farFlights = {} }
  if stops or classQuests then input.hearth = { ready = api.HearthReady() == true, place = api.BindLocation() } end
  if stops then input.trainers = trainerInputs(ctx.uiMapId, player) end
  for _, q in ipairs(classQuests and p.quests or {}) do
    local head = q.quests and q.quests[1] and actionable(q.quests[1], st, ctx.level)
    if head then
      local info, point = questInfo(head.questId), nil
      if info and head.kind == "accept" then point = info.starts and info.starts[1] end
      if info and head.kind == "turnin" then point = info.ends and info.ends[1] end
      local w = world(point)
      local town, places, flight, landing = tripTo(point, w, player)
      input.quests[#input.quests + 1] = { spellId = q.spellId, name = q.name, key = q.key, waited = q.waited, questId = head.questId,
        kind = head.kind, chain = head.chain, questName = questName(head.questId), point = point, world = w, town = town,
        places = places, flight = flight, landing = landing }
    end
  end
  local step, note, later = ns.RoutePort.Priority(input)
  step = step or side
  current.note, current.later = note, later or current.later
  local far = input.farFlights[1]
  if far or self.farFlight then
    ns.Journal:AppendChanged("route-fp-far", far and far.name or "none", { id = far and far.id, why = far and far.why, count = #input.farFlights,
      step = current.value.id }, tostring(far and far.id) .. "|" .. tostring(far and far.why))
  end
  self.farFlight = far
  -- A stop the player set aside (Skip step) stays aside.
  if step and not ns.RoutePort.Skipped(step, ctx) then current.guided, current.value, current.inserted = current.value, step, true end
  -- Why an on-the-way objective stop shows (D46 "nearby", finding 6 "off-route"), or that none does, once per change.
  local offered = step and step.why and step or nil
  if offered or self.offered then
    ns.Journal:AppendChanged("route-offer", offered and offered.id or "none", { why = offered and offered.why, candidates = #input.work,
      shown = offered ~= nil and current.value == offered or nil, step = (current.guided or current.value).id }, tostring(offered and offered.id))
  end
  self.offered = offered
  return fill(current, ctx)
end

local zoneAt, zoneBy = {}, nil
local function place(point, name, item)
  local m = point.uiMapId
  if zoneBy ~= api.MapZone then zoneAt, zoneBy = {}, api.MapZone end
  if m and not zoneAt[m] then zoneAt[m] = zoneOf(m) end
  return { point = point, world = world(point), name = name, item = item, zone = m and zoneAt[m] }
end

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

Route.CARAVAN = 0.1

local function caravanStop(stop, lines)
  for _, walk in ipairs(stop and lines or {}) do
    for _, p in ipairs(walk) do
      if p.point.uiMapId == stop.uiMapId and math.sqrt((p.point.x - stop.x) ^ 2 + (p.point.y - stop.y) ^ 2) > Route.CARAVAN then return stop end
    end
  end
  return nil
end

local function yardsBetween(a, b)
  if not (a and b and a.inst == b.inst) then return math.huge end
  return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

local function closestGiver(list, at)
  local best, bestD = nil, math.huge
  for _, npc in ipairs(list) do
    for _, p in ipairs((walks({ npc }))) do
      local d = yardsBetween(p.world, at)
      if d < bestD then best, bestD = npc, d end
    end
  end
  return best
end

local function stepTarget(step)
  for _, t in ipairs(step.elements) do if t.kind == "target" and t.name then return t.name end end
  return nil
end

local function npcPlaces(step, e, info)
  local wanted = {}
  for _, t in ipairs(step.elements) do if t.kind == "target" and t.name then wanted[t.name] = true end end
  local found, named = {}, {}
  for _, id in ipairs((e.kind == "accept" and info.starters or info.finishers) or {}) do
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
  if guide and not path then
    local near = {}
    for _, p in ipairs(places) do
      if yardsBetween(p.world, guide) <= (ns.RouteGuide and ns.RouteGuide.AREA or 40) then near[#near + 1] = p end
    end
    if #near > 0 then places = near end
  end
  return places, path, lines
end

local function sourcedBy(o, name)
  for _, id in ipairs(o.npcs or {}) do
    local npc = npcInfo(id)
    if npc and npc.name == name then return true end
  end
  for _, rows in ipairs({ o.objects or {}, o.mobs or {} }) do
    for _, row in ipairs(rows) do if row.name == name then return true end end
  end
  return false
end

aimsAtObjective = function(step, e, info)
  if not e.item then return true end
  local target = stepTarget(step)
  for _, o in ipairs(info.objectives or {}) do
    if o.kind == "item" and o.id == e.item then return not target or sourcedBy(o, target) end
  end
  return false
end

local WIDEN_REACH = 200

local function spotKey(p) return string.format("%d:%.4f:%.4f", p.uiMapId, p.x, p.y) end

local function beyondHim(o)
  if o.kind ~= "item" or not o.mobs then return nil end
  local top, faction = (api.PlayerLevel() or 60) + ns.RoutePort.REALIGN_RED, api.PlayerFaction and api.PlayerFaction()
  local over, able, shut = {}, {}, nil
  for _, id in ipairs(o.npcs or {}) do
    local npc = npcInfo(id)
    if npc and npc.name then
      local friendly = npc.friendly == "AH" or (npc.friendly ~= nil and npc.friendly == LETTER[faction])
      if friendly or (npc.minLevel or 0) <= top then able[npc.name] = true else over[npc.name] = true end
    end
  end
  for _, mob in ipairs(o.mobs) do
    if over[mob.name] and not able[mob.name] then
      shut = shut or {}
      for _, p in ipairs(mob.points or {}) do shut[spotKey(p)] = true end
    end
  end
  if not shut then return nil end
  for _, mob in ipairs(o.mobs) do
    if able[mob.name] then for _, p in ipairs(mob.points or {}) do shut[spotKey(p)] = nil end end
  end
  for _, p in ipairs(o.points or {}) do if not shut[spotKey(p)] then return shut end end
  return nil
end

local function itemPlaces(o, src, guideZone, guideWorld)
  local rows = src and ((src.kind == "object" and src.objects) or (src.kind == "npc" and src.npcs))
  local out, shut = {}, beyondHim(o)
  if rows then
    for _, row in ipairs(rows) do
      for _, p in ipairs(row.points or {}) do out[#out + 1] = place(p, row.name, o.name) end
    end
  else
    for _, p in ipairs(o.points or {}) do if not (shut and shut[spotKey(p)]) then out[#out + 1] = place(p, o.name) end end
  end
  if not guideZone or o.kind ~= "item" then return out, rows end
  for _, p in ipairs(out) do if p.zone == guideZone then return out, rows end end
  for _, mob in ipairs(o.mobs or {}) do
    for _, p in ipairs(mob.points or {}) do if not (shut and shut[spotKey(p)]) then out[#out + 1] = place(p, mob.name, o.name) end end
  end
  if rows then
    for _, p in ipairs(o.points or {}) do out[#out + 1] = place(p, o.name) end
  end
  local zone = {}
  for _, p in ipairs(out) do
    if p.zone == guideZone and yardsBetween(p.world, guideWorld) <= WIDEN_REACH then zone[#zone + 1] = p end
  end
  return zone, nil
end

local CAPITAL = {}
for _, uiMapId in ipairs(CAPITALS) do CAPITAL[uiMapId] = true end

local function cityCopies(found, guideZone)
  if not guideZone or CAPITAL[guideZone] then return found end
  local onZone = {}
  for _, p in ipairs(found) do if p.zone == guideZone and p.name then onZone[p.name] = true end end
  local out = {}
  for i, p in ipairs(found) do
    out[i] = p
    if p.name and onZone[p.name] and CAPITAL[p.point.uiMapId] and p.world then
      local x, y = api.WorldToMap(p.world.inst, p.world.x, p.world.y, guideZone)
      if x and y and x >= 0 and x <= 1 and y >= 0 and y <= 1 then out[i] = place({ uiMapId = guideZone, x = x, y = y }, p.name, p.item) end
    end
  end
  return out
end

local function usesItem(step)
  for _, e in ipairs(step.elements) do if e.kind == "use" and e.itemId then return true end end
  return false
end

local function objectivePlaces(e, info, places, seen, need, guideZone, guideWorld, used)
  local log = api.QuestObjectives(e.questId)
  local objectFirst = false
  for i, o in ipairs(used and info.objectives or {}) do
    objectFirst = objectFirst or (o.kind == "object" and #(o.points or {}) > 0 and not (log[i] and log[i].finished))
  end
  local function needed(i)
    local key = e.questId .. ":" .. tostring(i)
    if seen[key] or not wants(e, i, info.objectives[i]) or (log[i] and log[i].finished) then return false end
    if objectFirst and info.objectives[i].kind ~= "object" then return false end
    seen[key] = true
    return true
  end
  for i, o in ipairs(info.objectives or {}) do
    if needed(i) then
      need.count = need.count + 1
      if o.vendors then need.sold = (need.sold or 0) + 1 end
      local src = o.kind == "item" and ns.QuestRules and ns.QuestRules.ItemSource(o, npcInfo)
      local found, rows = itemPlaces(o, src, guideZone, guideWorld)
      need.npc = rows and src.kind == "npc" and rows[1] or nil
      for _, p in ipairs(cityCopies(found, guideZone)) do places[#places + 1] = p end
    end
  end
  for _, o in ipairs(info.extraObjectives or {}) do
    if o.index and not e.item and (not e.objective or e.objective == o.index) and not (log[o.index] and log[o.index].finished) then
      need.count = need.count + 1
      for _, p in ipairs(o.points or {}) do places[#places + 1] = place(p, o.text) end
    end
  end
end

-- D47 sightings by NPC id: { at, via } for the last time a nameplate, the mouseover, the target or a conversation
-- showed each NPC. Read only (Core/ClientApi/Frames.lua UnitNpcId, NameplateNpcIds; Quests.lua TalkingNpcId).
Route.sightings = {}
local function sighted(npcId, via)
  if npcId then Route.sightings[npcId] = { at = api.Now(), via = via } end
end

local function notePlate(npcId)
  if Route.friendlyPlates or not npcId then return end
  local npc = npcInfo(npcId)
  Route.friendlyPlates = npc ~= nil and npc.friendly ~= nil and npc.friendly == LETTER[api.PlayerFaction()] or nil
end
-- Route.watch: the watch over the shown step's giver, { stepId, questId, npcIds, name, why, since?, seen?, via?, taken?,
-- absent? }.

-- Says once per character what friendly nameplates are for and where to turn them on (D50); never sets the option.
local FRIENDLY_NPC_PLATES = { "nameplateShowFriendlyNPCs", "nameplateShowFriends" }

local function nameplateHint()
  local c = ns.Plan:Character()
  if c.nameplateHint or Route.friendlyPlates or not api.GetCVar then return end
  local on
  for _, name in ipairs(FRIENDLY_NPC_PLATES) do on = on or api.GetCVar(name) end
  if on == nil or on == "1" then return end
  c.nameplateHint = api.Now()
  ns.Notices:Say("Tauracle: turn on nameplates for friendly NPCs so the route can tell when a quest giver is away"
    .. " (look for Nameplates in the game's options).")
  ns.Journal:Append("route-nameplates", "hint", { cvar = on })
end

-- The giver of a step's first open accept or turn-in when it may be away (RoutePort.MayBeAbsent), with its places.
local function absentTarget(step, ctx)
  for _, e in ipairs(step.elements or {}) do
    if (e.kind == "accept" or e.kind == "turnin") and e.questId and ns.RoutePort.Element(e, ctx, state) == "open" then
      local info = questInfo(e.questId)
      local ids = info and ((e.kind == "accept" and info.starters or info.finishers) or {}) or {}
      local npc = ids[1] and npcInfo(ids[1])
      local why = info and ns.RoutePort.MayBeAbsent(step, e, info, npc)
      if not why or #ids == 0 then return nil end
      local places = npcPlaces(step, e, info)
      return { questId = e.questId, npcIds = ids, name = (places[1] and places[1].name) or (npc and npc.name), why = why, places = places }
    end
  end
  return nil
end

--- The watch, when the giver of `step` is absent now (RoutePort.Absent), else nil; journals `route-absent` when the
--- verdict changes (absent: why, seconds near, the last sighting; back: how he was seen).
absence = function(step, ctx)
  if step.variant == "inserted" then return nil end
  local target = absentTarget(step, ctx)
  if not target then
    Route.watch = nil
    return nil
  end
  if not (Route.watch and Route.watch.stepId == step.id and Route.watch.questId == target.questId) then
    Route.watch = { stepId = step.id, questId = target.questId, npcIds = target.npcIds, name = target.name, why = target.why }
    nameplateHint()
  end
  local now = api.Now()
  for _, id in ipairs(target.npcIds) do
    local s = Route.sightings[id]
    if s and (not Route.watch.seen or s.at > Route.watch.seen) then Route.watch.seen, Route.watch.via = s.at, s.via end
  end
  for _, shown in ipairs(api.NameplateNpcIds and api.NameplateNpcIds() or {}) do
    notePlate(shown)
    for _, id in ipairs(target.npcIds) do if shown == id then sighted(id, "nameplate") Route.watch.seen, Route.watch.via = now, "nameplate" end end
  end
  local sight = api.UnitInSight and target.name and api.UnitInSight(target.name)
  if sight then Route.watch.seen, Route.watch.via = now, sight end
  local player, near = playerPoint(), false
  for _, p in ipairs(target.places) do
    local w = p.world
    if player and w and w.inst == player.inst and (w.x - player.x) ^ 2 + (w.y - player.y) ^ 2 <= ns.RoutePort.ABSENT_YARDS ^ 2 then
      near = true
      break
    end
  end
  Route.watch.since = near and (Route.watch.since or now) or nil
  local verdict = ns.RoutePort.Absent(Route.watch, now)
  if verdict == "unseen" and not Route.friendlyPlates then verdict = nil end
  Route.watch.verdict = verdict
  if verdict and not Route.watch.absent then
    Route.watch.absent = now
    ns.Journal:Append("route-absent", Route.watch.name or "?", { step = step.id, quest = Route.watch.questId, why = Route.watch.why, verdict = verdict,
      seconds = Route.watch.since and (now - Route.watch.since) or nil, seen = Route.watch.via })
  elseif not verdict and Route.watch.absent then
    Route.watch.absent, Route.watch.taken = nil, nil
    ns.Journal:Append("route-absent", Route.watch.name or "?", { step = step.id, quest = Route.watch.questId, verdict = "back", seen = Route.watch.via })
  end
  return verdict and Route.watch or nil
end

-- A conversation with a watched giver: he is here, and the quest missing from what he offers means another player has
-- it under way (an escort), so he counts as absent until seen again.
local function talked()
  local id = api.TalkingNpcId and api.TalkingNpcId("npc")
  sighted(id, "talk")
  if not (Route.watch and id) then return end
  local mine = false
  for _, n in ipairs(Route.watch.npcIds) do mine = mine or n == id end
  if not mine then return end
  local offered = false
  local _, available = api.GossipQuests()
  local _, greeting = api.GreetingQuests()
  for _, list in ipairs({ available or {}, greeting or {} }) do
    for _, q in ipairs(list) do offered = offered or q.id == Route.watch.questId end
  end
  if api.QuestId and api.QuestId() == Route.watch.questId then offered = true end
  Route.watch.taken = not offered and api.Now() or nil
end

local SAME_SPOT_YARDS = 20

-- Points per quest weighed for the on-the-way objective stops. Basis: the Quests triage's POINTS (Features/Quests/Service.lua).
local WORK_POINTS = 60
local elsewhere = {}

local function indoorsOnly(o)
  for _, p in ipairs(o.points or {}) do if p.x >= 0 and p.y >= 0 then return false end end
  return #(o.points or {}) > 0
end

local function needsDungeon(info, log)
  if state:GroupQuests() then return false end
  for i, o in ipairs(info and info.objectives or {}) do
    if not (log[i] and log[i].finished) and indoorsOnly(o) then return true end
  end
  return false
end

openWork = function(player, current, ctx, w)
  local out = {}
  if not (player and ns.Facade.Quests) then return out end
  local here = {}
  for _, e in ipairs(current.value.elements or {}) do if e.questId then here[e.questId] = true end end
  local named = namedFrom(current.steps, 1)
  for _, id in ipairs(api.QuestLogIds()) do
    if not here[id] and not api.IsQuestComplete(id) and not (ctx.skipped and ctx.skipped[id .. ":o"]) and not state:Held(id) then
      local info = questInfo(id)
      local log = api.QuestObjectives(id)
      local best, bestYards, talk = nil, math.huge, false
      local onMap, onMapYards = nil, math.huge
      local shut = needsDungeon(info, log)
      local function consider(point, name)
        local w = world(point)
        if w and w.inst == player.inst then
          local d = (w.x - player.x) ^ 2 + (w.y - player.y) ^ 2
          local spot = { point = point, world = w, name = name }
          if d < bestYards then best, bestYards = spot, d end
          if d < onMapYards and point.uiMapId == ctx.uiMapId then onMap, onMapYards = spot, d end
        end
      end
      for i, o in ipairs(info and info.objectives or {}) do
        if not (log[i] and log[i].finished) then
          for _, p in ipairs(ns.RoutePort.Sample(o.points, WORK_POINTS)) do consider(p, o.name) end
        end
      end
      if shut then best = nil end
      if not best and not shut and ns.GeneratedRoute then
        local key = tostring(ctx.variant) .. ":" .. id
        elsewhere[key] = elsewhere[key] or ns.RoutePort.Elsewhere(ns.GeneratedRoute.guides, ctx, id)
        for _, s in ipairs(elsewhere[key]) do
          local point = ns.RoutePort.MapPoint(s.point, api.MapPosFromWorld)
          local target
          for _, e in ipairs(s.elements) do if e.kind == "target" then target = target or e.name end end
          if point then
            consider(point, target)
            talk = talk or target ~= nil
          end
        end
      end
      if best and onMap and onMap.name == best.name
        and (onMap.world.x - best.world.x) ^ 2 + (onMap.world.y - best.world.y) ^ 2 <= SAME_SPOT_YARDS ^ 2 then best = onMap end
      if best then
        local weighed = w and sideWorth(id, ctx, player, w) or {}
        out[#out + 1] = { questId = id, questName = (info and info.name) or questName(id), world = best.world, point = best.point,
          place = best.name, talk = talk, why = named[id] and "nearby" or "off-route", perMinute = weighed.perMinute, risky = weighed.risky, bar = weighed.bar,
          zone = api.MapName(best.point.uiMapId) }
      end
    end
  end
  return out
end

-- The loop index per step id while the arrow walks a step's guide waypoints, and the place on a patrol path while it
-- follows one (Guide.Patrol's trail).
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
    return brief, name .. " in sight (" .. how .. "): the arrow stays on its path" .. (slot and ("; TAUR_Target on " .. slot .. " targets it") or "")
  end
  local brief = name .. " walks a path, following it"
  if aim.mode == "trail" then
    return brief, string.format("%s walks a path: the arrow leads along its walk, point %d of %d; the line on the map shows the rest", name, aim.at, aim.count)
  end
  return brief, name .. " walks a path: the arrow points at its nearest point until you reach it, then leads along its walk; the line on the map shows the rest"
end

local function toFinish(e, ctx, st)
  if e.kind ~= "turnin" or e.skipIfIncomplete or ns.RoutePort.Element(e, ctx, st) ~= "unfinished" then return false end
  for _, o in ipairs(api.QuestObjectives(e.questId)) do if not o.finished then return true end end
  return false
end

local TALK = "Talk to "

local function withoutTalk(text, name)
  local from, to = string.find(text, TALK .. name, 1, true)
  if not from then return text end
  local rest = string.sub(text, to + 1)
  if rest ~= "" and not string.find(rest, "^%.") and string.sub(rest, 1, #TALK + 1) ~= " " .. TALK then return text end
  return (string.gsub(string.sub(text, 1, from - 1) .. string.gsub(rest, "^%.?%s*", ""), "%s+$", ""))
end

local function dealsNow(e, ctx, st, now)
  local status = ns.RoutePort.Element(e, ctx, st)
  return status == "open" or (status == "unfinished" and not (now and toFinish(e, ctx, st)))
end

local function stepText(step, ctx, st, now)
  local text = step.text
  for _, t in ipairs(text and step.elements or {}) do
    local known, needed = false, false
    for _, e in ipairs(t.kind == "target" and t.name and step.elements or {}) do
      local info = (e.kind == "accept" or e.kind == "turnin") and questInfo(e.questId)
      for _, id in ipairs(info and (e.kind == "accept" and info.starters or info.finishers) or {}) do
        local npc = npcInfo(id)
        if npc and npc.name == t.name then known, needed = true, needed or dealsNow(e, ctx, st, now) end
      end
    end
    if known and not needed then text = withoutTalk(text, t.name) end
  end
  local parts = { text ~= "" and text or nil }
  for _, advice in ipairs(step.advice or {}) do
    local wanted = false
    for _, q in ipairs(advice.questIds) do wanted = wanted or (st:InLog(q) and not st:Complete(q)) end
    if wanted then parts[#parts + 1] = advice.text end
  end
  return #parts > 0 and table.concat(parts, " ") or nil
end

function Route:Aim(step, ctx)
  if not ns.RouteGuide then return nil end
  ctx = ctx or self:Context()
  local kind, places, path, lines, seen, area, need = nil, {}, nil, nil, {}, false, { count = 0 }
  local guidePoint = step.point and ns.RoutePort.MapPoint(step.point, api.MapPosFromWorld)
  local guideZone = guidePoint and zoneOf(guidePoint.uiMapId)
  local anyOpen, finishing, waitFor = false, nil, nil
  for _, e in ipairs(step.elements) do
    if e.questId and ns.RoutePort.Element(e, ctx, state) == "open" then
      anyOpen = true
      local info = questInfo(e.questId)
      if e.kind == "complete" and not (info and not aimsAtObjective(step, e, info)) then
        area = true
        if info and kind ~= "npc" then
          kind = "area"
          objectivePlaces(e, info, places, seen, need, guideZone, guidePoint and world(guidePoint), usesItem(step))
        end
      elseif (e.kind == "accept" or e.kind == "turnin") and not kind and info then
        places, path, lines = npcPlaces(step, e, info)
        local stand = e.kind == "accept" and math.floor((info.special or 0) / 2) % 2 == 1 and info.starts and caravanStop(info.starts[1], lines)
        if stand then
          places, path, lines, waitFor = { place(stand, places[1] and places[1].name) }, nil, nil, places[1] and places[1].name or "the quest giver"
        end
        local ids = (e.kind == "accept" and info.starters or info.finishers) or {}
        if #places == 0 and #ids == 0 and not guidePoint and not (e.kind == "accept" and info.startItem) then
          for _, p in ipairs((e.kind == "accept" and info.starts or info.ends) or {}) do places[#places + 1] = place(p) end
        end
        kind = #places > 0 and "npc" or nil
      end
    end
  end
  for _, e in ipairs(anyOpen and {} or step.elements) do
    local info = toFinish(e, ctx, state) and questInfo(e.questId)
    if info then
      objectivePlaces({ questId = e.questId }, info, places, seen, need)
      if #places > 0 then kind, area, finishing = "area", true, true end
    end
  end
  if kind == "area" and need.count == 1 and need.npc and need.npc.paths then
    places, path, lines = walks({ need.npc })
    kind = "npc"
  end
  local input = { kind = kind, places = places, path = path ~= nil, player = origin(), zone = guideZone,
    hostile = kind == "area" and api.HostileTarget and api.HostileTarget() or false, stay = need.count > 0 and need.sold == need.count }
  if kind == "area" and ns.ThreatHolds and ns.Features:IsOn("threatHold") then
    local level, faction = ctx.level or api.PlayerLevel() or 1, api.PlayerFaction()
    input.risky = function(p) return p.point ~= nil and ns.ThreatHolds:Nearby(p.point, level, faction) ~= nil end
  end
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
  aim.path, aim.finishing = path, finishing
  if waitFor then aim.brief, aim.text = waitFor .. " gives it here", waitFor .. " gives the quest at the arrow: if nobody is there, wait" end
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

-- Yards a second on foot, and the yards of a walk on foot below whose time a step is reached without looking for a
-- flight. Basis: judgment (run speed is 7 yd/s; under 800 yards a flight master's detour rarely pays).
Route.WALK_SPEED, Route.FLY_FROM = 7, 800

local function masterZone(m) return zoneOf(m.point and m.point.uiMapId) end

-- How Route:Flight's line orders the flight masters it weighed, best first; another continent's are left out.
local WEIGHED = { chosen = 1, slower = 2, destination = 3, route = 4, unlinked = 5, unlearned = 6, class = 7, faction = 8 }

-- "name=why; ...": each flight master at its best standing over every landing (Flights:From's `why`, "slower" for one
-- that could fly there, "chosen" for the leg's).
local function weighedLine(standing)
  local list = {}
  for _, s in pairs(standing) do if WEIGHED[s.why] then list[#list + 1] = s end end
  table.sort(list, function(a, b)
    if WEIGHED[a.why] ~= WEIGHED[b.why] then return WEIGHED[a.why] < WEIGHED[b.why] end
    return a.name < b.name
  end)
  local parts = {}
  for i, s in ipairs(list) do parts[i] = s.name .. "=" .. s.why end
  return table.concat(parts, "; ")
end

--- The flight leg to a step's point, as Guide.Plan's plan with `to` (the taxi name to fly to): the arrow on the nearest
--- flight master with a path there (Flights:From) when walking to it, flying (the data's time) and walking on from where
--- the flight lands is faster than walking to the step. Every walk follows the zone crossings Guide.Plan walks
--- (Guide.WalkYards), so a landing beside the step across a border with no road counts the long way round. It lands at
--- the stop's own flight master (RoutePort.Priority's `fly.to`), else at the known flight master that makes the trip
--- shortest. nil when walking is faster (after landing or a hearth), the step is on another continent or within
--- the time of FLY_FROM yards on foot (unless the stop is reached by flight), or no known flight path helps. Once it has weighed the
--- flight masters it leaves `flightChoice` = { step (id), masters (weighedLine) }, journaled by Route:Refresh.
function Route:Flight(step, point)
  local player, target = origin(), world(point)
  if not (player and target and ns.Flights and ns.RouteGuide and target.inst == player.inst) then return nil end
  local pinst, here = player.inst, player.zone
  local there = zoneOf(point.uiMapId)
  local function walk(from, fromZone, to, toZone) return walkSeconds(from, fromZone, to, toZone, from.indoors) end
  local direct = walk(player, here, target, there)
  if direct < Route.FLY_FROM / Route.WALK_SPEED and step.trip ~= "fly" then return nil, direct end
  local F = ns.Flights
  local landings = step.fly and step.fly.to and { F:Master(step.fly.to) } or F:Landings(pinst)
  local m, dest, best = nil, nil, direct
  local standing = {}
  local function stand(master, why)
    local s = standing[master.id]
    if not s or WEIGHED[why] and (not WEIGHED[s.why] or WEIGHED[why] < WEIGHED[s.why]) then standing[master.id] = { name = master.name, why = why } end
  end
  for _, landing in ipairs(landings) do
    local from, _, weighed = F:From(player, landing.names[1])
    for _, w in ipairs(weighed or {}) do stand(w.m, w.why or "slower") end
    if from then
      local seconds = walk(player, here, from.world, masterZone(from)) + F.Seconds(from, landing) + walk(landing.world, masterZone(landing), target, there)
      if seconds < best then m, dest, best = from, landing, seconds end
    end
  end
  if m then stand(m, "chosen") end
  self.flightChoice = { step = step.id, masters = weighedLine(standing) }
  if not m then return nil, best end
  local place = #m.names == 1 and string.match(m.names[1], "^%s*([^,]-)%s*,") or m.zone or "?"
  local to = dest.names[1]
  return { kind = "flight", to = to, zone = masterZone(m), arrow = { instance = m.world.inst, x = m.world.x, y = m.world.y },
    text = string.format("Fly to %s from %s, %s", (step.fly and step.fly.town) or string.match(to, "^%s*([^,]-)%s*,") or to, m.name, place),
    key = string.format("flight:%s:%s:%.1f:%.1f", tostring(m.id), to, m.world.x, m.world.y) }, best
end

local function townOf(m) return m.names[1] and (string.match(m.names[1], "^%s*([^,]-)%s*,") or m.names[1]) or m.zone or "?" end

local function tripOver(point, lacking)
  local player, target = origin(), world(point)
  local F, data, masters, seen = ns.Flights, travelData(), {}, {}
  for _, p in ipairs(F and data.ports or {}) do
    for _, m in ipairs(seen[p.world.inst] and {} or F:Landings(p.world.inst)) do
      if not m.to then masters[#masters + 1] = { m = m, world = m.world, zone = masterZone(m) } end
    end
    for _, m in ipairs(seen[p.world.inst] and {} or F:Masters()) do
      if m.to and m.world.inst == p.world.inst then masters[#masters + 1] = { m = m, world = m.world, zone = masterZone(m) } end
    end
    seen[p.world.inst] = true
  end
  for _, m in ipairs(lacking or {}) do masters[#masters + 1] = { m = m, world = m.world, zone = masterZone(m), lacking = true } end
  return ns.RouteGuide.Voyage({ player = player, zone = player.zone, target = target, targetZone = zoneOf(point.uiMapId), ports = data.ports,
    masters = masters, ride = Route.RIDE_SECONDS, fly = function(a, b)
      local to = b.m.names[1]
      local flies = to and not b.lacking and (a.m.to == to or not a.m.to and a.m.names[1] ~= to and F:Flies(a.m, to))
      return flies and F.Seconds(a.m, b.m) or math.huge
    end,
    walk = function(a, b) return walkSeconds(a.world, a.zone, b.world, b.zone, a.world.indoors) end })
end

Route.LEARN_SAVES = 120

function Route:LearnStop(point, lacking)
  local player = origin()
  local F = ns.Flights
  local settled = {}
  for _, f in ipairs(lacking or {}) do
    local m = f.world and player and f.world.inst == player.inst and #(f.names or {}) == 1 and F:Master(f.names[1])
    if m then settled[#settled + 1] = m end
  end
  if not (point and settled[1] and world(point) and ns.RouteGuide) then return nil end
  local now = tripOver(point)
  if not now or now.seconds <= Route.RIDE_SECONDS then return nil end
  local with = tripOver(point, settled)
  local first = with and with.first
  if not (first and first.lacking) or now.seconds - with.seconds < Route.LEARN_SAVES then return nil end
  return first.m.id, now.seconds - with.seconds
end

function Route:Voyage(point, seconds)
  local player, target = origin(), world(point)
  if not (player and target and ns.RouteGuide) then return nil end
  if player.inst == target.inst and (seconds or 0) <= Route.RIDE_SECONDS then return nil end
  local F, trip = ns.Flights, tripOver(point)
  if not (trip and trip.dock) or (player.inst == target.inst and trip.seconds >= seconds) then return nil end
  local function leg(w, text, zone) return { kind = trip.to and "flight" or "dock", zone = zone, arrow = { instance = w.inst, x = w.x, y = w.y }, text = text,
    key = string.format("voyage:%s:%s:%.1f:%.1f", trip.dock.name, trip.landing.name, w.x, w.y) } end
  local ship = trip.dock.kind or "boat"
  if trip.to then
    local m = trip.master.m
    local to = m.to and F:Master(m.to) or trip.to.m
    local dock = townOf(to) ~= trip.dock.name and " at " .. trip.dock.name or ""
    local plan = leg(m.world, string.format("Fly to %s from %s, %s, then take the %s%s to %s", townOf(to), m.name, townOf(m), ship, dock, trip.landing.name), masterZone(m))
    plan.to = to.names[1]
    return plan
  end
  return leg(trip.dock.world, string.format("Take the %s at %s to %s", ship, trip.dock.name, trip.landing.name), trip.dock.zone)
end

function Route:WalkFirst(planned)
  local player, zone = origin(), planned.zone
  if not (player and zone and player.zone and player.zone ~= zone) then return end
  local path = {}
  for _, leg in ipairs(roadTo(player.zone, zone).path or {}) do path[#path + 1] = leg end
  local function gap(w) return math.sqrt((w.x - player.x) ^ 2 + (w.y - player.y) ^ 2) end
  while path[1] and gap(path[1].crossing.world) <= ns.RouteGuide.CROSSED do table.remove(path, 1) end
  local first = path[1] and path[1].crossing.world
  if not first then return end
  planned.arrow = { instance = first.inst, x = first.x, y = first.y }
  planned.text = ns.RouteGuide.Walk(path, api.MapName) .. ", then " .. string.lower(string.sub(planned.text, 1, 1)) .. string.sub(planned.text, 2)
  planned.key = string.format("%s:walk:%.1f:%.1f", planned.key, first.x, first.y)
end

--- Where the arrow points for a step and the travel leg on the way (Features/Route/Guide.lua): { kind, arrow, text?,
--- key, aim? = Route:Aim's text, aimBrief? (its short form for the compact line), path? }, or nil when the step has no
--- place. The arrow aims at Route:Aim's point when there is one, else the guide's.
function Route:Guide(step)
  local aim = self:Aim(step)
  local point = (aim and world(aim.point) and aim.point) or self:Point(step) or (aim and aim.point)
  if aim and point ~= aim.point then aim = nil end
  local spot = stepSpot(step)
  local guide = ns.RouteGuide
  if not guide then return point and { kind = "step", arrow = point, key = "step" } or nil end
  self.flightChoice = nil
  -- A stop reached by hearth keeps the hearth (RoutePort.Priority puts it before a flight).
  local planned, seconds
  if step.trip ~= "hearth" then planned, seconds = self:Flight(step, point) end
  if step.trip ~= "hearth" and not (planned and step.trip == "fly") then planned = self:Voyage(point, seconds) or planned end
  if planned then self:WalkFirst(planned) end
  planned = planned or self:Plan(point, spot)
  local crossing = planned and (planned.kind == "crossing" or planned.kind == "dock")
  -- A training stop reached by hearth (RoutePort.Priority's `travel`) names that leg instead of the walk; an inserted
  -- stop's walk says where the stop is.
  if crossing and step.travel and step.trip ~= "fly" then
    planned.text = step.travel
  elseif crossing and step.variant == "inserted" and point then
    planned.text = string.format("%s (the stop is at %s %.1f, %.1f)", planned.text, api.MapName(point.uiMapId) or "?", point.x * 100, point.y * 100)
  end
  local note = self.flightNote
  if planned and note and note.id == step.id then planned.text, planned.key = note.text, planned.key .. ":note" end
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
  local from = origin()
  if from then
    input.player = { x = from.x, y = from.y, inst = from.inst }
    local data = travelData()
    input.ports, input.crossings, input.shut = data.ports, data.crossings, Route.Shut
    input.zone, input.sub = from.zone, from.sub
    input.targetZone = point and zoneOf(point.uiMapId)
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

-- The quest data's objectives a step's open complete elements ask for and the quest log does not show finished, each
-- once: { { objective, required } }, `required` the log's amount, else the data's.
local function openObjectives(step, ctx)
  local out, seen = {}, {}
  for _, e in ipairs(step.elements) do
    local info = e.questId and (e.kind == "complete" and ns.RoutePort.Element(e, ctx, state) == "open" or toFinish(e, ctx, state)) and questInfo(e.questId)
    if info then
      local log = api.QuestObjectives(e.questId)
      for i, o in ipairs(info.objectives or {}) do
        local key = e.questId .. ":" .. i
        if not seen[key] and wants(e, i, o) and not (log[i] and log[i].finished) then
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
      for _, mob in ipairs(o.mobs or {}) do out[#out + 1] = { name = mob.name or o.name, points = mob.points or {} } end
    end
  end
  return out
end

function Route:Targets(step, ctx)
  local out = {}
  for _, row in ipairs(openObjectives(step, ctx or self:Context())) do
    local kind, npcs = row.objective.kind, row.objective.npcs or {}
    local alone = kind == "creature" or kind == "killcredit" or nil
    if (alone or kind == "item") and #npcs == 1 and row.required == 1 then out[#out + 1] = { npcId = npcs[1], alone = alone } end
  end
  return out
end

local WALK_CHECKS = 10

local function dangerOnWalk(step, ctx)
  local learns = false
  for _, e in ipairs(step.elements) do learns = learns or (e.kind == "fp" and ns.RoutePort.Element(e, ctx, state) == "open") end
  if not (learns and step.points and ns.ThreatHolds) then return nil end
  local from = ns.RoutePort.MapPoint(step.point, api.MapPosFromWorld)
  for _, raw in ipairs(step.points) do
    local to = ns.RoutePort.MapPoint(raw, api.MapPosFromWorld)
    if from and to and from.uiMapId == to.uiMapId then
      for i = 0, WALK_CHECKS do
        local share = i / WALK_CHECKS
        local near, mob = ns.ThreatHolds:Nearby({ uiMapId = to.uiMapId, x = from.x + (to.x - from.x) * share, y = from.y + (to.y - from.y) * share }, ctx.level, ctx.faction)
        if near then return (string.gsub(near, "nearby$", "on the way")), mob end
      end
    end
    from = to
  end
  return nil
end

local function dangerWhereItRoams(step, ctx)
  if not ns.ThreatHolds then return nil end
  for _, e in ipairs(step.elements) do
    local info = e.kind == "accept" and ns.RoutePort.Element(e, ctx, state) == "open" and questInfo(e.questId)
    local item = info and info.startItem
    local from = item and item.from or {}
    local beast = #from == 1 and from[1].kind == "npc" and not (item.id and api.ItemCount(item.id) > 0) and npcInfo(from[1].id)
    for _, p in ipairs(beast and beast.points or {}) do
      local near, mob = ns.ThreatHolds:Nearby(p, ctx.level, ctx.faction, { { npcId = from[1].id } })
      if near and mob ~= beast.name then return (string.gsub(near, "nearby$", "where " .. beast.name .. " roams")), mob end
    end
  end
  return nil
end

local function careful(step, ctx, point)
  local lines = {}
  for _, warning in ipairs(step.warnings) do
    if type(warning) == "string" then
      lines[#lines + 1] = warning
    elseif ns.RouteFilter.Applies(warning.filter, ctx) then
      lines[#lines + 1] = warning.text
    end
  end
  local near, mob
  if point and ns.ThreatHolds then near, mob = ns.ThreatHolds:Nearby(point, ctx.level, ctx.faction, Route:Targets(step, ctx)) end
  if near and not string.find(table.concat(lines, "\n"), mob, 1, true) then lines[#lines + 1] = near end
  local roam, roamer = dangerWhereItRoams(step, ctx)
  if roam and not string.find(table.concat(lines, "\n"), roamer, 1, true) then lines[#lines + 1] = roam end
  local walk, walker = dangerOnWalk(step, ctx)
  if walk and not string.find(table.concat(lines, "\n"), walker, 1, true) then lines[#lines + 1] = walk end
  return #lines > 0 and lines or nil
end

local function startText(element, step)
  local info = element.kind == "accept" and questInfo(element.questId)
  local item = info and info.startItem
  if not item or (item.name and string.find(step.text or "", item.name, 1, true)) then return nil end
  return ns.RoutePort.StartText(item, item.id and api.ItemCount(item.id) > 0, step, element.questId)
end

local function questText(element, level)
  local text, quests = element.text, ns.Facade.Quests
  if not (quests and element.questId and (element.kind == "accept" or element.kind == "turnin") and ns.Features:IsOn("questXp")) then return text end
  local xp = quests:Xp(element.questId, level)
  if xp <= 0 then return text end
  return (string.gsub(text, " %(%d+ xp%)$", "")) .. " (" .. xp .. " xp)"
end

-- Why the player cannot take an accept yet, in a few words, naming the quest that opens it; one of the same name (a
-- chain's earlier part) as "the <name> quest before it" (RoutePort.Before).
local function waitText(q, st)
  local wait = st.Waits and st:Waits(q)
  if not wait then return nil end
  local name = questName(q)
  local function other(of, id, how) return ns.RoutePort.Before(questName(of), questName(id), how) end
  if wait.took then return name .. " is closed: you took " .. other(q, wait.took, "took") end
  if st:InLog(wait.needs) then return name .. " opens after you turn in " .. other(q, wait.needs) end
  local deeper = st:Waits(wait.needs)
  if deeper and deeper.needs and st:InLog(deeper.needs) then
    return name .. " needs " .. other(q, wait.needs) .. " first, which opens after you turn in " .. other(wait.needs, deeper.needs, "deeper")
  end
  return name .. " needs " .. other(q, wait.needs) .. " first"
end

local failed = {}

local function failedText(step)
  for _, e in ipairs(step.elements) do
    if (e.kind == "complete" or e.kind == "turnin") and failed[e.questId] and state:InLog(e.questId) then
      local info = questInfo(e.questId)
      local giver = info and info.starters and info.starters[1] and npcInfo(info.starters[1])
      return "You failed " .. ((info and info.name) or questName(e.questId)) .. ": abandon it, then take it again"
        .. (giver and giver.name and (" from " .. giver.name) or "")
    end
  end
  return nil
end

local function useText(step, ctx, st)
  local open = false
  for _, e in ipairs(step.elements) do open = open or (e.questId ~= nil and ns.RoutePort.Element(e, ctx, st) == "open") end
  for _, e in ipairs(open and step.elements or {}) do
    if e.kind == "use" and e.text and ns.RouteFilter.Applies(e.filter, ctx) then return e.text end
  end
  return nil
end

function Route:View(step, ctx, st, waiting, note, now)
  ctx, st = ctx or self:Context(), st or state
  local parts = {}
  parts[1] = stepText(step, ctx, st, now)
  if step.reason then parts[#parts + 1] = step.reason end
  local quests, unavailable, finish, listed, working = {}, {}, nil, {}, false
  for _, element in ipairs(step.elements) do
    local status = element.text and ns.RoutePort.Element(element, ctx, st)
    working = working or (status == "open" and element.kind == "complete")
    if status == "open" or (status == "unfinished" and element.kind == "turnin") then
      local text, start = questText(element, ctx.level), startText(element, step)
      if start then text = start .. ": " .. string.gsub(text, "^Accept ", "") end
      if now and toFinish(element, ctx, st) then
        finish = finish or {}
        finish[element.questId], text = true, ns.RoutePort.FinishText(text)
        text, listed[text] = not listed[text] and text, true
      end
      if text then quests[#quests + 1] = text end
    end
    if status == "unavailable" then unavailable[#unavailable + 1] = element end
  end
  if #quests > 0 then parts[#parts + 1] = table.concat(quests, ", ") end
  local reasons, seen = {}, {}
  for _, list in ipairs({ unavailable, not working and waiting or {} }) do
    for _, element in ipairs(list) do
      -- Each reason once: quests of one name ("Beached Sea Creature") wait on the same quest.
      local reason = not seen[element.questId] and waitText(element.questId, st)
      seen[element.questId] = true
      if reason and not seen[reason] then reasons[#reasons + 1], seen[reason] = reason, true end
    end
  end
  if #reasons > 0 then parts[#parts + 1] = table.concat(reasons, "; ") end
  if note then parts[#parts + 1] = note end
  local said = {}
  for i, part in ipairs(parts) do
    local within = false
    for j, other in ipairs(parts) do
      if j ~= i and (#other > #part or (other == part and j < i)) and string.find(other, part, 1, true) then within = true end
    end
    if not within then said[#said + 1] = part end
  end
  parts = said
  if #parts == 0 then
    for _, e in ipairs(step.elements) do
      local name = e.kind == "complete" and e.questId and ns.RoutePort.Element(e, ctx, st) == "open" and questName(e.questId)
      local finish = name and "Finish " .. name
      if finish and parts[#parts] ~= finish then parts[#parts + 1] = finish end
    end
  end
  local view = { text = #parts > 0 and table.concat(parts, " - ") or "Next route step", reason = step.reason,
    how = failedText(step) or useText(step, ctx, st) or rareText(step, ctx, st) or grindText(step, ctx), finish = finish }
  if view.how and not string.find(view.text, view.how, 1, true) then view.text = view.how .. " - " .. view.text end
  local point = self:Point(step)
  local aim = finish and self:Aim(step, ctx)
  if point and not (aim and aim.finishing) then
    -- The map's name once: left out of `where` when the step's text already says it ("fly to Thunder Bluff").
    local map, at = api.MapName(point.uiMapId) or ("map " .. point.uiMapId), string.format("%.1f, %.1f", point.x * 100, point.y * 100)
    view.where = string.find(view.text, map, 1, true) and at or (map .. " " .. at)
  end
  view.careful = careful(step, ctx, point)
  return view
end

local RARE = { rare = true, rareelite = true }
local ROAD = { from = 150, look = 1500, step = 50, near = 45, above = 5 }
local road = {}

local function roadGroups(from, to, yards, uiMapId, level, faction)
  local w, h = api.MapSize(uiMapId)
  local groups, best = {}, nil
  for at = 0, w and h and math.min(yards - ROAD.near, ROAD.look) or -1, ROAD.step do
    local x, y = api.WorldToMap(from.inst, from.x + (to.x - from.x) * at / yards, from.y + (to.y - from.y) * at / yards, uiMapId)
    for _, s in ipairs(x and y and x >= 0 and x <= 1 and y >= 0 and y <= 1 and ns.Mobs:Near(uiMapId, x, y, ROAD.near / w, ROAD.near / h) or {}) do
      local m = ns.Mobs:Mob(s.npcId)
      local strong = m and not RARE[m.rank] and m.maxLevel < ns.Threat.UNKNOWN_LEVEL and (m.minLevel >= level + ROAD.above or (m.rank ~= "normal" and m.minLevel >= level))
      if strong and m.react and m.react[faction] == "hostile" then
        local g = groups[m.name] or { mob = m, n = 0, seen = {} }
        local spot = s.x .. ":" .. s.y
        groups[m.name] = g
        if not g.seen[spot] then g.seen[spot], g.n = true, g.n + 1 end
      end
    end
  end
  for _, g in pairs(groups) do
    local m = g.mob
    if (g.n > 1 or m.rank ~= "normal") and (not best or m.maxLevel > best.mob.maxLevel
      or (m.maxLevel == best.mob.maxLevel and (g.n > best.n or (g.n == best.n and m.name < best.mob.name)))) then best = g end
  end
  return best
end

function Route:RoadDanger(plan)
  local arrow = plan and not plan.death and plan.arrow
  if not (arrow and ns.Mobs and ns.ThreatHolds and ns.Features:IsOn("dangerWarning")) then return nil end
  local from, uiMapId = origin(), (api.PlayerMapPosition())
  if not (from and uiMapId) then return nil end
  local to = arrow.instance and { inst = arrow.instance, x = arrow.x, y = arrow.y } or world(arrow)
  if not to or to.inst ~= from.inst then return nil end
  local yards = math.sqrt((to.x - from.x) ^ 2 + (to.y - from.y) ^ 2)
  if yards < ROAD.from then return nil end
  local level, faction = api.PlayerLevel() or 1, api.PlayerFaction()
  local key = table.concat({ uiMapId, level, math.floor(from.x / 100), math.floor(from.y / 100), math.floor(to.x / 100), math.floor(to.y / 100) }, ":")
  if road.key ~= key then
    local g = roadGroups(from, to, yards, uiMapId, level, faction)
    road = { key = key, text = g and string.format("go round %s%s (level %d%s) on the line to the arrow", g.n > 1 and (g.n .. " x ") or "", g.mob.name,
      g.mob.maxLevel, g.mob.rank ~= "normal" and " elite" or "") or nil }
  end
  return road.text
end

local function roadFirst(careful, danger)
  if not danger then return careful end
  local out = { danger }
  for _, line in ipairs(careful or {}) do out[#out + 1] = line end
  return out
end

function Route:Ahead(count)
  local ctx = self:Context()
  local current = self:Current(ctx, state)
  if not current then return {} end
  local views, choices = {}, ns.RouteChoices
  if current.inserted then views[1] = self:View(current.value, ctx, state, nil, current.note, true) end
  for _, item in ipairs(ns.RoutePort.Upcoming(current.steps, ctx, state, count + 1 - #views)) do
    local view = self:View(item.step, ctx, state, item.passed, #views == 0 and current.note or nil, #views == 0)
    view.note = choices and choices:Note(item.step) or nil
    views[#views + 1] = view
  end
  local plan = views[1] and self:Guide(current.value)
  if plan then
    views[1].travel, views[1].aim, views[1].aimBrief = plan.text, plan.aim, plan.aimBrief
    views[1].careful = roadFirst(views[1].careful, self:RoadDanger(plan))
  end
  return views
end

function Route:Preview(level)
  local ctx = self:Context()
  ctx.level, ctx.preview = level, true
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

--- { [questId] = true } for the quests the route will act on from the current step on (RoutePort.Ahead: a quest in the
--- log only through an open objective or turn-in), with the route's current step; nil when there is no route step.
function Route:Uses(ctx, st)
  ctx, st = ctx or self:Context(), st or state
  local current = self:Current(ctx, st)
  if not current then return nil end
  local used, at = ns.RoutePort.Ahead(current.steps, ctx, st, current.position)
  -- A quest in the log behind the current step stays on the route while it is worth the trip (Route:Worth).
  for _, item in ipairs(ns.RoutePort.Behind(current.steps, ctx, st, current.position)) do
    for _, q in ipairs(item.quests) do
      if st ~= state or self:Worth(q, ctx, current) ~= false then
        used[q] = true
        if not at[q] or item.position < at[q] then at[q] = item.position end
      end
    end
  end
  return used, current, at
end

function Route:Worth(q, ctx, current)
  ctx = ctx or self:Context()
  current = current or self:Current(ctx, state)
  local player = playerPoint()
  if not (current and player and ns.Facade.Quests and ns.Facade.Quests.Xp) then return nil end
  local w = weighing(current, ctx, player)
  local item = sideWorth(q, ctx, player, w)
  return ns.RoutePort.Worth(item, item.bar, ns.Plan:Goal()), { perMinute = item.perMinute, risky = item.risky, bar = item.bar }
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

local function stepWords(step)
  if step.text then return step.text end
  for _, e in ipairs(step.elements) do
    if e.questId then return questName(e.questId) end
  end
  return "a step"
end

function Route:Realignment(ctx)
  ctx = ctx or self:Context()
  if ctx.mode == "complete" or not ns.Sources or self.ledBy == "Aggregate" then return nil end
  for _, answer in ipairs(ns.Sources:Answers("RouteSource", "StepsFor", ctx)) do
    local steps = answer.value
    if ns.RoutePort.Serves(steps, ctx.level) and not (steps[1] and steps[1].variant == "aggregate") then
      local look = { greenRange = api.QuestGreenRange and api.QuestGreenRange() or 5, level = function(q)
        local info = questInfo(q)
        return info and tonumber(info.level) or nil
      end }
      local saved = self:Mark(ctx.variant)
      local from = saved and ns.RoutePort.Find(steps, saved.id)
      if not from then
        ctx.mark = saved or {}
        from = ns.RoutePort.Start(steps, ctx, state)
      end
      look.from = from
      local shown = saved and ns.RoutePort.Find(steps, saved.shown) or from
      -- D48: experience over travel; a quest behind the mark below the triage's low-xp line is no side stop.
      local quests = ns.Facade.Quests
      if quests and quests.Xp then
        local _, needed = api.PlayerXP()
        local player = playerPoint()
        look.xp = function(q) return quests:Xp(q, ctx.level) end
        look.least = (ns.QuestRules and ns.QuestRules.LOW_SHARE or 0) * (needed or 0)
        look.seconds = function(s)
          local w = world(self:Point(s))
          if not (player and w and w.inst == player.inst) then return nil end
          return legSeconds(math.sqrt((w.x - player.x) ^ 2 + (w.y - player.y) ^ 2), player.indoors)
        end
      end
      local position, step, why, behind = ns.RoutePort.Realign(steps, ctx, state, look)
      if position == from or position == shown then position, step, why = nil, nil, nil end
      local aside, names, seen = {}, {}, {}
      for _, b in ipairs(behind or {}) do
        for _, q in ipairs(b.quests) do
          if not seen[q] then
            seen[q], aside[#aside + 1], names[#names + 1] = true, q, questName(q)
          end
        end
      end
      if not position and #aside == 0 then return nil end
      local line = position
        and string.format("Realign: move from %s to %s — %s%s", guideLabel(steps, shown), guideLabel(steps, position), stepWords(step),
          why == "log" and " (a quest in your log)" or "")
        or string.format("Realign: on the way, %s (in your log); the route stays at %s", table.concat(names, ", "), guideLabel(steps, shown))
      return { variant = ctx.variant, id = step and step.id, steps = steps, position = position, step = step, from = from, why = why,
        aside = aside, line = line }
    end
  end
  return nil
end

function Route:Realign(trigger)
  local plan = self:Realignment()
  if not plan then return nil end
  trigger = trigger or "button"
  if plan.position then
    local saved = marks()
    local old = saved[plan.variant]
    local undo = type(old) == "table" and { id = old.id, from = old.from } or { none = true }
    saved[plan.variant] = { id = plan.id, undo = undo }
    local red = redPassed()
    for q, reason in pairs(ns.RoutePort.Passed(plan.steps, plan.from, plan.position, self:Context(), state)) do
      if reason == "held" or reason == "waits" then red[q] = red[q] or reason end
    end
    ns.Journal:Append("route-mark", plan.id, { from = undo.id, to = plan.id, why = "realign", target = plan.why, level = state:Level(),
      trigger = trigger })
  end
  local c = ns.Plan:Character()
  c.route = type(c.route) == "table" and c.route or {}
  c.route.aside = #plan.aside > 0 and plan.aside or nil
  if #plan.aside > 0 then
    ns.Journal:Append("route-aside", table.concat(plan.aside, ","), { at = plan.steps[plan.from] and plan.steps[plan.from].id,
      trigger = trigger, level = state:Level() })
  end
  self.lastId = false
  self:Refresh()
  return plan
end

--- Puts back the mark the last Realign replaced. Returns whether there was one.
function Route:Unrealign(variant)
  variant = variant or self:Context().variant
  local saved = marks()
  local m = saved[variant]
  local undo = type(m) == "table" and m.undo
  if not undo then return false end
  saved[variant] = not undo.none and { id = undo.id, from = undo.from } or nil
  ns.Plan:Character().route.aside = nil
  ns.Journal:Append("route-mark", tostring(undo.id or "none"), { from = m.id, to = undo.id, why = "undo", level = state:Level() })
  self.lastId = false
  self:Refresh()
  return true
end

--- Moves the saved mark back to the first step of the route that `keys` (Port.Key or step id = true: skips just taken
--- back) names before it, so those steps come back in order. Returns whether the mark moved.
function Route:Unskipped(keys)
  local ctx = self:Context()
  local saved = self:Mark(ctx.variant)
  if not (saved and saved.id and ns.Sources) then return false end
  for _, answer in ipairs(ns.Sources:Answers("RouteSource", "StepsFor", ctx)) do
    local steps = answer.value
    local at = ns.RoutePort.Find(steps, saved.id)
    if at then
      for i = 1, at - 1 do
        local step = steps[i]
        if keys[ns.RoutePort.Key(step)] or keys[step.id] then
          marks()[ctx.variant] = { id = step.id, undo = saved.undo }
          ns.Journal:Append("route-mark", step.id, { from = saved.id, to = step.id, why = "unskip", level = state:Level() })
          return true
        end
      end
      return false
    end
  end
  return false
end

--- The steps behind the route's current step that hold an open objective or turn-in of a quest in the log the steps
--- ahead never name (RoutePort.Behind): the route never walks back to them, and keeps their quests (Route:Uses).
function Route:Behind(ctx, st)
  ctx, st = ctx or self:Context(), st or state
  local current = self:Current(ctx, st)
  if not current then return {} end
  return ns.RoutePort.Behind(current.steps, ctx, st, current.position)
end

local stepListeners = {}

local function viewNow(self, current)
  return current and self:View(current.value, nil, nil, current.waiting, current.note, true) or nil
end

function Route:Draw(current, plan)
  self.guideKey, self.plan, self.drawnRoad = plan and plan.key or nil, plan, nil
  local view = viewNow(self, current)
  self.drawnText = view and view.text
  if view and plan then
    view.travel, view.leg, view.aim, view.aimBrief = plan.text, plan.kind, plan.aim, plan.aimBrief
    self.drawnRoad = self:RoadDanger(plan)
    view.careful = roadFirst(view.careful, self.drawnRoad)
  end
  ns.RouteLine:Show(view)
  local target = plan and (plan.death or ns.Features:IsOn("routeArrow")) and plan.arrow or nil
  -- A travel leg's target names the leg, so arriving there never reads as at the step.
  if target and plan.kind ~= "step" then
    local a = target
    target = { uiMapId = a.uiMapId, instance = a.instance, x = a.x, y = a.y, area = a.area, trail = a.trail, sight = a.sight,
      leg = { kind = plan.kind, name = plan.into } }
  end
  -- The flight master the nearby line names has the arrow once the player asks for it (Route:AimNearby), until the
  -- path is learned or the player asks again; a ghost's arrow keeps to the corpse.
  local near = self.nearby
  if target and near and near.point and self.nearbyAimed == near.id and not plan.death then
    target = { uiMapId = near.point.uiMapId, x = near.point.x, y = near.point.y, leg = { kind = "fp", name = "Flight path: " .. near.name } }
  end
  ns.Arrow:SetTarget(target)
  -- The patrol of the step's NPC on the world map, beside the guide's own lines.
  local path = plan and plan.path or nil
  if path ~= self.path then
    self.path = path
    ns.CombatQueue:Run(function() ns.MapPins:SetLines("route-path", Route.path or {}) end)
  end
end

function Route:Follow()
  local current = self.current
  if not current then return end
  -- The giver watched (D47) going absent or coming back changes the step shown.
  if self.watched and not (api.OnTaxi and api.OnTaxi()) then
    local was = Route.watch and Route.watch.absent ~= nil
    absence(self.watched, self:Context())
    if (Route.watch and Route.watch.absent ~= nil) ~= was then return self:Schedule() end
  end
  local plan = self:Death(current) or self:Guide(current.value)
  local nearMoved = self:NearbyFlight(current)
  if nearMoved or (plan and plan.key or nil) ~= self.guideKey or (plan and self:RoadDanger(plan) ~= self.drawnRoad) then self:Draw(current, plan) end
end

--- The flight master near the player whose path the character lacks (Flights:Nearby, under `routeFlightPaths`), on the
--- route or off it, unless the step shown gets it (a path learned before the guide's own step skips no open step,
--- RoutePort.Upcoming): kept as `nearby`, its line given to the step frame, and journaled
--- ("fp-nearby": the nearest one weighed, its yards and why it shows or not) each time that verdict changes. Returns
--- whether the flight master shown changed.
function Route:NearbyFlight(current)
  local near, why, weighed, yards = nil, "off", nil, nil
  if current and ns.Flights and ns.Features:IsOn("routeFlightPaths") and not (api.OnTaxi and api.OnTaxi()) then
    near, why, weighed, yards = ns.Flights:Nearby(playerPoint(), current.value.elements)
  end
  local id = weighed and weighed.id or nil
  ns.Journal:AppendChanged("fp-nearby", weighed and weighed.name or "none",
    { id = id, why = why, yards = yards and math.floor(yards + 0.5) or nil, place = weighed and weighed.town or nil, step = current and current.value.id or nil },
    tostring(id) .. "|" .. why)
  local moved = (near and near.id) ~= (self.nearby and self.nearby.id)
  self.nearby = near
  if moved then self.nearbyAimed = nil end
  if ns.RouteLine then ns.RouteLine:SetNearby(near and ns.Flights.NearLine(near) or nil) end
  return moved
end

--- Points the arrow at the flight master the nearby line names (the step frame's button), or back at the step when it
--- already points there. Returns whether the arrow points at the flight master now.
function Route:AimNearby()
  local near = self.nearby
  self.nearbyAimed = near and self.nearbyAimed ~= near.id and near.id or nil
  ns.Journal:Append("fp-nearby-aim", near and near.name or "none", { id = near and near.id, aimed = self.nearbyAimed ~= nil })
  if self.current then self:Draw(self.current, self.plan) end
  return self.nearbyAimed ~= nil
end
if ns.Arrow then ns.Arrow.follow = function() Route:Follow() end end

function Route:OnStep(fn) stepListeners[#stepListeners + 1] = fn end

--- Recomputes the step; on a change it journals the step, moves the pin highlight and tells the OnStep listeners.
--- The line and the arrow are redrawn on a step change and whenever the arrow's target or travel leg moves (a new
--- zone, walking into the cave), with no new step.
-- The route's current step with `step` (kept from before a /reload on the taxi) as its step: the guide's place at it
-- when it is one of the guide's steps; nil when the route has no step now.
local function heldAs(self, step)
  local current = self:Current()
  if not current then return nil end
  current.value, current.inserted, current.guided = step, step.variant == "inserted" or nil, nil
  for i, s in ipairs(current.inserted and {} or current.steps or {}) do
    if s.id == step.id then current.position = i end
  end
  return current
end

local function settled(step, ctx)
  if ns.RoutePort.Skipped(step, ctx) then return true end
  local done = false
  for _, e in ipairs(step.elements or {}) do
    if e.kind == "fly" and ns.RouteFilter.Applies(e.filter, ctx) then return false end
    local status = ns.RoutePort.Element(e, ctx, state)
    if status ~= nil and status ~= "done" then return false end
    done = done or status == "done"
  end
  return done
end

function Route:Refresh()
  ns.RoutePort.refresh = (ns.RoutePort.refresh or 0) + 1
  -- On a taxi the step the player took off with stays: the player's place in the air would bring other steps near.
  -- It is kept for the character (TauracleCharacter.heldStep), so a /reload in the air keeps it too.
  local onTaxi = api.OnTaxi and api.OnTaxi()
  local character = ns.Plan:Character()
  local ctx = onTaxi and self:Context()
  local shown = onTaxi and self.current and not settled(self.current.value, ctx) and self.current or nil
  local kept = onTaxi and type(character.heldStep) == "table" and character.heldStep.id and not settled(character.heldStep, ctx)
    and character.heldStep or nil
  local held = onTaxi and ns.Features:IsOn("routeLine") and (shown or (not self.current and kept and heldAs(self, kept))) or nil
  local current = held or (ns.Features:IsOn("routeLine") and self:Current()) or nil
  if current and not held and not logUnread() then remember(current) end
  self.current = current
  character.heldStep = onTaxi and (current and current.value or self:Loading() and kept) or nil
  local id = current and current.value.id or nil
  local moved = id ~= self.lastId
  -- The class quest left for later (the step frame's dim line and its pin) changing on the same step redraws both.
  local later = current and current.later and current.later.text or nil
  local laterMoved = later ~= self.lastLater
  self.lastLater = later
  local nearMoved = self:NearbyFlight(current)
  self.flightChoice = nil
  local plan = self:Death(current) or (current and self:Guide(current.value)) or nil
  local key = plan and plan.key or nil
  local choice = self.flightChoice
  if choice and current and choice.step == current.value.id then
    local leg = plan and plan.kind == "flight" and ("fly:" .. tostring(plan.to)) or "no flight"
    ns.Journal:AppendChanged("travel-flight", choice.step, { leg = leg, masters = choice.masters }, choice.step .. "|" .. leg .. "|" .. choice.masters)
  end
  if not moved then
    if laterMoved then
      for _, fn in ipairs(stepListeners) do fn() end
      self:Draw(current, plan)
    elseif nearMoved or key ~= self.guideKey or (current and viewNow(self, current).text ~= self.drawnText) then
      self:Draw(current, plan)
    end
    return current
  end
  self.lastId = id
  for _, fn in ipairs(stepListeners) do fn() end
  local highlight
  if current then
    local step, ctx = current.value, self:Context()
    -- uiMapId, x, y: the guide's point (the pin); arrow: where the arrow leads first; at: the player's.
    local point, pmap, px, py = self:Point(step), api.PlayerMapPosition()
    local a = plan and plan.arrow
    ns.Journal:Append("route-step", step.id, {
      guide = step.guide, index = step.index, variant = step.variant, level = ctx.level, quests = questIds(step),
      text = step.text, source = current.provenance.sourceId, uiMapId = point and point.uiMapId, x = point and point.x, y = point and point.y,
      at = pmap and string.format("%s:%.3f,%.3f", tostring(pmap), px or 0, py or 0) or nil,
      arrow = a and (a.uiMapId and string.format("%s:%.3f,%.3f", tostring(a.uiMapId), a.x, a.y)
        or string.format("world%s:%.1f,%.1f", tostring(a.instance), a.x, a.y)) or nil,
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
  "QUEST_REMOVED", "QUEST_LOG_UPDATE", "PLAYER_XP_UPDATE", "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST", "PLAYER_CONTROL_GAINED" }) do
  ns.Events:On(event, schedule)
end
ns.Events:On("BAG_UPDATE_DELAYED", function()
  for _, e in ipairs(Route.current and Route.current.value.elements or {}) do
    local info = e.kind == "accept" and questInfo(e.questId)
    if info and info.startItem then return schedule() end
  end
end)
Route.LOGIN_SECONDS = 10
ns.Events:On("PLAYER_ENTERING_WORLD", function(isLogin)
  if not isLogin then return end
  loggingIn = true
  api.After(Route.LOGIN_SECONDS, function()
    loggingIn = false
    Route:Schedule()
  end)
end)
ns.Events:On("QUEST_TURNED_IN", function(questId)
  if questId then turnedIn[questId] = true end
  schedule()
end)
-- A quest that leaves the log and is not turned in within ABANDON_WAIT seconds (QUEST_TURNED_IN may come after
-- QUEST_REMOVED) was abandoned: kept for the character and journalled as `route-abandon`.
Route.ABANDON_WAIT = 1
function Route:Removed(questId)
  if type(questId) ~= "number" then return end
  api.After(Route.ABANDON_WAIT, function()
    if turnedIn[questId] or api.IsQuestCompleted(questId) or api.IsQuestInLog(questId) then return end
    if failed[questId] then
      failed[questId], redPassed()[questId] = nil, "failed"
      return Route:Schedule()
    end
    abandoned()[questId] = api.Now()
    ns.Journal:Append("route-abandon", tostring(questId), { name = questName(questId), level = state:Level() })
    Route:Schedule()
  end)
end
ns.Events:On("QUEST_LOG_UPDATE", function()
  for _, entry in ipairs(api.QuestLogEntries()) do
    if (failed[entry.id] or false) ~= entry.failed then
      failed[entry.id] = entry.failed or nil
      Route.guideKey = nil
    end
  end
end)
ns.Events:On("QUEST_REMOVED", function(questId) Route:Removed(questId) end)
ns.Events:On("PLAYER_LEVEL_UP", function(level)
  levelUp = tonumber(level)
  schedule()
end)

function Route:Loading()
  return (ns.RouteData ~= nil and ns.RouteData:Loading()) or (self.current == nil and ns.ThreatHolds ~= nil and ns.ThreatHolds.warming == true)
end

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
ns.Features:OnChange("routeGroupQuests", redraw)
ns.Features:OnChange("routeGrindFill", redraw)
for _, event in ipairs({ "SPELLS_CHANGED", "LEARNED_SPELL_IN_SKILL_LINE", "PLAYER_MONEY" }) do
  ns.Events:On(event, function()
    priorities = nil
    schedule()
  end)
end
if ns.RouteData then ns.RouteData:OnLoaded(redraw) end
-- D47 sightings (read only): nameplates, the mouseover, the target, and conversations with quest givers.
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
    schedule()
  end)
end

ns.Facade:Register("Route", Route)
ns.Boot:Step("Features\\Route\\Service.lua")
