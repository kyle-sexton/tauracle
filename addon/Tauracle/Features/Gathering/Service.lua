-- Gathering slice: where the ore, herbs, chests and fishing pools are on a map, for what this character can gather now.
-- Port it reads (NodeSource, implemented by Sources/*): NodesOn(uiMapId) -> GatherNode[], every source's answer joined
-- (the shipped data and the nodes this character gathered; Display/MapPins.lua merges a spot two sources know).
--   GatherNode = { objectId, kind, name, label?, minSkill?, levels?, icon, point = MapPoint }
local _, ns = ...

local api = ns.ClientApi
local SKILL = { ore = "mining", herb = "herbalism", fishing = "fishing" }
local PROFESSION = { ore = "Mining", herb = "Herbalism", fishing = "Fishing" }
local SWITCH = { ore = "gatherOre", herb = "gatherHerb", container = "gatherContainer", fishing = "gatherFishing" }

local Gathering = {}

--- The skill-up colour of a node at `skill`, as GatherLite's GetNodeSkillRequirementColor: "red" below its first
--- level, then "orange", "yellow", "green" and "grey" from levels[1..4] on; nil for a node with no tiers.
function Gathering.Tier(levels, skill)
  if not levels or not levels[1] then return nil end
  if skill < levels[1] then return "red" end
  if levels[4] and skill >= levels[4] then return "grey" end
  if levels[3] and skill >= levels[3] then return "green" end
  if levels[2] and skill >= levels[2] then return "yellow" end
  return "orange"
end

Gathering.TIER_COLOURS = { red = { 1, 0, 0 }, orange = { 1, 0.5, 0 }, yellow = { 1, 1, 0 }, green = { 0.12, 1, 0 }, grey = { 0.62, 0.62, 0.62 } }

--- "Requires Mining (65)" for a node that needs a profession, with its colour at the character's skill; nil otherwise.
function Gathering:Requirement(node)
  local skill = SKILL[node.kind]
  if not skill or not node.minSkill then return nil end
  local tier = Gathering.Tier(node.levels, api.GatheringSkill(skill)) or "white"
  local colour = Gathering.TIER_COLOURS[tier] or { 1, 1, 1 }
  return string.format("Requires %s (%d)", PROFESSION[node.kind], node.minSkill), colour, tier
end

local function shown(node, ignored)
  if ignored[node.name] then return false end
  local switch = SWITCH[node.kind]
  if switch and ns.Features and not ns.Features:IsOn(switch) then return false end
  local skill = SKILL[node.kind]
  if not skill then return true end
  local level = api.GatheringSkill(skill)
  if level <= 0 or (node.minSkill or 1) > level then return false end
  return not (Gathering.Tier(node.levels, level) == "grey" and ns.Features and ns.Features:IsOn("gatheringHideGrey"))
end

--- Sourced<GatherNode>[] for the map, as the switches allow: chests always; ore, herbs and pools only with the
--- profession trained, the node's minimum skill reached and (gatheringHideGrey) a skill-up left; no resource on the
--- ignore list.
function Gathering:NodesOn(uiMapId)
  local ignored = ns.Settings and ns.Settings:Get("gathering.ignored") or {}
  local out = {}
  for _, answer in ipairs(ns.Sources:Answers("NodeSource", "NodesOn", uiMapId)) do
    for _, node in ipairs(answer.value) do
      if shown(node, ignored) then
        node.provenance = answer.provenance
        out[#out + 1] = node
      end
    end
  end
  return out
end

-- The zone map's window (gatheringNearRoute): nodes this many yards from a route point or the player. Basis: the
-- owner's decision after 431 pins cluttered the Barrens map (the minimap keeps its own 400-yard rule, Display/MapPins.lua).
Gathering.WINDOW_YARDS = 300

--- The points the zone map's window centres on: { route = MapPoint[] (the current step's and the next steps' points
--- and guide waypoints, Route:Window), player = MapPoint? }.
function Gathering:Anchors()
  local route, points = ns.Facade.Route, {}
  local function add(p) if p then points[#points + 1] = p end end
  if route and route.current then
    local steps = { route.current.value }
    for _, item in ipairs(route:Window() or {}) do steps[#steps + 1] = item.step end
    for _, step in ipairs(steps) do
      add(route:Point(step))
      for _, raw in ipairs(step.points or {}) do add(ns.RoutePort and (ns.RoutePort.MapPoint(raw, api.MapPosFromWorld))) end
    end
  end
  local uiMapId, x, y = api.PlayerMapPosition()
  return { route = points, player = uiMapId and { uiMapId = uiMapId, x = x, y = y } or nil }
end

--- Whether a node is inside the window round `anchors` (Gathering:Anchors), `yards(a, b)` measuring: within
--- WINDOW_YARDS of a route point, or of the player for anything but a chest; a chest goes by the player only when no
--- route point can be measured. A node no distance is known for stays in.
function Gathering.InWindow(node, anchors, yards)
  local measured = false
  for _, p in ipairs(anchors.route) do
    local d = yards(node.point, p)
    if d then
      measured = true
      if d <= Gathering.WINDOW_YARDS then return true end
    end
  end
  if anchors.player and (node.kind ~= "container" or not measured) then
    local d = yards(node.point, anchors.player)
    if d then return d <= Gathering.WINDOW_YARDS end
  end
  return not measured
end

ns.Facade:Register("Gathering", Gathering)
ns.Boot:Step("Features\\Gathering\\Service.lua")
