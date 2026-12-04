-- Route slice: the next step of the leveling route (level-fast mode), shown in the route line, with the
-- step's quest pin highlighted. It advances on quest, level and zone events. Mode and safe come from the
-- character's choice (Kernel/Plan): "complete" mode turns the route off; safe follows the survival route
-- and shows its warnings. Port: RouteSource (Features/Route/Port.lua).
local _, ns = ...

local api = ns.ClientApi

local turnedIn, levelUp = {}, nil

-- QuestSource:Prerequisites per quest (false: no source knows it), kept for one set of sources: the data never changes
-- in a session, and the route asks for every accept ahead on each refresh.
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

local state = {
  -- Grey as the Quests slice judges it (Features/Quests/Rules.lua IsGrey: the game's difficulty when the client gives
  -- one, else the level rule); a quest of unknown level is never grey by level.
  Grey = function(self, q)
    local info = questInfo(q)
    local level = info and tonumber(info.level)
    if ns.QuestRules and ns.QuestRules.IsGrey then return ns.QuestRules.IsGrey(q, level, self:Level()) end
    if not level or level <= 0 then return false end
    return level < self:Level() - ((api.QuestGreenRange and api.QuestGreenRange()) or 5)
  end,
  -- The quest's level as the Quests slice knows it, for the walk's red rule (D51); nil when unknown.
  QuestLevel = function(_, q)
    local info = questInfo(q)
    local level = info and tonumber(info.level)
    return level and level > 0 and level or nil
  end,
  Abandoned = function(_, q) return abandoned()[q] ~= nil end,
  -- The experience a quest pays now (the Quests slice's Xp), for the walk's grey-section weighing; nil without it.
  Worth = function(self, q)
    local quests = ns.Facade.Quests
    return quests and quests.Xp and quests:Xp(q, self:Level()) or nil
  end,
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

--- RouteContext for the logged-in character (uiMapId: the map the player stands on, nil in an instance).
function Route:Context()
  local safe, choices = ns.Plan:Safe(), ns.RouteChoices
  return {
    class = api.PlayerClass(), race = api.PlayerRaceFile(), faction = api.PlayerFaction(), level = state:Level(),
    game = "FOREVER", gender = api.PlayerGender(), locale = api.Locale(), uiMapId = (api.PlayerMapPosition()),
    mode = ns.Plan:Mode(), safe = safe, variant = safe and "survival" or "standard",
    skipped = choices and choices:Skipped(), excluded = choices and choices:Excluded(),
  }
end

--- Sourced<RouteStep>?: the step to do now, with `waiting`: the accepts passed on the way because the player cannot take
--- them yet (RoutePort.Upcoming `passed`); nil when the route is off, no source answers, or the route ends. For the
--- player, a training stop or class quest may come first (Route:Prioritize): then `inserted` is true, `guided` holds the
--- guide's step and `position` stays the guide's.
--- Sources are asked in plan order (RestedXP, then Aggregate); the first with a guide for the level and a step
--- left wins, so the aggregate fills every level RestedXP has no guide for. `ctx` and `st` default to the player. The
--- walk starts from ctx.mark, else the character's saved mark (Route:Mark; Route:Refresh saves where it stands).
function Route:Current(ctx, st)
  ctx, st = ctx or self:Context(), st or state
  if ctx.mode == "complete" or not ns.Sources then return nil end
  if ctx.mark == nil then ctx.mark = self:Mark(ctx.variant) or {} end
  for _, answer in ipairs(ns.Sources:Answers("RouteSource", "StepsFor", ctx)) do
    if ns.RoutePort.Serves(answer.value, ctx.level) then
      local step, position, waiting, skipped = ns.RoutePort.Current(answer.value, ctx, st)
      if step then
        return self:Prioritize({ value = step, position = position, provenance = answer.provenance, steps = answer.value, waiting = waiting,
          skipped = skipped }, ctx, st)
      end
    end
  end
  return nil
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

-- TauracleCharacter.route.red: the red accepts the walk passed (D51), { [questId] = true }.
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
-- left-out steps; "resumed": the saved step is no longer in the route). The red accepts passed on the way are kept in
-- TauracleCharacter.route.red = { [questId] = true } (RoutePort.PassedRed), to come back as stops (Route:Prioritize).
local function remember(current, ctx)
  local step = current and current.steps and current.steps[current.position]
  if not step or step.variant == "aggregate" or step.variant == "inserted" then return end
  local saved = marks()
  local old = saved[step.variant]
  if type(old) == "table" and old.id == step.id then return end
  local known = type(old) == "table" and old.id and ns.RoutePort.Find(current.steps, old.id)
  local why = type(old) ~= "table" and "migrated" or (known and "passed" or "resumed")
  saved[step.variant] = { id = step.id, from = known and old.id or nil, undo = type(old) == "table" and old.undo or nil }
  for _, q in ipairs(ns.RoutePort.PassedRed(current.steps, current.skipped, ctx or Route:Context(), state)) do redPassed()[q] = true end
  ns.Journal:Append("route-mark", step.id, { from = type(old) == "table" and old.id or nil, to = step.id, why = why,
    level = state:Level() })
  -- The steps the walk left for speed on the way: how many for each reason, and the first few.
  local left = current.skipped or {}
  if #left > 0 then
    local counts, first = {}, {}
    for i, s in ipairs(left) do
      counts[s.why] = (counts[s.why] or 0) + 1
      if i <= SKIP_NAMED then first[#first + 1] = s.id .. "=" .. s.why end
    end
    ns.Journal:Append("route-skip", step.id, { grey = counts.grey, red = counts.red, abandoned = counts.abandoned, section = counts.section,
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

function Route:Point(step) return (ns.RoutePort.MapPoint(step.point, api.MapPosFromWorld)) end

-- The learned spot (Features/Quests/Spots.lua) of the first open objective a step's complete elements name.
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

local function zoneOf(uiMapId) return uiMapId and (api.MapZone(uiMapId) or uiMapId) end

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
  return { x = px, y = py, inst = pinst, zone = zoneOf(api.PlayerMapId()), sub = api.SubZoneText() }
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
  return travel
end

-- Training stops and class quests (RoutePort.Priority, the trainingStops switch and the classQuests choice). The class trainers
-- friendly to the player: QuestieDB NPCs with the trainer flag whose title is "<Class> Trainer", read once.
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

-- { [area name] = true } for the areas the zone table (ns.AreaToUiMap) puts on a map, so a hearth bound at "Nighthaven"
-- counts as bound in Moonglade; built once per map.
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
questInfo = function(q)
  if quests[q] == nil then
    local answer = ns.Sources and ns.Sources:Ask("QuestSource", "Quest", q)
    quests[q] = answer and answer.value or false
  end
  return quests[q] or nil
end

-- The quest of a class quest's chain the player can act on now, following what each one waits on back to the first:
-- { questId, kind, chain }; nil when the chain is closed, done, or its first quest is above the player's level.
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

-- { [questId] = true } for the quests the guide's steps from `position` on name (a lookup over an index built once
-- per route).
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

-- Training:Priorities for a level, kept for the second it was read in (the route asks on every refresh and helper),
-- dropped when spells or money change.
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
-- only: Flights:Serving). Returns town, places, flight.
local function tripTo(point, w, player)
  if not point then return nil, nil, nil end
  local town = api.MapName(point.uiMapId)
  local flies = ns.Flights and town and w and player and w.inst == player.inst
  return town, placesOn(point.uiMapId), flies and ns.Flights:Serving(w, town) or nil
end

-- The class trainers as RoutePort.Priority reads them: { id, name, point, world, town, here (on map `uiMapId`), places,
-- flight }.
local function trainerInputs(uiMapId, player)
  local out = {}
  for _, t in ipairs(classTrainers()) do
    local w = world(t.point)
    local town, places, flight = tripTo(t.point, w, player)
    out[#out + 1] = { id = t.id, name = t.name, point = t.point, world = w, town = town, here = t.point.uiMapId == uiMapId,
      places = places, flight = flight }
  end
  return out
end

local function playerPoint()
  local px, py, pinst = api.PlayerWorldPosition()
  return px and { x = px, y = py, inst = pinst } or nil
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

-- D51: the red accepts passed earlier that the player can take now (RoutePort.RedBack), as RoutePort.Priority's
-- input.red, with where each starts; a quest done or taken since is let go.
redBack = function(player)
  local passed = redPassed()
  for q in pairs(passed) do
    if state:Done(q) or state:InLog(q) then passed[q] = nil end
  end
  local out = {}
  for _, q in ipairs(ns.RoutePort.RedBack(passed, state)) do
    local info = questInfo(q)
    local point = info and info.starts and info.starts[1]
    local w = world(point)
    out[#out + 1] = { questId = q, questName = (info and info.name) or questName(q), point = point, world = w, zone = (tripTo(point, w, player)) }
  end
  return out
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
    local after = ns.RoutePort.Upcoming(current.steps, ctx, st, 2)[2]
    if after then
      local meanwhile = ns.RoutePort.Meanwhile(current.value, after.step, gone.name, gone.why, self:View(after.step, ctx, st).text)
      current.guided, current.value, current.inserted = current.value, meanwhile, true
    end
  end
  local training = ns.Facade.Training
  local stops = training ~= nil and ns.Features:IsOn("trainingStops")
  -- "now" or "way" (Training/Options.lua); nil when off.
  local classQuests = training ~= nil and ns.Settings:Get("classQuests") ~= "off" and ns.Settings:Get("classQuests") or nil
  local turnIns = ns.Features:IsOn("routeTurnIns")
  local flightPaths = ns.Flights ~= nil and ns.Features:IsOn("routeFlightPaths")
  if not (stops or classQuests or turnIns or flightPaths) then return current end
  local player = playerPoint()
  local p = (stops or classQuests) and trainingPriorities(training, ctx.level) or { quests = {} }
  -- A flight path stop serves the map the player is on or the guide step's (RoutePort.FarFlight).
  local maps, at = {}, current.value.point
  if ctx.uiMapId then maps[ctx.uiMapId] = true end
  if at and at.uiMapId then maps[at.uiMapId] = true end
  local input = { stops = stops, classQuests = classQuests, turnIns = turnIns, training = p, player = player,
    step = world(self:Point(current.value)), named = namedFrom(current.steps, current.position), trainers = {}, quests = {},
    turnins = turnIns and finished(player, ctx.skipped) or {}, work = turnIns and openWork(player, current, ctx) or {},
    red = turnIns and redBack(player) or {},
    flightPaths = flightPaths,
    unlearned = flightPaths and ns.Flights:Unlearned(fpAhead(current.steps, current.position)) or {},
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
      local town, places, flight = tripTo(point, w, player)
      input.quests[#input.quests + 1] = { spellId = q.spellId, name = q.name, key = q.key, waited = q.waited, questId = head.questId,
        kind = head.kind, chain = head.chain, questName = questName(head.questId), point = point, world = w, town = town,
        places = places, flight = flight }
    end
  end
  local step, note, later = ns.RoutePort.Priority(input)
  current.note, current.later = note, later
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
  return current
end

local function place(point, name, item) return { point = point, world = world(point), name = name, item = item } end

-- The places of some NPCs: each one's spawns, or for one that patrols its path's points, with the first patrol's path
-- and the points of each of its lines in walking order. Returns places, path?, lines?.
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

-- The places of the NPC a step's accept or turn-in names (QuestieDB startedBy / finishedBy): the one the step's target
-- names when it is among them, else all (walks). Returns places, path?, lines?.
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

-- The spawns of a complete element's objectives the quest log does not show finished (QuestieDB objectives, in the
-- game's order, and extra objectives by their index), added to `places` once per objective (`seen`) and counted in
-- `need.count`. A collect objective whose item only objects hold, or one NPC drops (QuestRules.ItemSource), gives
-- those objects' or that NPC's spawns by their name, for the item; that NPC is `need.npc`.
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

-- D47 sightings by NPC id: { at, via } for the last time a nameplate, the mouseover, the target or a conversation
-- showed each NPC. Read only (Core/ClientApi/Frames.lua UnitNpcId, NameplateNpcIds; Quests.lua TalkingNpcId).
Route.sightings = {}
local function sighted(npcId, via)
  if npcId then Route.sightings[npcId] = { at = api.Now(), via = via } end
end
-- Route.watch: the watch over the shown step's giver, { stepId, questId, npcIds, name, why, since?, seen?, via?, taken?,
-- absent? }.

-- Says once per character what friendly nameplates are for and where to turn them on (D50); never sets the option.
local function nameplateHint()
  local c = ns.Plan:Character()
  if c.nameplateHint or not api.GetCVar then return end
  local on = api.GetCVar("nameplateShowFriends")
  if on == nil or on == "1" then return end
  c.nameplateHint = api.Now()
  ns.Notices:Say("Tauracle: turn on friendly nameplates so the route sees quest givers who walk off or respawn"
    .. " (Options > Interface > Names > Friendly Nameplates, or the game's equivalent).")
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

-- Points per quest weighed for the on-the-way objective stops. Basis: the Quests triage's POINTS (Features/Quests/Service.lua).
local WORK_POINTS = 60
local elsewhere = {}

--- D46 and finding 6: each quest in the log not finished, not set aside ("<questId>:o") and not worked by the step shown,
--- with the place nearest the player of an objective the log does not show finished (QuestieDB), else of a guide step
--- anywhere in the route data that completes it (a talk objective: "Speak with someone in Ratchet"):
--- { questId, questName, world, point, place?, talk?, why = "nearby" (the chain names it) | "off-route" (it never does) }.
openWork = function(player, current, ctx)
  local out = {}
  if not (player and ns.Facade.Quests) then return out end
  local here = {}
  for _, e in ipairs(current.value.elements or {}) do if e.questId then here[e.questId] = true end end
  local named = namedFrom(current.steps, 1)
  for _, id in ipairs(api.QuestLogIds()) do
    if not here[id] and not api.IsQuestComplete(id) and not (ctx.skipped and ctx.skipped[id .. ":o"]) then
      local info = questInfo(id)
      local log = api.QuestObjectives(id)
      local best, bestYards, talk = nil, math.huge, false
      local function consider(point, name)
        local w = world(point)
        if w and w.inst == player.inst then
          local d = (w.x - player.x) ^ 2 + (w.y - player.y) ^ 2
          if d < bestYards then best, bestYards = { point = point, world = w, name = name }, d end
        end
      end
      local count = 0
      for i, o in ipairs(info and info.objectives or {}) do
        if not (log[i] and log[i].finished) then
          for _, p in ipairs(o.points or {}) do
            count = count + 1
            if count > WORK_POINTS then break end
            consider(p, o.name)
          end
        end
      end
      if not best and ns.GeneratedRoute then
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
      if best then
        out[#out + 1] = { questId = id, questName = (info and info.name) or questName(id), world = best.world, point = best.point,
          place = best.name, talk = talk, why = named[id] and "nearby" or "off-route" }
      end
    end
  end
  return out
end

-- The loop index per step id while the arrow walks a step's guide waypoints, and the place on a patrol path while it
-- follows one (Guide.Patrol's trail).
local loopAt, trailAt = {}, {}

-- Where the combat setup put the TAUR_Target macro ("Main bar 4"), or nil when it is on none of its slots.
local function targetMacroSlot()
  local setup = ns.Facade.CombatSetup
  if not (setup and setup.SLOTS and setup.SlotLabel and api.MacroSlot) then return nil end
  if not (ns.Settings:Option("targetMacro") and ns.Features:IsOn("targetMacro")) then return nil end
  local slot = api.MacroSlot("TAUR_Target", setup.SLOTS)
  if not slot then return nil end
  return setup.SlotLabel(slot, setup.ClassPages(ns.GeneratedPlan and ns.GeneratedPlan.barRoles, api.PlayerClass()))
end

-- The step frame's texts for a patrol aim: the short one for the compact line, the full one for the hover panel.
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

--- Where the arrow aims inside a step (Features/Route/Guide.lua Guide.Aim), from the step's first open quest element:
--- an accept or turn-in aims at its NPC's QuestieDB spawn (or patrol path), a complete at the nearest spawn of an
--- objective still needed (for an item only objects hold or one NPC drops, theirs; his patrol when he is all that is left); with no QuestieDB places, the guide's waypoints in turn (looped for a complete). nil leaves
--- the guide's own point. The aim carries `path` (the patrol, for the map) and `text` for the step frame. A patrolling
--- NPC's aim follows his walk (Guide.Patrol) and says when he is in sight, with `brief` for the compact line.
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
  -- The one item still needed drops from one NPC who patrols: follow his walk, as for a talk step.
  if kind == "area" and need.count == 1 and need.npc and need.npc.paths then
    places, path, lines = walks({ need.npc })
    kind = "npc"
  end
  local input = { kind = kind, places = places, path = path ~= nil, player = origin(),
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

-- Yards a second on foot, and the straight-line yards below which a step is walked without looking for a flight.
-- Basis: judgment (run speed is 7 yd/s; under 800 yards a flight master's detour rarely pays).
Route.WALK_SPEED, Route.FLY_FROM = 7, 800

local function masterZone(m) return zoneOf(m.point and m.point.uiMapId) end

-- How Route:Flight's line orders the flight masters it weighed, best first; another continent's are left out.
local WEIGHED = { chosen = 1, slower = 2, destination = 3, route = 4, unlearned = 5, class = 6, faction = 7 }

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
--- FLY_FROM yards' walk (unless the stop is reached by flight), or no known flight path helps. Once it has weighed the
--- flight masters it leaves `flightChoice` = { step (id), masters (weighedLine) }, journaled by Route:Refresh.
function Route:Flight(step, point)
  local player, target = origin(), world(point)
  if not (player and target and ns.Flights and ns.RouteGuide and target.inst == player.inst) then return nil end
  local pinst, here = player.inst, player.zone
  local crossings, there = travelData().crossings, zoneOf(point.uiMapId)
  local function walk(from, fromZone, to, toZone) return ns.RouteGuide.WalkYards(crossings, from, fromZone, to, toZone) / Route.WALK_SPEED end
  local direct = walk(player, here, target, there)
  if direct * Route.WALK_SPEED < Route.FLY_FROM and step.trip ~= "fly" then return nil end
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
  if not m then return nil end
  local place = #m.names == 1 and string.match(m.names[1], "^%s*([^,]-)%s*,") or m.zone or "?"
  local to = dest.names[1]
  return { kind = "flight", to = to, arrow = { instance = m.world.inst, x = m.world.x, y = m.world.y },
    text = string.format("Fly to %s from %s, %s", (step.fly and step.fly.town) or string.match(to, "^%s*([^,]-)%s*,") or to, m.name, place),
    key = string.format("flight:%s:%s:%.1f:%.1f", tostring(m.id), to, m.world.x, m.world.y) }
end

--- Where the arrow points for a step and the travel leg on the way (Features/Route/Guide.lua): { kind, arrow, text?,
--- key, aim? = Route:Aim's text, aimBrief? (its short form for the compact line), path? }, or nil when the step has no
--- place. The arrow aims at Route:Aim's point when there is one, else the guide's.
function Route:Guide(step)
  local aim = self:Aim(step)
  local point, spot = aim and aim.point or self:Point(step), stepSpot(step)
  local guide = ns.RouteGuide
  if not guide then return point and { kind = "step", arrow = point, key = "step" } or nil end
  self.flightChoice = nil
  -- A stop reached by hearth keeps the hearth (RoutePort.Priority puts it before a flight).
  local planned = (step.trip ~= "hearth" and self:Flight(step, point)) or self:Plan(point, spot)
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
      -- An area or a patrol marks the arrow, so it says "in area", "in sight" or keeps the distance rather than "here".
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

-- Guide.Plan for a step point and learned spot, with the player's place and the travel data.
function Route:Plan(point, spot)
  local guide = ns.RouteGuide
  local input = { step = point, spot = spot, target = world(point) or spot, zoneName = api.MapName }
  local from = origin()
  if from then
    input.player = { x = from.x, y = from.y, inst = from.inst }
    local data = travelData()
    input.ports, input.crossings = data.ports, data.crossings
    input.zone, input.sub = from.zone, from.sub
    input.targetZone = point and zoneOf(point.uiMapId)
    if spot and spot.sub then input.entrance = ns.QuestSpots:Entrance(spot.sub, spot) end
  end
  return guide.Plan(input)
end

-- Whether a step the automations act on now asks the player to die and come back at a spirit healer.
local function deathskip(current, ctx)
  for _, item in ipairs(ns.RoutePort.Window(current.steps, ctx, state)) do
    for _, e in ipairs(item.step.elements) do
      if e.kind == "deathskip" and ns.RouteFilter.Applies(e.filter, ctx) then return true end
    end
  end
  return false
end

--- Where the arrow points while the player is a ghost (Features/Route/Guide.lua Guide.Death), nil while alive or with the
--- deathArrow switch off. `current` is the route's current step, when there is one.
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

--- The mobs a step asks the player to kill: { { name, points } } for each QuestieDB kill objective (creature or kill
--- credit), and each mob that drops a loot objective's item (an item from objects only asks for no kill), of the
--- step's open complete elements that the quest log does not show finished; {} for none.
function Route:Kills(step, ctx)
  ctx = ctx or self:Context()
  local out, seen = {}, {}
  for _, e in ipairs(step.elements) do
    local info = e.kind == "complete" and e.questId and ns.RoutePort.Element(e, ctx, state) == "open" and questInfo(e.questId)
    if info then
      local log = api.QuestObjectives(e.questId)
      for i, o in ipairs(info.objectives or {}) do
        local key = e.questId .. ":" .. i
        if not seen[key] and (not e.objective or e.objective == i) and not (log[i] and log[i].finished) then
          seen[key] = true
          if o.kind == "creature" or o.kind == "killcredit" then
            out[#out + 1] = { name = o.name, points = o.points or {} }
          elseif o.kind == "item" then
            for _, mob in ipairs(o.mobs or {}) do out[#out + 1] = { name = mob.name or o.name, points = mob.points or {} } end
          end
        end
      end
    end
  end
  return out
end

-- Mobs this many levels above the player count as a danger near a step.
local DANGER_LEVELS = 3

-- The step's warnings for this character (one with a filter only where it applies) and the dangers near the step.
local function careful(step, ctx)
  local level, lines = ctx.level, {}
  for _, warning in ipairs(step.warnings) do
    if type(warning) == "string" then
      lines[#lines + 1] = warning
    elseif ns.RouteFilter.Applies(warning.filter, ctx) then
      lines[#lines + 1] = warning.text
    end
  end
  for _, d in ipairs(step.dangers or {}) do
    if d.elite or (d.level or 0) >= level + DANGER_LEVELS then
      lines[#lines + 1] = string.format("%s (level %s%s) nearby", d.name or "?", tostring(d.level or "?"), d.elite and " elite" or "")
    end
  end
  return #lines > 0 and lines or nil
end

-- An open quest element's text with the experience the quest gives at the player's level (the aggregate route's
-- text carries the base experience, which this replaces).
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
  local function other(of, id) return ns.RoutePort.Before(questName(of), questName(id)) end
  if wait.took then return name .. " is closed: you took " .. other(q, wait.took) end
  if st:InLog(wait.needs) then return name .. " opens after you turn in " .. other(q, wait.needs) end
  local deeper = st:Waits(wait.needs)
  if deeper and deeper.needs and st:InLog(deeper.needs) then
    return name .. " needs " .. other(q, wait.needs) .. " first, which opens after you turn in " .. other(wait.needs, deeper.needs)
  end
  return name .. " needs " .. other(q, wait.needs) .. " first"
end

--- What the route line shows for a step: its text with the open quest texts (and the experience each gives), why
--- its accepts and the `waiting` ones passed on the way (Route:Current) cannot be taken yet, where it is, the step's
--- warnings and the dangerous mobs near it. An inserted step (Route:Prioritize) adds its `reason` (also `view.reason`);
--- `note` (Route:Current's) is added last. `ctx` and `st` default to the player.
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
      -- Each reason once: quests of one name ("Beached Sea Creature") wait on the same quest.
      local reason = not seen[element.questId] and waitText(element.questId, st)
      seen[element.questId] = true
      if reason and not seen[reason] then reasons[#reasons + 1], seen[reason] = reason, true end
    end
  end
  if #reasons > 0 then parts[#parts + 1] = table.concat(reasons, "; ") end
  if note then parts[#parts + 1] = note end
  local view = { text = #parts > 0 and table.concat(parts, " - ") or "Next route step", reason = step.reason }
  local point = self:Point(step)
  if point then
    view.where = string.format("%s %.1f, %.1f", api.MapName(point.uiMapId) or ("map " .. point.uiMapId), point.x * 100, point.y * 100)
  end
  view.careful = careful(step, ctx)
  return view
end

--- The step list: the views of the step to do now and up to `count` steps after it, for the window's Now tab, each with
--- the player's note on it (Features/Route/Choices.lua); steps set aside are left out. {} with no route step.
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

--- The next three steps as if the player were `level`, journalled as `route-preview` (steps keyed s1..s3 so
--- tools/journal.mjs prints each). Returns the steps ({ step, position }), and the context and state used.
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

--- { [questId] = true } for the quests the route will act on from the current step on (RoutePort.Ahead: a quest in the
--- log only through an open objective or turn-in), with the route's current step; nil when there is no route step.
function Route:Uses(ctx, st)
  ctx, st = ctx or self:Context(), st or state
  local current = self:Current(ctx, st)
  if not current then return nil end
  local used = ns.RoutePort.Ahead(current.steps, ctx, st, current.position)
  -- A quest in the log is never left behind: its steps behind the current one keep it on the route.
  for _, item in ipairs(ns.RoutePort.Behind(current.steps, ctx, st, current.position)) do
    for _, q in ipairs(item.quests) do used[q] = true end
  end
  return used, current
end

--- The quests in the log the route no longer uses: no step from the current one on names them (RestedXP's
--- QuestLog.lua lists these as orphans). Returns { questId }.
function Route:Orphans(ctx, st)
  local used = self:Uses(ctx, st)
  local out = {}
  for _, id in ipairs(api.QuestLogIds()) do
    if used and not used[id] then out[#out + 1] = id end
  end
  return out
end

--- The walk ahead in world points: the player, then the points of the route's next `count` steps (the inserted step
--- first when there is one); {} without a route step.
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

--- Where Realign would move the route for the player now (RoutePort.Realign over the first route source that serves the
--- level, quest levels from QuestSource and the game's green range): { variant, id, steps, position, step, from (the
--- saved mark's position, nil before one is saved), line = "Realign: move from <guide> #<n> to <guide> #<n> — <text>" },
--- or nil when no step qualifies or the route already stands there.
function Route:Realignment(ctx)
  ctx = ctx or self:Context()
  if ctx.mode == "complete" or not ns.Sources then return nil end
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
      -- D48: experience over travel, never back before the mark for less than the triage's low-xp line.
      local quests = ns.Facade.Quests
      if quests and quests.Xp then
        local _, needed = api.PlayerXP()
        local player = playerPoint()
        look.xp = function(q) return quests:Xp(q, ctx.level) end
        look.from, look.least = from, (ns.QuestRules and ns.QuestRules.LOW_SHARE or 0) * (needed or 0)
        look.seconds = function(s)
          local w = world(self:Point(s))
          if not (player and w and w.inst == player.inst) then return nil end
          return math.sqrt((w.x - player.x) ^ 2 + (w.y - player.y) ^ 2) / Route.WALK_SPEED
        end
      end
      local position, step, why = ns.RoutePort.Realign(steps, ctx, state, look)
      if not position then return nil end
      if from == position then return nil end
      return { variant = ctx.variant, id = step.id, steps = steps, position = position, step = step, from = from, why = why,
        line = string.format("Realign: move from %s to %s — %s%s", guideLabel(steps, from), guideLabel(steps, position), stepWords(step),
          why == "log" and " (a quest in your log)" or "") }
    end
  end
  return nil
end

--- Moves the route's mark to where Realign puts it (Route:Realignment), keeping the mark before it for Route:Unrealign.
--- Returns the realignment made, or nil when there is none.
function Route:Realign()
  local plan = self:Realignment()
  if not plan then return nil end
  local saved = marks()
  local old = saved[plan.variant]
  local undo = type(old) == "table" and { id = old.id, from = old.from } or { none = true }
  saved[plan.variant] = { id = plan.id, undo = undo }
  ns.Journal:Append("route-mark", plan.id, { from = undo.id, to = plan.id, why = "realign", target = plan.why, level = state:Level() })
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

--- Draws the route line (with the travel leg) and points the arrow, for the current step and its guide plan (a ghost's
--- plan points at the corpse or a spirit healer under its own switch, Route:Death).
function Route:Draw(current, plan)
  self.guideKey, self.plan = plan and plan.key or nil, plan
  local view = current and self:View(current.value, nil, nil, current.waiting, current.note) or nil
  if view and plan then view.travel, view.leg, view.aim, view.aimBrief = plan.text, plan.kind, plan.aim, plan.aimBrief end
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

--- Aims the arrow again as the player moves (Display/Arrow.lua calls it each `follow` interval): the nearest spawn
--- still needed, the next guide waypoint. Recomputes only the current step's guide plan and redraws on a change.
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
  if nearMoved or (plan and plan.key or nil) ~= self.guideKey then self:Draw(current, plan) end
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

--- Calls fn() each time the route's current step changes.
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

function Route:Refresh()
  -- On a taxi the step the player took off with stays: the player's place in the air would bring other steps near.
  -- It is kept for the character (TauracleCharacter.heldStep), so a /reload in the air keeps it too.
  local onTaxi = api.OnTaxi and api.OnTaxi()
  local character = ns.Plan:Character()
  local kept = onTaxi and type(character.heldStep) == "table" and character.heldStep.id and character.heldStep or nil
  local held = onTaxi and ns.Features:IsOn("routeLine") and (self.current or (kept and heldAs(self, kept))) or nil
  local current = held or (ns.Features:IsOn("routeLine") and self:Current()) or nil
  if current and not held then remember(current) end
  self.current = current
  character.heldStep = onTaxi and current and current.value or nil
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
    elseif nearMoved or key ~= self.guideKey then
      self:Draw(current, plan)
    end
    return current
  end
  self.lastId = id
  for _, fn in ipairs(stepListeners) do fn() end
  local highlight
  if current then
    local step, ctx = current.value, self:Context()
    -- uiMapId, x, y: the step's place (where the arrow and the pin lead); at: the player's.
    local point, pmap, px, py = self:Point(step), api.PlayerMapPosition()
    ns.Journal:Append("route-step", step.id, {
      guide = step.guide, index = step.index, variant = step.variant, level = ctx.level, quests = questIds(step),
      text = step.text, source = current.provenance.sourceId, uiMapId = point and point.uiMapId, x = point and point.x, y = point and point.y,
      at = pmap and string.format("%s:%.3f,%.3f", tostring(pmap), px or 0, py or 0) or nil,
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

-- Quest log updates come in bursts; one refresh per burst.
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
    abandoned()[questId] = api.Now()
    ns.Journal:Append("route-abandon", tostring(questId), { name = questName(questId), level = state:Level() })
    Route:Schedule()
  end)
end
ns.Events:On("QUEST_REMOVED", function(questId) Route:Removed(questId) end)
ns.Events:On("PLAYER_LEVEL_UP", function(level)
  levelUp = tonumber(level)
  schedule()
end)

--- True until the faction's route data has loaded (Features/Route/Data.lua); the route has no step meanwhile.
function Route:Loading() return ns.RouteData ~= nil and ns.RouteData:Loading() end

-- A switch, a new wizard choice (mode, safe) or the route data arriving redraws the line even when the step stays
-- the same.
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
-- A spell learned or money changing can end or open a training stop.
for _, event in ipairs({ "SPELLS_CHANGED", "LEARNED_SPELL_IN_SKILL_LINE", "PLAYER_MONEY" }) do
  ns.Events:On(event, function()
    priorities = nil
    schedule()
  end)
end
if ns.RouteData then ns.RouteData:OnLoaded(redraw) end
-- D47 sightings (read only): nameplates, the mouseover, the target, and conversations with quest givers.
ns.Events:On("NAME_PLATE_UNIT_ADDED", function(unit) sighted(unit and api.UnitNpcId(unit), "nameplate") end)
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
