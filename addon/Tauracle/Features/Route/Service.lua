local _, ns = ...

local api, Route, State, Trips, Stops = ns.ClientApi, ns.Facade.Route, ns.RouteState, ns.RouteTrips, ns.RouteStops
local state, ask, questInfo, questName, questing = State.Player, State.Ask, State.QuestInfo, State.QuestName, State.Questing
local marks, redPassed, logUnread, abandoned = State.Marks, State.RedPassed, State.LogUnread, State.Abandoned
local turnedIn, failed, setLoggingIn, setLevelUp = State.TurnedIn, State.Failed, State.SetLoggingIn, State.SetLevelUp
local zoneOf, world, playerPoint, secondsFrom = Trips.ZoneOf, Trips.World, Trips.PlayerPoint, Trips.SecondsFrom
local grindCamp, weighing, sideWorth = Stops.GrindCamp, Stops.Weighing, Stops.SideWorth
local stepSpot, absence = ns.RouteAim.StepSpot, ns.RouteAim.Absence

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

--- The saved mark of a route variant ({ id, from?, undo? }), or nil before the route has saved one.
function Route:Mark(variant)
  local m = marks()[variant or "standard"]
  return type(m) == "table" and m or nil
end

local function guideLabel(steps, i)
  local step = steps and i and steps[i]
  return step and ((step.guide or "?") .. " #" .. tostring(step.index or i)) or "the start"
end

local SKIP_NAMED = 5

local function remember(current)
  local step = current and current.steps and current.steps[current.position]
  if not step or step.variant == "aggregate" or step.variant == "inserted" then return end
  local saved = marks()
  local old = type(saved[step.variant]) == "table" and saved[step.variant] or nil
  local at, shown = ns.RoutePort.MarkAt(current.steps, old, current.position, current.skipped)
  local wasLed = old and old.led == step.id
  local led = ns.RoutePort.FlightOnly(step, Route:Context(), state) and (wasLed or state:MapId()) and step.id or nil
  if not at then
    old.led = led
    return
  end
  local mark = { id = current.steps[at].id, shown = shown, led = led }
  if old and old.id == mark.id then
    old.shown, old.led = shown, led
    return
  end
  local known = old and old.id and ns.RoutePort.Find(current.steps, old.id)
  local why = not old and "migrated" or (known and "passed" or "resumed")
  mark.from, mark.undo = known and old.id or nil, old and old.undo or nil
  saved[step.variant] = mark
  local red = redPassed()
  for q, reason in pairs(ns.RoutePort.Passed(current.steps, current.start, at, Route:Context(), state)) do red[q] = red[q] or reason end
  ns.Journal:Append("route-mark", step.id, { from = old and old.id or nil, to = mark.id, why = why,
    level = state:Level() })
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

function Route:Point(step)
  local point = ns.RoutePort.MapPoint(step.point, api.MapPosFromWorld)
  local camp = not point and grindCamp(step)
  return point or (camp and camp.point) or nil
end

--- The stop at the trainer the player chose in the Training tab (Route:Train), kept in the character's saved state
--- (TauracleCharacter.chosenStop) so it lasts through a /reload and a relog; nil when none.

--- place. The arrow aims at Route:Aim's point when there is one, else the guide's.
function Route:Guide(step)
  local aim = self:Aim(step)
  local point = (aim and world(aim.point) and aim.point) or self:Point(step) or (aim and aim.point)
  if aim and point ~= aim.point then aim = nil end
  local spot = stepSpot(step)
  local guide = ns.RouteGuide
  if not guide then return point and { kind = "step", arrow = point, key = "step" } or nil end
  self.flightChoice = nil
  local planned, seconds
  if step.trip ~= "hearth" then planned, seconds = self:Flight(step, point) end
  if step.trip ~= "hearth" and not (planned and step.trip == "fly") then planned = self:Voyage(point, seconds) or planned end
  if planned then self:WalkFirst(planned) end
  planned = planned or self:Plan(point, spot)
  local crossing = planned and (planned.kind == "crossing" or planned.kind == "dock")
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
    input.healers = ask("TravelSource", "SpiritHealers", pinst)
  end
  input.deathskip = current ~= nil and deathskip(current, self:Context())
  return ns.RouteGuide.Death(input)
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
      local quests = ns.Facade.Quests
      if quests and quests.Xp then
        local _, needed = api.PlayerXP()
        look.xp = function(q) return quests:Xp(q, ctx.level) end
        look.least = (ns.QuestRules and ns.QuestRules.LOW_SHARE or 0) * (needed or 0)
        look.seconds = secondsFrom(playerPoint())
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
  questing().aside = #plan.aside > 0 and plan.aside or nil
  if #plan.aside > 0 then
    ns.Journal:Append("route-aside", table.concat(plan.aside, ","), { at = plan.steps[plan.from] and plan.steps[plan.from].id,
      trigger = trigger, level = state:Level() })
  end
  self:Redraw()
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
  self:Redraw()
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
  if target and plan.kind ~= "step" then
    local a = target
    target = { uiMapId = a.uiMapId, instance = a.instance, x = a.x, y = a.y, area = a.area, trail = a.trail, sight = a.sight,
      leg = { kind = plan.kind, name = plan.into } }
  end
  local near = self.nearby
  if target and near and near.point and self.nearbyAimed == near.id and not plan.death then
    target = { uiMapId = near.point.uiMapId, x = near.point.x, y = near.point.y, leg = { kind = "fp", name = "Flight path: " .. near.name } }
  end
  ns.Arrow:SetTarget(target)
  local path = plan and plan.path or nil
  if path ~= self.path then
    self.path = path
    ns.CombatQueue:Run(function() ns.MapPins:SetLines("route-path", Route.path or {}) end)
  end
end

function Route:Follow()
  local current = self.current
  if not current then return end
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

function Route:Redraw()
  self.lastId = false
  return self:Refresh()
end

Route.Schedule = api.Coalesced(0.2, function() Route:Refresh() end)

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
  setLoggingIn(true)
  api.After(Route.LOGIN_SECONDS, function()
    setLoggingIn(false)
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
  setLevelUp(tonumber(level))
  schedule()
end)

function Route:Loading()
  return (ns.RouteData ~= nil and ns.RouteData:Loading()) or (self.current == nil and ns.ThreatHolds ~= nil and ns.ThreatHolds.warming == true)
end

local function redraw() Route:Redraw() end
for _, option in ipairs({ "routeLine", "routeArrow", "deathArrow", "trainingStops", "classQuests", "routeTurnIns", "routeGroupQuests",
  "routeGrindFill", "routeFlightPaths" }) do
  ns.Features:OnChange(option, redraw)
end
if ns.RouteData then ns.RouteData:OnLoaded(redraw) end

ns.Boot:Step("Features\\Route\\Service.lua")
