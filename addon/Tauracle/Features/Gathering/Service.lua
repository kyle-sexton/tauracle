local _, ns = ...

local api = ns.ClientApi
local SKILL = { ore = "mining", herb = "herbalism", fishing = "fishing" }
local PROFESSION = { ore = "Mining", herb = "Herbalism", fishing = "Fishing" }
local SWITCH = { ore = "gatherOre", herb = "gatherHerb", container = "gatherContainer", fishing = "gatherFishing" }

local Gathering = {}

function Gathering.Tier(levels, skill)
  if not levels or not levels[1] then return nil end
  if skill < levels[1] then return "red" end
  if levels[4] and skill >= levels[4] then return "gray" end
  if levels[3] and skill >= levels[3] then return "green" end
  if levels[2] and skill >= levels[2] then return "yellow" end
  return "orange"
end

Gathering.TIER_COLORS = {
  red = { 1, 0, 0 },
  orange = { 1, 0.5, 0 },
  yellow = { 1, 1, 0 },
  green = { 0.12, 1, 0 },
  gray = { 0.62, 0.62, 0.62 },
}

function Gathering:Requirement(node)
  local skill = SKILL[node.kind]
  if not skill or not node.minSkill then return nil end
  local tier = Gathering.Tier(node.levels, api.GatheringSkill(skill)) or "white"
  local color = Gathering.TIER_COLORS[tier] or { 1, 1, 1 }
  return string.format("Requires %s (%d)", PROFESSION[node.kind], node.minSkill), color, tier
end

local function stateOf(kind)
  local switch, skill = SWITCH[kind], SKILL[kind]
  if switch and ns.Features and not ns.Features:IsOn(switch) then return { off = true } end
  return {
    level = skill and api.GatheringSkill(skill),
    hideGray = ns.Features and ns.Features:IsOn("gatheringHideGrey"),
  }
end

local function shown(node, ignored, states)
  if ignored[node.name] then return false end
  local state = states[node.kind] or stateOf(node.kind)
  states[node.kind] = state
  if state.off then return false end
  if not state.level then return true end
  if state.level <= 0 or (node.minSkill or 1) > state.level then return false end
  return not (state.hideGray and Gathering.Tier(node.levels, state.level) == "gray")
end

function Gathering:NodesOn(uiMapId)
  local ignored = ns.Settings and ns.Settings:Get("gathering.ignored") or {}
  local out, states = {}, {}
  for _, answer in ipairs(ns.Sources:Answers("NodeSource", "NodesOn", uiMapId)) do
    for _, node in ipairs(answer.value) do
      if shown(node, ignored, states) then
        node.provenance = answer.provenance
        out[#out + 1] = node
      end
    end
  end
  return out
end

Gathering.WINDOW_YARDS = 300

function Gathering:Anchors()
  local route, points = ns.Facade.Route, {}
  local function add(p)
    if p then points[#points + 1] = p end
  end
  if route and route.current then
    local steps = { route.current.value }
    for _, item in ipairs(route:Window() or {}) do
      steps[#steps + 1] = item.step
    end
    for _, step in ipairs(steps) do
      add(route:Point(step))
      for _, raw in ipairs(step.points or {}) do
        add(ns.RoutePort and (ns.RoutePort.MapPoint(raw, api.MapPosFromWorld)))
      end
    end
  end
  local uiMapId, x, y = api.PlayerMapPosition()
  return { route = points, player = uiMapId and { uiMapId = uiMapId, x = x, y = y } or nil }
end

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
