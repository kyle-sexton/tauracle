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
  return level > 0 and (node.minSkill or 1) <= level
end

--- Sourced<GatherNode>[] for the map, as the switches allow: chests always; ore, herbs and pools only with the
--- profession trained and the node's minimum skill reached; no resource on the ignore list.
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

ns.Facade:Register("Gathering", Gathering)
ns.Boot:Step("Features\\Gathering\\Service.lua")
