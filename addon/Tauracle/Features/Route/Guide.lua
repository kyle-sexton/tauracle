local _, ns = ...

local Guide = {}

local function distance(a, b)
  local dx, dy = a.x - b.x, a.y - b.y
  return math.sqrt(dx * dx + dy * dy)
end

function Guide.Ferry(player, target, ports)
  if not (player and target) or player.inst == target.inst then return nil end
  local byName = {}
  for _, p in ipairs(ports or {}) do
    byName[p.name] = p
  end
  local best, bestCost
  for _, a in ipairs(ports or {}) do
    if a.world.inst == player.inst then
      for _, name in ipairs(a.to) do
        local b = byName[name]
        if b and b.world.inst == target.inst then
          local cost = distance(player, a.world) + distance(b.world, target)
          if not bestCost or cost < bestCost then
            best, bestCost = { from = a, to = b }, cost
          end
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

function Guide.WalkYards(crossings, from, fromZone, to, toZone, path)
  local total, at = 0, from
  for _, leg in ipairs(path or Guide.Path(crossings, fromZone, toZone) or {}) do
    total, at = total + distance(at, leg.crossing.world), leg.crossing.world
  end
  return total + distance(at, to)
end

local function buildVoyageNodes(input)
  local byName, nodes =
    {}, {
      { world = input.player, zone = input.zone, cost = 0 },
      { world = input.target, zone = input.targetZone, target = true },
    }
  for _, p in ipairs(input.ports) do
    local node = { world = p.world, zone = p.zone, port = p }
    byName[p.name], nodes[#nodes + 1] = node, node
  end
  for _, m in ipairs(input.masters) do
    nodes[#nodes + 1] = { world = m.world, zone = m.zone, master = m }
  end
  return byName, nodes
end

local function relaxVoyageEdge(node, other, seconds, by)
  if not other.done and (not other.cost or node.cost + seconds < other.cost) then
    other.cost, other.from, other.by = node.cost + seconds, node, by
  end
end

local function nextVoyageNode(nodes)
  local best
  for _, n in ipairs(nodes) do
    if n.cost and not n.done and (not best or n.cost < best.cost) then best = n end
  end
  return best
end

local function summarizeVoyage(target)
  local legs, at = {}, target
  while at.from do
    table.insert(legs, 1, at)
    at = at.from
  end
  local out = { seconds = target.cost }
  for i, leg in ipairs(legs) do
    if leg.by == "ride" then
      out.dock, out.landing = out.dock or leg.from.port, out.landing or leg.port
    elseif leg.by == "fly" then
      out.first = out.first or leg.from.master
    end
    if leg.by == "fly" and not out.dock and (not out.to or legs[i - 1].by == "fly") then
      out.master, out.to = out.master or leg.from.master, leg.master
    end
  end
  return out
end

function Guide.Voyage(input)
  local byName, nodes = buildVoyageNodes(input)
  while true do
    local node = nextVoyageNode(nodes)
    if not node then return nil end
    node.done = true
    if node.target then break end
    for _, name in ipairs(node.port and node.port.to or {}) do
      if byName[name] then relaxVoyageEdge(node, byName[name], input.ride, "ride") end
    end
    for _, n in ipairs(nodes) do
      if n ~= node and n.world.inst == node.world.inst then
        if node.master and n.master then relaxVoyageEdge(node, n, input.fly(node.master, n.master), "fly") end
        if node.by ~= "walk" and not n.done then relaxVoyageEdge(node, n, input.walk(node, n), "walk") end
      end
    end
  end
  return summarizeVoyage(nodes[2])
end

function Guide.Detour(player, via, step)
  if not (player and via) or player.inst ~= via.inst then return math.huge end
  if not step or step.inst ~= player.inst then return distance(player, via) end
  return distance(player, via) + distance(via, step) - distance(player, step)
end

Guide.WALK_NAMED = 3

function Guide.Walk(path, zoneName)
  local names = {}
  for i, leg in ipairs(path) do
    names[i] = zoneName and zoneName(leg.into) or false
  end
  local all = #path <= Guide.WALK_NAMED
  for _, n in ipairs(names) do
    all = all and n ~= false
  end
  if all then return "Walk into " .. table.concat(names, ", then ") end
  local rest = #path - 1
  if rest == 0 then return "Walk into the next zone" end
  return "Walk into "
    .. (names[1] or "the next zone")
    .. string.format(" (%d more zone%s after it)", rest, rest == 1 and "" or "s")
end

Guide.CROSSED = 10

local function worldArrow(w) return { instance = w.inst, x = w.x, y = w.y } end

local function key(kind, p)
  return string.format(
    "%s:%s:%.1f:%.1f",
    kind,
    tostring(p.instance or p.uiMapId),
    p.x * (p.instance and 1 or 1000),
    p.y * (p.instance and 1 or 1000)
  )
end

local function plan(kind, arrow, text) return { kind = kind, arrow = arrow, text = text, key = key(kind, arrow) } end

local function planFerry(player, target, ports)
  if not (target and player and target.inst ~= player.inst) then return nil end
  local ferry = Guide.Ferry(player, target, ports)
  if not ferry then return nil end
  return plan(
    "dock",
    worldArrow(ferry.from.world),
    string.format("Take the %s at %s to %s", ferry.from.kind or "boat", ferry.from.name, ferry.to.name)
  )
end

local function planCrossing(player, target, input)
  if not (target and player and target.inst == player.inst) then return nil end
  local path = Guide.Path(input.crossings, input.zone, input.targetZone, input.shut)
  while path and path[1] and distance(player, path[1].crossing.world) <= Guide.CROSSED do
    table.remove(path, 1)
  end
  if not (path and path[1]) then return nil end
  local p = plan("crossing", worldArrow(path[1].crossing.world), Guide.Walk(path, input.zoneName))
  p.into = input.zoneName and input.zoneName(path[1].into) or nil
  return p
end

function Guide.Plan(input)
  local ferry = planFerry(input.player, input.target, input.ports)
  if ferry then return ferry end
  local crossing = planCrossing(input.player, input.target, input)
  if crossing then return crossing end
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

local function nearestPatrol(lines, player)
  local bestLine, bestAt, bestD = nil, nil, math.huge
  for li, line in ipairs(lines or {}) do
    for i, p in ipairs(line) do
      local d = Guide.Detour(player, p.world)
      if not bestLine or d < bestD then
        bestLine, bestAt, bestD = li, i, d
      end
    end
  end
  return bestLine, bestAt, bestD
end

local function stepOnLine(line, at, dir, looped)
  local n = at + dir
  if n >= 1 and n <= #line then return n, dir end
  if looped then return (n < 1) and #line or 1, dir end
  return math.max(1, math.min(#line, at - dir)), -dir
end

local function isLoopedLine(line)
  return #line > 2
    and line[1].world
    and line[#line].world
    and distance(line[1].world, line[#line].world) <= Guide.LOOP_RADIUS
end

function Guide.Patrol(input)
  local player = input.player
  local bestLine, bestAt, bestD = nearestPatrol(input.lines, player)
  if not bestLine then return nil end
  local trail = input.trail
  if trail and (not (input.lines[trail.line] and input.lines[trail.line][trail.at]) or bestD > Guide.AREA) then
    trail = nil
  end
  local function result(mode, li, at, state)
    local p = input.lines[li][at]
    return { point = p.point, mode = mode, name = p.name, trail = state, at = at, count = #input.lines[li] }
  end
  if not trail and bestD > Guide.ON_PATH then
    return result(input.sight and "sight" or "path", bestLine, bestAt, nil)
  end
  local line = input.lines[trail and trail.line or bestLine]
  local looped = isLoopedLine(line)
  local state = trail and { line = trail.line, at = trail.at, dir = trail.dir or 1 }
    or { line = bestLine, at = bestAt, dir = 1 }
  if not trail then
    state.at, state.dir = stepOnLine(line, state.at, state.dir, looped)
  end
  if input.sight then return result("sight", state.line, state.at, state) end
  for _ = 1, #line do
    if Guide.Detour(player, line[state.at].world) > Guide.LOOP_RADIUS then break end
    state.at, state.dir = stepOnLine(line, state.at, state.dir, looped)
  end
  return result("trail", state.line, state.at, state)
end

Guide.SAFER = 300

local function homePlace(places, zone, p)
  if not (zone and p.zone and p.zone ~= zone and p.world) then return p end
  local near, nearD = p, Guide.AREA
  for _, q in ipairs(places) do
    if q.zone == zone and q.world and q.world.inst == p.world.inst then
      local d = distance(q.world, p.world)
      if d <= nearD then
        near, nearD = q, d
      end
    end
  end
  return near
end

local function nearestPlace(places, player, risky, from, zone)
  local best, bestD, least = nil, math.huge, math.huge
  for _, p in ipairs(places) do
    local d = Guide.Detour(player, p.world)
    if d >= (from or 0) and d < least and (not from or p.zone == zone) then
      local cost = d + (risky and risky(p) and Guide.SAFER or 0)
      if cost < least then
        best, bestD, least = p, d, cost
      end
    end
  end
  return best, bestD
end

local function aimLoop(loop, input)
  if not (loop and #loop > 1) then return nil end
  local at = math.max(1, math.min(input.at or 1, #loop))
  if Guide.Detour(input.player, loop[at].world) <= Guide.LOOP_RADIUS then
    if at < #loop then
      at = at + 1
    elseif input.wrap then
      at = 1
    end
  end
  return { point = loop[at].point, mode = "loop", at = at, count = #loop }
end

function Guide.Aim(input)
  if input.lines then return Guide.Patrol(input) end
  local places = input.places or {}
  if #places == 0 then return aimLoop(input.loop, input) end
  local best, bestD = nearestPlace(places, input.player, input.risky)
  best = homePlace(places, input.zone, best or places[1])
  local inside, beyond = bestD < Guide.AREA, nil
  if inside and input.kind == "area" and not input.hostile and not input.stay then
    beyond = nearestPlace(places, input.player, input.risky, Guide.AREA, best.zone)
  end
  if input.kind == "area" then
    local pick = beyond and homePlace(places, input.zone, beyond) or best
    return { point = pick.point, mode = "spawn", area = inside, name = pick.name, item = pick.item }
  end
  return { point = best.point, mode = input.path and "path" or "npc", name = best.name, item = best.item }
end

function Guide.Death(input)
  if not input.ghost then return nil end
  local player = input.player
  if input.deathskip and player then
    local best, bestDistance
    for _, h in ipairs(input.healers or {}) do
      local d = distance(player, h)
      if not bestDistance or d < bestDistance then
        best, bestDistance = h, d
      end
    end
    if best then
      local p = plan(
        "healer",
        { instance = player.inst, x = best.x, y = best.y },
        "Come back at the spirit healer" .. (best.name and (", " .. best.name) or "")
      )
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
