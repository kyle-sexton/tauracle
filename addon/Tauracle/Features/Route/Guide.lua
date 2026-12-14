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

function Guide.Path(crossings, from, to, shut)
  if not (from and to) or from == to then return nil end
  local via, queue, head = { [from] = false }, { from }, 1
  while queue[head] do
    local zone = queue[head]
    head = head + 1
    for _, c in ipairs(crossings or {}) do
      local other = (c.a == zone and c.b) or (c.b == zone and c.a) or nil
      if other and via[other] == nil and (other == to or not (shut and shut(other))) then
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
  if shut then return Guide.Path(crossings, from, to), true end
  return nil
end

--- Yards walked from world point `from` in zone `fromZone` to `to` in `toZone`: through each crossing of Guide.Path in
--- turn, the straight line when no crossing joins the zones.
function Guide.WalkYards(crossings, from, fromZone, to, toZone, path)
  local total, at = 0, from
  for _, leg in ipairs(path or Guide.Path(crossings, fromZone, toZone) or {}) do
    total, at = total + distance(at, leg.crossing.world), leg.crossing.world
  end
  return total + distance(at, to)
end

function Guide.Voyage(input)
  local byName, nodes = {}, { { world = input.player, zone = input.zone, cost = 0 }, { world = input.target, zone = input.targetZone, target = true } }
  for _, p in ipairs(input.ports) do
    local node = { world = p.world, zone = p.zone, port = p }
    byName[p.name], nodes[#nodes + 1] = node, node
  end
  for _, m in ipairs(input.masters) do nodes[#nodes + 1] = { world = m.world, zone = m.zone, master = m } end
  local function reach(node, other, seconds, by)
    if not other.done and (not other.cost or node.cost + seconds < other.cost) then
      other.cost, other.from, other.by = node.cost + seconds, node, by
    end
  end
  while true do
    local node
    for _, n in ipairs(nodes) do if n.cost and not n.done and (not node or n.cost < node.cost) then node = n end end
    if not node then return nil end
    node.done = true
    if node.target then break end
    for _, name in ipairs(node.port and node.port.to or {}) do
      if byName[name] then reach(node, byName[name], input.ride, "ride") end
    end
    for _, n in ipairs(nodes) do
      if n ~= node and n.world.inst == node.world.inst then
        if node.master and n.master then reach(node, n, input.fly(node.master, n.master), "fly") end
        if node.by ~= "walk" and not n.done then reach(node, n, input.walk(node, n), "walk") end
      end
    end
  end
  local legs, at = {}, nodes[2]
  while at.from do
    table.insert(legs, 1, at)
    at = at.from
  end
  local out = { seconds = nodes[2].cost }
  for i, leg in ipairs(legs) do
    if leg.by == "ride" then
      out.dock, out.landing = out.dock or leg.from.port, out.landing or leg.port
    elseif leg.by == "fly" then out.first = out.first or leg.from.master end
    if leg.by == "fly" and not out.dock and (not out.to or legs[i - 1].by == "fly") then
      out.master, out.to = out.master or leg.from.master, leg.master
    end
  end
  return out
end

--- The yards the walk from `player` to `step` grows by going through `via` (world points); with no step (or one on
--- another continent), the walk to `via`. math.huge when `via` is unknown or on another continent than the player.
function Guide.Detour(player, via, step)
  if not (player and via) or player.inst ~= via.inst then return math.huge end
  if not step or step.inst ~= player.inst then return distance(player, via) end
  return distance(player, via) + distance(via, step) - distance(player, step)
end

Guide.WALK_NAMED = 3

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
    local path = Guide.Path(input.crossings, input.zone, input.targetZone, input.shut)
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

Guide.AREA, Guide.LOOP_RADIUS = 40, 15

Guide.ON_PATH = 15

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

Guide.SAFER = 300

function Guide.Aim(input)
  if input.lines then return Guide.Patrol(input) end
  local player, places = input.player, input.places or {}
  local function yards(w)
    if not (player and w and w.inst == player.inst) then return math.huge end
    return distance(player, w)
  end
  local function home(p)
    if not (input.zone and p.zone and p.zone ~= input.zone and p.world) then return p end
    local near, nearD = p, Guide.AREA
    for _, q in ipairs(places) do
      if q.zone == input.zone and q.world and q.world.inst == p.world.inst then
        local d = distance(q.world, p.world)
        if d <= nearD then near, nearD = q, d end
      end
    end
    return near
  end
  local function nearest(from)
    local best, bestD, least = nil, math.huge, math.huge
    for _, p in ipairs(places) do
      local d = yards(p.world)
      if d >= (from or 0) and d < least and (not from or p.zone == places.zone) then
        local cost = d + (input.risky and input.risky(p) and Guide.SAFER or 0)
        if cost < least then best, bestD, least = p, d, cost end
      end
    end
    return best, bestD
  end
  if #places > 0 then
    local best, bestD = nearest()
    best = best or places[1]
    best = home(best)
    local inside, beyond = bestD < Guide.AREA, nil
    if inside and input.kind == "area" and not input.hostile and not input.stay then
      places.zone = best.zone
      beyond = nearest(Guide.AREA)
    end
    if input.kind == "area" then
      local pick = beyond and home(beyond) or best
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
