-- Where the route arrow points and the travel leg the route line names, as Next Step guides (Core.lua's step
-- target, Learn.Apply's cave entrance, Travel.Ferry and its zone crossings; reused under the author's grant,
-- THIRD-PARTY.txt). Pure: the Route slice gathers the world points. Order: a step on another continent goes through a
-- dock first; one in another zone through the first zone crossing on the shortest walk; a step whose spot is in a cave
-- the player is not in yet goes through the cave's entrance; else the step itself.
--   input = { step = MapPoint?, target = world?, player = world?, zone?, targetZone?, spot? = { sub }, entrance =
--     world?, sub = the player's sub-zone, ports = { { name, kind, to, world } }, crossings = { { a, b, world } },
--     zoneName(uiMapId) }
--   world = { x, y, inst } in yards. Returns { kind = "dock" | "crossing" | "cave" | "step", arrow, text?, key, into? (a
--   crossing's zone, named; a cave's name) } or nil; a crossing the player stands at (within CROSSED yards, before the
--   game says the zone changed) counts as crossed, so the arrow moves on to the next leg or the step;
--   arrow is a MapPoint, or a world point as { instance, x, y } (Display/Arrow.lua takes both). Guide.Death plans the
--   same way for a dead player ("corpse" | "healer", with death = true).
local _, ns = ...

local Guide = {}

local function distance(a, b)
  local dx, dy = a.x - b.x, a.y - b.y
  return math.sqrt(dx * dx + dy * dy)
end

--- The dock pair from the player's continent to the target's with the least walking at both ends (Travel.Ferry).
function Guide.Ferry(player, target, ports)
  if not (player and target) or player.inst == target.inst then return nil end
  local byName = {}
  for _, p in ipairs(ports or {}) do byName[p.name] = p end
  local best, bestCost
  for _, a in ipairs(ports or {}) do
    if a.world.inst == player.inst then
      for _, name in ipairs(a.to) do
        local b = byName[name]
        if b and b.world.inst == target.inst then
          local cost = distance(player, a.world) + distance(b.world, target)
          if not bestCost or cost < bestCost then best, bestCost = { from = a, to = b }, cost end
        end
      end
    end
  end
  return best
end

--- The crossings to walk from zone `from` to zone `to`, fewest first (breadth first over the crossing list); nil
--- when no walk joins them.
function Guide.Path(crossings, from, to)
  if not (from and to) or from == to then return nil end
  local via, queue, head = { [from] = false }, { from }, 1
  while queue[head] do
    local zone = queue[head]
    head = head + 1
    for _, c in ipairs(crossings or {}) do
      local other = (c.a == zone and c.b) or (c.b == zone and c.a) or nil
      if other and via[other] == nil then
        via[other] = { crossing = c, from = zone }
        if other == to then
          local path, at = {}, to
          while via[at] do
            table.insert(path, 1, { crossing = via[at].crossing, into = at })
            at = via[at].from
          end
          return path
        end
        queue[#queue + 1] = other
      end
    end
  end
  return nil
end

--- Yards walked from world point `from` in zone `fromZone` to `to` in `toZone`: through each crossing of Guide.Path in
--- turn, the straight line when no crossing joins the zones.
function Guide.WalkYards(crossings, from, fromZone, to, toZone)
  local total, at = 0, from
  for _, leg in ipairs(Guide.Path(crossings, fromZone, toZone) or {}) do
    total, at = total + distance(at, leg.crossing.world), leg.crossing.world
  end
  return total + distance(at, to)
end

--- The yards the walk from `player` to `step` grows by going through `via` (world points); with no step (or one on
--- another continent), the walk to `via`. math.huge when `via` is unknown or on another continent than the player.
function Guide.Detour(player, via, step)
  if not (player and via) or player.inst ~= via.inst then return math.huge end
  if not step or step.inst ~= player.inst then return distance(player, via) end
  return distance(player, via) + distance(via, step) - distance(player, step)
end

-- Zones a walk names one by one; a longer walk names the first and counts the rest. Basis: judgment (fits the line).
Guide.WALK_NAMED = 3

--- The walk a Guide.Path takes, zone by zone: "Walk into Mulgore, then Thunder Bluff"; longer than WALK_NAMED zones,
--- or with a zone not named, "Walk into Mulgore (3 more zones after it)".
function Guide.Walk(path, zoneName)
  local names = {}
  for i, leg in ipairs(path) do names[i] = zoneName and zoneName(leg.into) or false end
  local all = #path <= Guide.WALK_NAMED
  for _, n in ipairs(names) do all = all and n ~= false end
  if all then return "Walk into " .. table.concat(names, ", then ") end
  local rest = #path - 1
  if rest == 0 then return "Walk into the next zone" end
  return "Walk into " .. (names[1] or "the next zone") .. string.format(" (%d more zone%s after it)", rest, rest == 1 and "" or "s")
end

-- Yards from a zone crossing within which the player has crossed it. Basis: the arrow's ARRIVED (Display/Arrow.lua).
Guide.CROSSED = 10

local function worldArrow(w) return { instance = w.inst, x = w.x, y = w.y } end

local function key(kind, p)
  return string.format("%s:%s:%.1f:%.1f", kind, tostring(p.instance or p.uiMapId), p.x * (p.instance and 1 or 1000), p.y * (p.instance and 1 or 1000))
end

local function plan(kind, arrow, text)
  return { kind = kind, arrow = arrow, text = text, key = key(kind, arrow) }
end

function Guide.Plan(input)
  local target, player = input.target, input.player
  if target and player and target.inst ~= player.inst then
    local ferry = Guide.Ferry(player, target, input.ports)
    if ferry then
      return plan("dock", worldArrow(ferry.from.world), string.format("Take the %s at %s to %s", ferry.from.kind or "boat", ferry.from.name, ferry.to.name))
    end
  end
  if target and player and target.inst == player.inst then
    local path = Guide.Path(input.crossings, input.zone, input.targetZone)
    while path and path[1] and distance(player, path[1].crossing.world) <= Guide.CROSSED do table.remove(path, 1) end
    if path and path[1] then
      local p = plan("crossing", worldArrow(path[1].crossing.world), Guide.Walk(path, input.zoneName))
      p.into = input.zoneName and input.zoneName(path[1].into) or nil
      return p
    end
  end
  local spot = input.spot
  if spot and input.entrance and ns.QuestSpots.IsCaveName(spot.sub) and input.sub ~= spot.sub then
    local p = plan("cave", worldArrow(input.entrance), "Enter " .. spot.sub .. " here first")
    p.into = spot.sub
    return p
  end
  if input.step then return plan("step", input.step) end
  if spot and spot.x then return plan("step", worldArrow(spot)) end
  return nil
end

-- Yards: within AREA of a spawn still needed the player is in the area; within LOOP_RADIUS of a guide waypoint it is
-- reached (the compiled guides carry no .goto radius). Basis: judgment (a mob pack spreads over about 30-40 yards).
Guide.AREA, Guide.LOOP_RADIUS = 40, 15

-- Yards: within ON_PATH of a patrol path's point the arrow starts to follow the walk; farther than AREA from every point
-- it goes back to the nearest point. Basis: owner (2026-11-19, "~15 yd of the path").
Guide.ON_PATH = 15

--- Where the arrow aims for an NPC that walks a path (QuestieDB waypoints), so it leads along the walk instead of
--- flipping between the nearest point and "here". Pure.
---   input = { lines = { { { point, world?, name? } } } (each path's points in walking order), player = world?,
---     trail = { line, at, dir }? (the previous call's), sight (the NPC's nameplate shows or he is targeted) }
--- Off the path: the nearest point. Within ON_PATH of a point: the next point in walking order, each one passed once
--- it is within LOOP_RADIUS; a path whose ends meet wraps, any other walks back from its end (Basis: judgment, a patrol
--- turns round there). Following holds until the player is farther than AREA from every point. In sight it stops
--- advancing. Returns { point, mode = "path" | "trail" | "sight", name, trail?, at?, count? } or nil.
function Guide.Patrol(input)
  local player = input.player
  local function yards(w)
    if not (player and w and w.inst == player.inst) then return math.huge end
    return distance(player, w)
  end
  local bestLine, bestAt, bestD = nil, nil, math.huge
  for li, line in ipairs(input.lines or {}) do
    for i, p in ipairs(line) do
      local d = yards(p.world)
      if not bestLine or d < bestD then bestLine, bestAt, bestD = li, i, d end
    end
  end
  if not bestLine then return nil end
  local trail = input.trail
  if trail and not (input.lines[trail.line] and input.lines[trail.line][trail.at]) then trail = nil end
  if trail and bestD > Guide.AREA then trail = nil end
  local function result(mode, li, at, state)
    local p = input.lines[li][at]
    return { point = p.point, mode = mode, name = p.name, trail = state, at = at, count = #input.lines[li] }
  end
  if not trail and bestD > Guide.ON_PATH then return result(input.sight and "sight" or "path", bestLine, bestAt, nil) end
  local line = input.lines[trail and trail.line or bestLine]
  local looped = #line > 2 and line[1].world and line[#line].world and distance(line[1].world, line[#line].world) <= Guide.LOOP_RADIUS
  local function step(at, dir)
    local n = at + dir
    if n >= 1 and n <= #line then return n, dir end
    if looped then return (n < 1) and #line or 1, dir end
    return math.max(1, math.min(#line, at - dir)), -dir
  end
  local state
  if trail then
    state = { line = trail.line, at = trail.at, dir = trail.dir or 1 }
  else
    state = { line = bestLine, at = bestAt, dir = 1 }
    state.at, state.dir = step(state.at, state.dir)
  end
  if input.sight then return result("sight", state.line, state.at, state) end
  for _ = 1, #line do
    if yards(line[state.at].world) > Guide.LOOP_RADIUS then break end
    state.at, state.dir = step(state.at, state.dir)
  end
  return result("trail", state.line, state.at, state)
end

--- Where the arrow aims inside a step, before any travel leg. Pure: Features/Route/Service.lua gathers the places.
---   input = { kind = "npc" | "area", places = { { point = MapPoint, world?, name?, item? } } (QuestieDB: the NPC's spawns, or
---     its path's points when `path`; the spawns of the objectives still needed), player = world?, hostile (the player
---     has a live enemy targeted), loop = { { point, world? } }? (the guide's waypoints), at (loop index), wrap,
---     lines? (an NPC's patrol, Guide.Patrol's input with trail and sight) }
--- A patrol goes to Guide.Patrol. Places win: an NPC's nearest spawn; in an area the nearest spawn, or once the player is within AREA
--- of one and has no enemy targeted, the nearest beyond AREA, so the arrow leads over the ground still to cover. With
--- no places, the guide's waypoints in order, each reached within LOOP_RADIUS (back to the first when `wrap`).
--- Returns { point, mode = "npc" | "path" | "trail" | "sight" | "spawn" | "loop", area?, name?, item? (the item a place is
--- for), at?, count?, trail? } or nil.
function Guide.Aim(input)
  if input.lines then return Guide.Patrol(input) end
  local player, places = input.player, input.places or {}
  local function yards(w)
    if not (player and w and w.inst == player.inst) then return math.huge end
    return distance(player, w)
  end
  if #places > 0 then
    local best, bestD, beyond, beyondD, inside = places[1], math.huge, nil, math.huge, false
    for _, p in ipairs(places) do
      local d = yards(p.world)
      if d < bestD then best, bestD = p, d end
      if d < Guide.AREA then inside = true elseif d < beyondD then beyond, beyondD = p, d end
    end
    if input.kind == "area" then
      local pick = (inside and not input.hostile and beyond) or best
      return { point = pick.point, mode = "spawn", area = inside, name = pick.name, item = pick.item }
    end
    return { point = best.point, mode = input.path and "path" or "npc", name = best.name, item = best.item }
  end
  local loop = input.loop
  if not (loop and #loop > 1) then return nil end
  local at = math.max(1, math.min(input.at or 1, #loop))
  if yards(loop[at].world) <= Guide.LOOP_RADIUS then
    if at < #loop then at = at + 1 elseif input.wrap then at = 1 end
  end
  return { point = loop[at].point, mode = "loop", at = at, count = #loop }
end

--- Where the arrow points while the player is dead, as RestedXP's ghost arrow (RXPGuides map.lua:1059-1104): for a
--- ghost on a step that asks to die and come back at a spirit healer (`deathskip`), the nearest spirit healer on the
--- player's world; else the corpse. nil while alive, or with nowhere to point.
---   input = { ghost, deathskip?, corpse = MapPoint?, player = world?, healers = { { x, y, name } } (world yards) }
function Guide.Death(input)
  if not input.ghost then return nil end
  local player = input.player
  if input.deathskip and player then
    local best, bestDistance
    for _, h in ipairs(input.healers or {}) do
      local d = distance(player, h)
      if not bestDistance or d < bestDistance then best, bestDistance = h, d end
    end
    if best then
      local p = plan("healer", { instance = player.inst, x = best.x, y = best.y }, "Come back at the spirit healer" .. (best.name and (", " .. best.name) or ""))
      p.death = true
      return p
    end
  end
  if input.corpse then
    local p = plan("corpse", input.corpse, "Run back to your corpse")
    p.death = true
    return p
  end
  return nil
end

ns.RouteGuide = Guide
ns.Boot:Step("Features\\Route\\Guide.lua")
