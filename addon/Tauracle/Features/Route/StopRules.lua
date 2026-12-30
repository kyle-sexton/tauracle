local _, ns = ...

local Port = ns.RoutePort

local KEY_DETOUR, MINOR_DETOUR = 800, 200
local KEY_QUEST_DETOUR = 2 * KEY_DETOUR
local STAY = 1.5
Port.TURNIN_DETOUR = 400
Port.WORK_DETOUR = Port.TURNIN_DETOUR

local function withinKeyDetour(p, w)
  return p and w and p.inst == w.inst and math.sqrt((p.x - w.x) ^ 2 + (p.y - w.y) ^ 2) <= KEY_DETOUR
end

local function detourOf(input)
  return input.detour or (ns.RouteGuide and ns.RouteGuide.Detour) or function() return math.huge end
end

local function onTheWayText(off, zone) return (off and zone) and ("in " .. zone .. ", on your way") or "on your way" end

local function laterTail(zone, more)
  return (zone and (" (" .. zone .. ")") or "") .. (more > 0 and (" (+" .. more .. ")") or "")
end

function Port.OffMap(point, w, input)
  local map = point and point.uiMapId
  if not (input.maps and next(input.maps) and map) or input.maps[map] then return nil end
  return (withinKeyDetour(input.player, w) or withinKeyDetour(input.step, w)) and "border" or "far"
end

function Port.Sample(points, n)
  local size = #(points or {})
  if size <= n then return points or {} end
  local out = {}
  for i = 1, n do
    out[i] = points[math.floor((i - 1) * size / n) + 1]
  end
  return out
end

function Port.OnTheWay(points, ends)
  local best = math.huge
  for _, e in ipairs(ends or {}) do
    for i = 1, #points do
      local yards = ns.RouteGuide.Detour(points[i], e, points[i + 1])
      if yards < best then best = yards end
    end
  end
  return best
end

local function mapPoint(p) return p and { uiMapId = p.uiMapId, zx = p.x, zy = p.y } or nil end

local function inserted(id, label, text, reason, point, elements)
  return {
    id = id,
    guide = "Tauracle",
    index = 0,
    variant = "inserted",
    label = label,
    elements = elements or {},
    guards = {},
    warnings = {},
    text = text,
    reason = reason,
    point = mapPoint(point),
  }
end
Port.Inserted = inserted

local function trip(t, hearth)
  local place = hearth and hearth.ready and hearth.place
  if place and (place == t.town or (t.places or {})[place]) then return "hearth" end
  if t.flight then return "fly" end
  return nil
end

local function nearestTrainer(trainers, player, step, detour)
  local nearest, yards
  for _, t in ipairs(trainers or {}) do
    local d = detour(player, t.world, step)
    local better = not nearest
      or (t.here and not nearest.here)
      or ((t.here == true) == (nearest.here == true) and (d < yards or (d == yards and t.id < nearest.id)))
    if better then
      nearest, yards = t, d
    end
  end
  return nearest, yards
end

local function tripCost(t, how, input, detour, dt)
  if how == "fly" and t.landing and t.world and t.landing.inst == t.world.inst then
    return detour(input.player, t.landing, input.step) + detour(t.landing, t.world)
  end
  return dt
end

local function beatsQuick(h, how, ct, cost, t, quick)
  if not quick then return true end
  if h == "hearth" and how ~= "hearth" then return true end
  return h == how and (ct < cost or (ct == cost and t.id < quick.id))
end

local function reach(places, input, detour, limit, key, kind, shown)
  local nearest, yards = nearestTrainer(places, input.player, input.step, detour)
  local kept = nearest and shown ~= nil and shown == kind .. nearest.id
  if nearest and (nearest.here or yards <= limit * (kept and STAY or 1)) then
    return nearest, yards, nil, nearest, yards
  end
  if not key then return nil, nil, nil, nearest, yards end
  local quick, how, d, cost
  for _, t in ipairs(places or {}) do
    local h = trip(t, input.hearth)
    if h then
      local dt = detour(input.player, t.world, input.step)
      local ct = tripCost(t, h, input, detour, dt)
      if beatsQuick(h, how, ct, cost, t, quick) then
        quick, how, d, cost = t, h, dt, ct
      end
    end
  end
  return quick, d, how, nearest, yards
end

local function travel(s, t, how, hearth)
  s.fly, s.trip = { to = t.flight, town = t.town }, how
  if how == "hearth" then s.travel = "Use your hearthstone: it is bound in " .. hearth.place end
  if how == "fly" then s.travel = "Fly to " .. t.town .. " from a flight master (you know its flight path)" end
  return s
end

local function trainStop(kind, t, reason, text, how, hearth)
  return travel(inserted(kind .. t.id, "Train", text or ("Train at " .. t.name), reason, t.point), t, how, hearth)
end

function Port.TrainerStop(input, name)
  local detour = detourOf(input)
  local t = nearestTrainer(input.trainers, input.player, input.step, detour)
  if not t then return nil end
  local how = not t.here and trip(t, input.hearth) or nil
  local text = how and string.format("Train %s: %s to %s", name, how, t.town)
  return trainStop(
    "tauracle:chosen-train:",
    t,
    "Train: " .. name .. " (you chose it in the Training tab)",
    text,
    how,
    input.hearth
  )
end

Port.GOALS = {
  fast = { weigh = true, risky = true, holdShare = 1.5, keepAll = false },
  safe = { weigh = true, risky = false, holdShare = 1, keepAll = false },
  complete = { weigh = false, risky = false, holdShare = 1, keepAll = true },
}

function Port.Goal(goal) return Port.GOALS[goal] or Port.GOALS.fast end

function Port.Worth(w, bar, goal)
  local rule = Port.Goal(goal)
  if w.risky and not rule.risky then return false end
  if not rule.weigh or bar == nil then return true end
  return (w.perMinute or 0) > bar
end

local function offerTraining(input, detour, offer)
  local training = input.training
  if not (input.stops and training) then return nil end
  local function stop(t, d, tier, reason, how)
    offer(tier, d, "train:" .. t.id, function()
      local text = how and string.format("Train %s: %s to %s", table.concat(training.keyNames, ", "), how, t.town)
      return trainStop("tauracle:train:", t, reason, text, how, input.hearth)
    end)
  end
  local minorText = table.concat(training.minorNames, ", ")
  if #training.key > 0 then
    local keyText = table.concat(training.keyNames, ", ")
    local reason = training.keyCost .. ": " .. keyText .. " (key for your plan)"
    if training.minorAffordable and #training.minorNames > 0 then
      reason = training.allCost .. ": " .. keyText .. " (key for your plan), also " .. minorText
    end
    local t, d, how, nearest, yards =
      reach(input.trainers, input, detour, KEY_DETOUR, true, "tauracle:train:", input.shown)
    local tier = training.waited > 1 and 1 or 2
    if not training.affordable then
      return string.format("Train %s once you have %s (need %s more)", keyText, training.priceText, training.needText)
    elseif t then
      stop(t, d, tier, reason, how)
    elseif nearest and tier == 1 then
      stop(nearest, yards, 1, reason)
    end
  elseif #training.minor > 0 and training.minorAffordable then
    local t, d = reach(input.trainers, input, detour, MINOR_DETOUR, false, "tauracle:train:", input.shown)
    if t then stop(t, d, 3, training.minorCost .. ": " .. minorText) end
  end
  return nil
end

local function isNamedQuest(q, namedMap)
  if not namedMap then return false end
  for _, id in ipairs(q.chain or { q.questId }) do
    if namedMap[id] == true then return true end
  end
  return false
end

local function beatsLaterClass(q, away, later)
  local key = q.key == true
  if not later or (key and not later.key) then return true end
  return key == later.key and (away < later.yards or (away == later.yards and q.questId < later.questId))
end

local function reachClassQuest(q, at, mode, input, detour)
  if mode == "now" then
    local yards = detour(input.player, q.world, input.step)
    return at, yards, yards > KEY_DETOUR and trip(at, input.hearth) or nil, nil
  end
  local t, yards, how, _, away =
    reach({ at }, input, detour, q.key and KEY_QUEST_DETOUR or KEY_DETOUR, q.key, "tauracle:classquest:", input.shown)
  return t, yards, how, away
end

local function offerClassQuests(input, detour, offer)
  local mode = input.classQuests
  if mode ~= "now" and mode ~= "way" then return nil end
  local later, waiting = nil, 0
  for _, q in ipairs(input.quests or {}) do
    if not isNamedQuest(q, input.named) then
      local at =
        { id = q.questId, world = q.world, town = q.town, places = q.places, flight = q.flight, landing = q.landing }
      local t, yards, how, away = reachClassQuest(q, at, mode, input, detour)
      if t then
        offer((q.key or mode == "now") and 1 or 3, yards, "quest:" .. q.questId, function()
          local element = { kind = q.kind, questId = q.questId, text = q.questName }
          local s = inserted(
            "tauracle:classquest:" .. q.questId,
            "Class quest",
            nil,
            "Class quest: " .. q.name .. (q.key and " (key for your plan)" or ""),
            q.point,
            { element }
          )
          return how and travel(s, at, how, input.hearth) or s
        end)
      else
        waiting = waiting + 1
        if beatsLaterClass(q, away, later) then
          later = {
            questId = q.questId,
            key = q.key == true,
            yards = away,
            questName = q.questName,
            zone = q.town,
            point = q.point,
          }
        end
      end
    end
  end
  if later then
    later.more = waiting - 1
    later.text = Port.Later(later)
  end
  return later
end

local RED_WHY = {
  waits = "passed while another quest came first",
  held = "passed when it was too dangerous",
  failed = "you failed it",
}

local function offerRedQuests(input, detour, offer, later)
  local redLater, redWaiting = nil, 0
  for _, r in ipairs(input.red or {}) do
    local yards = detour(input.player, r.world, input.step)
    local off = Port.OffMap(r.point, r.world, input)
    if yards <= Port.WORK_DETOUR and off ~= "far" then
      offer(3, yards, "red:" .. r.questId, function()
        local where = onTheWayText(off, r.zone)
        local why = RED_WHY[r.why] or "passed when it was too high"
        return inserted(
          "tauracle:red:" .. r.questId,
          "On the way",
          nil,
          "Pick up " .. r.questName .. " (" .. why .. "; " .. where .. ")",
          r.point,
          { { kind = "accept", questId = r.questId } }
        )
      end)
    else
      redWaiting = redWaiting + 1
      if not redLater or yards < redLater.yards or (yards == redLater.yards and r.questId < redLater.questId) then
        redLater =
          { questId = r.questId, key = false, yards = yards, questName = r.questName, zone = r.zone, point = r.point }
      end
    end
  end
  if not later and redLater then
    later, redLater.more, redLater.title = redLater, redWaiting - 1, "Quest, later"
    later.text = "Later: pick up " .. later.questName .. laterTail(later.zone, later.more)
  end
  return later
end

local function makeTurnInStep(t, input)
  local near = withinKeyDetour(input.player, t.world)
  local by = t.by and not string.find(t.questName, t.by, 1, true) and (" to " .. t.by) or ""
  local what = (t.by or t.zone) and ("Turn in " .. t.questName .. by .. (t.zone and (" in " .. t.zone) or ""))
    or ("Turn in: " .. t.questName)
  return inserted(
    "tauracle:turnin:" .. t.questId,
    "Turn in",
    nil,
    what .. (near and " (on the way)" or " (near your next step)"),
    t.point,
    { { kind = "turnin", questId = t.questId } }
  )
end

local function offerTurnIns(input, detour, offer)
  local named = input.named or {}
  for _, t in ipairs(input.turnIns and input.turnins or {}) do
    local yards = detour(input.player, t.world, input.step)
    if not named[t.questId] and yards <= Port.TURNIN_DETOUR and Port.OffMap(t.point, t.world, input) ~= "far" then
      offer(3, yards, "turnin:" .. t.questId, function() return makeTurnInStep(t, input) end)
    end
  end
end

local function makeWorkStep(w, off)
  local what = (w.talk and w.place) and ("Talk to " .. w.place .. ": " .. w.questName)
    or ("Finish " .. w.questName .. (w.place and (": " .. w.place) or ""))
  local where = onTheWayText(off, w.zone)
  local s = inserted(
    "tauracle:work:" .. w.questId,
    w.talk and "Talk" or "On the way",
    nil,
    what .. (w.why == "off-route" and (" (not on the route; " .. where .. ")") or (" (" .. where .. ")")),
    w.point,
    { { kind = "complete", questId = w.questId } }
  )
  s.why = w.why
  return s
end

local function offerWork(input, detour, offer)
  for _, w in ipairs(input.work or {}) do
    local yards = detour(input.player, w.world, input.step)
    local off = Port.OffMap(w.point, w.world, input)
    if yards <= Port.WORK_DETOUR and off ~= "far" and Port.Worth(w, w.bar or input.bar, input.goal) then
      offer(3, yards, "work:" .. w.questId, function() return makeWorkStep(w, off) end)
    end
  end
end

local function offerFlightPaths(input, detour, offer)
  for _, f in ipairs(input.flightPaths and input.unlearned or {}) do
    local yards = detour(input.player, f.world, input.step)
    local learn = input.learn == f.id
    local far = not learn and yards <= Port.TURNIN_DETOUR and Port.FarFlight(f, input)
    if far and input.farFlights then
      input.farFlights[#input.farFlights + 1] = { id = f.id, name = f.name, why = far }
    end
    if learn or (yards <= Port.TURNIN_DETOUR and not far) then
      offer(
        3,
        yards,
        "fp:" .. f.id,
        function()
          return inserted(
            "tauracle:fp:" .. f.id,
            "Flight path",
            nil,
            Port.FlightPathText(f.town, f.name),
            f.point,
            { { kind = "fp", location = f.location } }
          )
        end
      )
    end
  end
end

function Port.Priority(input)
  local detour = detourOf(input)
  local best
  local function offer(tier, yards, id, make)
    if
      not best
      or tier < best.tier
      or (tier == best.tier and (yards < best.yards or (yards == best.yards and id < best.id)))
    then
      best = { tier = tier, yards = yards, id = id, make = make }
    end
  end
  local note = offerTraining(input, detour, offer)
  local later = offerClassQuests(input, detour, offer)
  later = offerRedQuests(input, detour, offer, later)
  offerTurnIns(input, detour, offer)
  offerWork(input, detour, offer)
  offerFlightPaths(input, detour, offer)
  return best and best.make() or nil, note, later
end

function Port.FlightPathText(town, master)
  local place = string.gsub(town or "?", "^[Tt][Hh][Ee]%s+", "")
  return string.format("Get the %s flight path (%s)", place, master or "?")
end

function Port.FarFlight(f, input)
  local map = f.point and f.point.uiMapId
  if input.maps and next(input.maps) and map and not input.maps[map] then return "map" end
  local level = input.mapLevel and map and input.mapLevel(map)
  if level and input.level and level > input.level + Port.REALIGN_RED then return "level" end
  return nil
end

Port.ABSENT_YARDS, Port.ABSENT_SECONDS = 40, 15

local function bit(value, mask) return value ~= nil and math.floor(value / mask) % 2 == 1 end

local ABSENT_WORDS = {
  { "escort", "escort" },
  { "another player", "event" },
  { "event", "event" },
  { "respawn", "respawn" },
  { "patrol", "patrol" },
}

function Port.MayBeAbsent(step, element, info, npc)
  if element.kind ~= "accept" and element.kind ~= "turnin" then return nil end
  if info and bit(info.flags, 2) and bit(info.special, 2) then return "escort" end
  local text = string.lower(step.text or "")
  for _, w in ipairs(ABSENT_WORDS) do
    if string.find(text, w[1], 1, true) then return w[2] end
  end
  if npc and npc.paths then return "patrol" end
  if npc and (npc.rank == 2 or npc.rank == 4) then return "rare" end
  return nil
end

function Port.Absent(watch, now)
  local seen = watch.seen or -math.huge
  if watch.taken and seen <= watch.taken then return "taken" end
  if watch.absent and seen < watch.absent then return "unseen" end
  if watch.since and now - watch.since >= Port.ABSENT_SECONDS and seen < watch.since then return "unseen" end
  return nil
end

local ABSENT_WHY = {
  escort = "escort under way or respawning",
  event = "event under way or respawning",
  respawn = "respawning",
  patrol = "patrolling or respawning",
  rare = "a rare spawn, not up now",
}

function Port.Meanwhile(step, next, name, why, nextText, verdict)
  local reason = string.format(
    "%s %s (%s). Meanwhile: %s",
    name or "The quest giver",
    verdict == "taken" and "does not offer the quest now" or "is not here",
    ABSENT_WHY[why] or ABSENT_WHY.respawn,
    nextText or next.text or "the next step"
  )
  local s = inserted("tauracle:meanwhile:" .. tostring(next.id), "Meanwhile", next.text, reason, nil, next.elements)
  s.point, s.points, s.warnings, s.guards, s.absent =
    next.point, next.points, next.warnings or {}, next.guards or {}, step.id
  return s
end

Port.MEANWHILE_SECONDS = 90

function Port.MeanwhileStep(upcoming, look)
  for _, item in ipairs(upcoming or {}) do
    local seconds = look.seconds(item.step)
    if look.here ~= nil and look.zone(item.step) == look.here and seconds and seconds <= Port.MEANWHILE_SECONDS then
      return item
    end
  end
  return nil
end

function Port.SideStop(items)
  local near
  for _, it in ipairs(items or {}) do
    local better = not near
      or ((it.seconds ~= nil) and (near.seconds == nil or it.seconds < near.seconds))
      or (it.seconds == near.seconds and it.questId < near.questId)
    if better then near = it end
  end
  if not near then return nil end
  local what = near.kind == "turnin" and ("Turn in " .. near.questName) or ("Finish " .. near.questName)
  local s = inserted(
    "tauracle:aside:" .. near.questId,
    "On the way",
    nil,
    what .. " (in your log; the route waits for you)",
    near.point,
    { { kind = near.kind, questId = near.questId } }
  )
  s.why = "aside"
  return s
end

function Port.Later(later) return "Later: class quest " .. later.questName .. laterTail(later.zone, later.more) end

function Port.GroupLater(steps, ctx, state)
  if Port.GroupQuests(state) then return nil end
  local level = state:Level()
  local open = setmetatable({ GroupQuests = function() return true end }, { __index = state })
  local first, more, seen = nil, 0, {}
  for _, step in ipairs(steps or {}) do
    if
      step.variant == "aggregate"
      and step.ability
      and (step.first or 0) <= level
      and Port.GroupOnly(step)
      and Port.Stands(step, ctx, open)
    then
      for _, e in ipairs(step.elements) do
        if e.kind == "accept" and not seen[e.questId] and Port.Element(e, ctx, open) == "open" then
          seen[e.questId] = true
          if first then
            more = more + 1
          else
            first = { step = step, element = e }
          end
          break
        end
      end
    end
  end
  if not first then return nil end
  local name = string.gsub(first.element.text or ("quest " .. first.element.questId), " %(%d+ xp%)$", "")
  return {
    questId = first.element.questId,
    key = false,
    group = true,
    title = "Group quest, later",
    questName = name,
    point = first.step.point,
    more = more,
    text = "Later: group quest " .. name .. " (Group quests on the route is off)" .. laterTail(nil, more),
  }
end

ns.Boot:Step("Features\\Route\\StopRules.lua")
