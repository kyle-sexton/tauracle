local _, ns = ...

local api, Route, State, Trips, Stops = ns.ClientApi, ns.Facade.Route, ns.RouteState, ns.RouteTrips, ns.RouteStops
local state, ask, questInfo, questName, npcInfo, talkIds =
  State.Player, State.Ask, State.QuestInfo, State.QuestName, State.NpcInfo, State.TalkIds
local wants, objectiveDone, toFinish, failed = State.Wants, State.ObjectiveDone, State.ToFinish, State.Failed
local world, yardsBetween, origin = Trips.World, Trips.YardsBetween, Trips.Origin
local grindCamp, restedXp = Stops.GrindCamp, Stops.RestedXp

local function grindText(step, ctx)
  local grind = ns.RouteFill and ns.RouteFill.Grind(step, ctx, state)
  local camp = grind and grindCamp(step)
  if not grind then return nil end
  if not camp then return string.format("%d xp to go", grind.toGo) end
  local text = string.format(
    "%s (level %s) at the arrow, about %d kills",
    camp.name,
    camp.min == camp.max and camp.min or (camp.min .. "-" .. camp.max),
    ns.RouteFill.KillsLeft(grind.toGo, camp.each, restedXp())
  )
  local rares, all = {}, camp.rares or {}
  for i = 1, math.min(#all, ns.RouteFill.RARES_NAMED) do
    local r = all[i]
    rares[i] = string.format("%s (level %d %s)", r.name, r.level, r.rank == "rareelite" and "rare elite" or "rare")
  end
  if #rares > 0 then
    local more = #all - #rares
    text = text
      .. "; "
      .. table.concat(rares, ", ")
      .. (more > 0 and string.format(" and %d more rare%s", more, more == 1 and "" or "s") or "")
      .. " nearby"
  end
  return text
end

local RARE_PERCENT = 10

local function rareDrop(o)
  local best = 0
  for _, id in ipairs(o.npcs or {}) do
    best = math.max(best, ask("QuestSource", "DropRate", o.id, id) or 0)
  end
  if best <= 0 or best >= RARE_PERCENT then return nil end
  return string.format("%s drops from about 1 in %d", o.name or "It", math.floor(100 / best + 0.5))
end

local function rareText(step, ctx, st)
  for _, e in ipairs(step.elements) do
    local info = e.questId
      and (e.kind == "complete" or e.kind == "accept")
      and ns.RoutePort.Element(e, ctx, st) == "open"
      and questInfo(e.questId)
    local starts = info and e.kind == "accept" and info.startItem
    if starts and starts.id then
      local npcs = {}
      for _, f in ipairs(starts.from or {}) do
        if f.kind == "npc" then npcs[#npcs + 1] = f.id end
      end
      local text = rareDrop({ id = starts.id, name = starts.name, npcs = npcs })
      if text and api.ItemCount(starts.id) == 0 then return text end
    end
    for i, o in ipairs(info and e.kind == "complete" and info.objectives or {}) do
      local text = o.kind == "item" and wants(e, i, o) and #(o.objects or {}) == 0 and rareDrop(o)
      local log = text and st:InLog(e.questId) and api.QuestObjectives(e.questId) or {}
      if text and not objectiveDone(log, i) then return text end
    end
  end
  return nil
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
      for _, id in ipairs(talkIds(e, info)) do
        local npc = npcInfo(id)
        if npc and npc.name == t.name then
          known, needed = true, needed or dealsNow(e, ctx, st, now)
        end
      end
    end
    if known and not needed then text = withoutTalk(text, t.name) end
  end
  local parts = { text ~= "" and text or nil }
  for _, advice in ipairs(step.advice or {}) do
    local wanted = false
    for _, q in ipairs(advice.questIds) do
      wanted = wanted or (st:InLog(q) and not st:Complete(q))
    end
    if wanted then parts[#parts + 1] = advice.text end
  end
  return #parts > 0 and table.concat(parts, " ") or nil
end

local WALK_CHECKS = 10

local function dangerOnWalk(step, ctx)
  local learns = false
  for _, e in ipairs(step.elements) do
    learns = learns or (e.kind == "fp" and ns.RoutePort.Element(e, ctx, state) == "open")
  end
  if not (learns and step.points and ns.ThreatHolds) then return nil end
  local from = ns.RoutePort.MapPoint(step.point, api.MapPosFromWorld)
  for _, raw in ipairs(step.points) do
    local to = ns.RoutePort.MapPoint(raw, api.MapPosFromWorld)
    if from and to and from.uiMapId == to.uiMapId then
      for i = 0, WALK_CHECKS do
        local share = i / WALK_CHECKS
        local near, mob = ns.ThreatHolds:Nearby(
          { uiMapId = to.uiMapId, x = from.x + (to.x - from.x) * share, y = from.y + (to.y - from.y) * share },
          ctx.level,
          ctx.faction
        )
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
    local beast = #from == 1
      and from[1].kind == "npc"
      and not (item.id and api.ItemCount(item.id) > 0)
      and npcInfo(from[1].id)
    for _, p in ipairs(beast and beast.points or {}) do
      local near, mob = ns.ThreatHolds:Nearby(p, ctx.level, ctx.faction, { { npcId = from[1].id } })
      if near and mob ~= beast.name then
        return (string.gsub(near, "nearby$", "where " .. beast.name .. " roams")), mob
      end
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
  local function add(text, mob)
    if text and not string.find(table.concat(lines, "\n"), mob, 1, true) then lines[#lines + 1] = text end
  end
  if point and ns.ThreatHolds then
    add(ns.ThreatHolds:Nearby(point, ctx.level, ctx.faction, Route:Targets(step, ctx)))
  end
  add(dangerWhereItRoams(step, ctx))
  add(dangerOnWalk(step, ctx))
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
  if
    not (
      quests
      and element.questId
      and (element.kind == "accept" or element.kind == "turnin")
      and ns.Features:IsOn("questXp")
    )
  then
    return text
  end
  local xp = quests:Xp(element.questId, level)
  if xp <= 0 then return text end
  return (string.gsub(text, " %(%d+ xp%)$", "")) .. " (" .. xp .. " xp)"
end

local function waitText(q, st)
  local wait = st.Waits and st:Waits(q)
  if not wait then return nil end
  local name = questName(q)
  local function other(of, id, how) return ns.RoutePort.Before(questName(of), questName(id), how) end
  if wait.took then return name .. " is closed: you took " .. other(q, wait.took, "took") end
  if st:InLog(wait.needs) then return name .. " opens after you turn in " .. other(q, wait.needs) end
  local deeper = st:Waits(wait.needs)
  if deeper and deeper.needs and st:InLog(deeper.needs) then
    return name
      .. " needs "
      .. other(q, wait.needs)
      .. " first, which opens after you turn in "
      .. other(wait.needs, deeper.needs, "deeper")
  end
  return name .. " needs " .. other(q, wait.needs) .. " first"
end

local function failedText(step)
  for _, e in ipairs(step.elements) do
    if (e.kind == "complete" or e.kind == "turnin") and failed[e.questId] and state:InLog(e.questId) then
      local info = questInfo(e.questId)
      local giver = info and info.starters and info.starters[1] and npcInfo(info.starters[1])
      return "You failed "
        .. ((info and info.name) or questName(e.questId))
        .. ": abandon it, then take it again"
        .. (giver and giver.name and (" from " .. giver.name) or "")
    end
  end
  return nil
end

local function useText(step, ctx, st)
  local open = false
  for _, e in ipairs(step.elements) do
    open = open or (e.questId ~= nil and ns.RoutePort.Element(e, ctx, st) == "open")
  end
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
      local reason = not seen[element.questId] and waitText(element.questId, st)
      seen[element.questId] = true
      if reason and not seen[reason] then
        reasons[#reasons + 1], seen[reason] = reason, true
      end
    end
  end
  if #reasons > 0 then parts[#parts + 1] = table.concat(reasons, "; ") end
  if note then parts[#parts + 1] = note end
  local said = {}
  for i, part in ipairs(parts) do
    local within = false
    for j, other in ipairs(parts) do
      if j ~= i and (#other > #part or (other == part and j < i)) and string.find(other, part, 1, true) then
        within = true
      end
    end
    if not within then said[#said + 1] = part end
  end
  parts = said
  if #parts == 0 then
    for _, e in ipairs(step.elements) do
      local name = e.kind == "complete"
        and e.questId
        and ns.RoutePort.Element(e, ctx, st) == "open"
        and questName(e.questId)
      local finishText = name and "Finish " .. name
      if finishText and parts[#parts] ~= finishText then parts[#parts + 1] = finishText end
    end
  end
  local view = {
    text = #parts > 0 and table.concat(parts, " - ") or "Next route step",
    reason = step.reason,
    how = failedText(step) or useText(step, ctx, st) or rareText(step, ctx, st) or grindText(step, ctx),
    finish = finish,
  }
  if view.how and not string.find(view.text, view.how, 1, true) then view.text = view.how .. " - " .. view.text end
  local point = self:Point(step)
  local aim = finish and self:Aim(step, ctx)
  if point and not (aim and aim.finishing) then
    local map, at =
      api.MapName(point.uiMapId) or ("map " .. point.uiMapId), string.format("%.1f, %.1f", point.x * 100, point.y * 100)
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
    local x, y =
      api.WorldToMap(from.inst, from.x + (to.x - from.x) * at / yards, from.y + (to.y - from.y) * at / yards, uiMapId)
    for _, s in
      ipairs(
        x
            and y
            and x >= 0
            and x <= 1
            and y >= 0
            and y <= 1
            and ns.Mobs:Near(uiMapId, x, y, ROAD.near / w, ROAD.near / h)
          or {}
      )
    do
      local m = ns.Mobs:Mob(s.npcId)
      local strong = m
        and not RARE[m.rank]
        and m.maxLevel < ns.Threat.UNKNOWN_LEVEL
        and (m.minLevel >= level + ROAD.above or (m.rank ~= "normal" and m.minLevel >= level))
      if strong and m.react and m.react[faction] == "hostile" then
        local g = groups[m.name] or { mob = m, n = 0, seen = {} }
        local spot = s.x .. ":" .. s.y
        groups[m.name] = g
        if not g.seen[spot] then
          g.seen[spot], g.n = true, g.n + 1
        end
      end
    end
  end
  for _, g in pairs(groups) do
    local m = g.mob
    if
      (g.n > 1 or m.rank ~= "normal")
      and (
        not best
        or m.maxLevel > best.mob.maxLevel
        or (m.maxLevel == best.mob.maxLevel and (g.n > best.n or (g.n == best.n and m.name < best.mob.name)))
      )
    then
      best = g
    end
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
  local yards = yardsBetween(to, from)
  if yards < ROAD.from then return nil end
  local level, faction = api.PlayerLevel() or 1, api.PlayerFaction()
  local key = table.concat({
    uiMapId,
    level,
    math.floor(from.x / 100),
    math.floor(from.y / 100),
    math.floor(to.x / 100),
    math.floor(to.y / 100),
  }, ":")
  if road.key ~= key then
    local g = roadGroups(from, to, yards, uiMapId, level, faction)
    road = {
      key = key,
      text = g and string.format(
        "go round %s%s (level %d%s) on the line to the arrow",
        g.n > 1 and (g.n .. " x ") or "",
        g.mob.name,
        g.mob.maxLevel,
        g.mob.rank ~= "normal" and " elite" or ""
      ) or nil,
    }
  end
  return road.text
end

ns.Boot:Step("Features\\Route\\View.lua")
