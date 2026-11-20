-- Where the route arrow points and the travel leg the route line names, as Next Step guides (Core.lua's step
-- target, Learn.Apply's cave entrance, Travel.Ferry and its zone crossings; reused under the author's grant,
-- THIRD-PARTY.txt). Pure: the Route slice gathers the world points. Order: a step on another continent goes through a
-- dock first; one in another zone through the first zone crossing on the shortest walk; a step whose spot is in a cave
-- the player is not in yet goes through the cave's entrance; else the step itself.
--   input = { step = MapPoint?, target = world?, player = world?, zone?, targetZone?, spot? = { sub }, entrance =
--     world?, sub = the player's sub-zone, ports = { { name, kind, to, world } }, crossings = { { a, b, world } },
--     zoneName(uiMapId) }
--   world = { x, y, inst } in yards. Returns { kind = "dock" | "crossing" | "cave" | "step", arrow, text?, key } or nil;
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

--- The yards the walk from `player` to `step` grows by going through `via` (world points); with no step (or one on
--- another continent), the walk to `via`. math.huge when `via` is unknown or on another continent than the player.
function Guide.Detour(player, via, step)
  if not (player and via) or player.inst ~= via.inst then return math.huge end
  if not step or step.inst ~= player.inst then return distance(player, via) end
  return distance(player, via) + distance(via, step) - distance(player, step)
end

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
    if path then
      local first, name = path[1], input.zoneName and input.zoneName(path[1].into)
      local rest = #path > 1 and string.format(" (%d zones to go)", #path) or ""
      return plan("crossing", worldArrow(first.crossing.world), "Walk into " .. (name or "the next zone") .. rest)
    end
  end
  local spot = input.spot
  if spot and input.entrance and ns.QuestSpots.IsCaveName(spot.sub) and input.sub ~= spot.sub then
    return plan("cave", worldArrow(input.entrance), "Enter " .. spot.sub .. " here first")
  end
  if input.step then return plan("step", input.step) end
  if spot and spot.x then return plan("step", worldArrow(spot)) end
  return nil
end

-- Yards: within AREA of a spawn still needed the player is in the area; within LOOP_RADIUS of a guide waypoint it is
-- reached (the compiled guides carry no .goto radius). Basis: judgment (a mob pack spreads over about 30-40 yards).
Guide.AREA, Guide.LOOP_RADIUS = 40, 15

--- Where the arrow aims inside a step, before any travel leg. Pure: Features/Route/Service.lua gathers the places.
---   input = { kind = "npc" | "area", places = { { point = MapPoint, world?, name? } } (QuestieDB: the NPC's spawns, or
---     its path's points when `path`; the spawns of the objectives still needed), player = world?, hostile (the player
---     has a live enemy targeted), loop = { { point, world? } }? (the guide's waypoints), at (loop index), wrap }
--- Places win: an NPC's nearest spawn or path point; in an area the nearest spawn, or once the player is within AREA
--- of one and has no enemy targeted, the nearest beyond AREA, so the arrow leads over the ground still to cover. With
--- no places, the guide's waypoints in order, each reached within LOOP_RADIUS (back to the first when `wrap`).
--- Returns { point, mode = "npc" | "path" | "spawn" | "loop", area?, name?, at?, count? } or nil.
function Guide.Aim(input)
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
      return { point = pick.point, mode = "spawn", area = inside, name = pick.name }
    end
    return { point = best.point, mode = input.path and "path" or "npc", name = best.name }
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
