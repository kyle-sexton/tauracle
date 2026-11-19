-- Gathering slice: where the ore, herbs and chests are on a map, for the kinds this character can gather.
-- Port it reads (NodeSource, implemented by Sources/*): NodesOn(uiMapId) -> GatherNode[]
local _, ns = ...

local api = ns.ClientApi
local SKILL = { ore = "mining", herb = "herbalism" }

local Gathering = {}

--- Sourced<GatherNode>[] for the map: containers always, ore and herbs when the character has the skill.
function Gathering:NodesOn(uiMapId)
  local answer = ns.Sources:Ask("NodeSource", "NodesOn", uiMapId)
  local out = {}
  for _, node in ipairs(answer and answer.value or {}) do
    local skill = SKILL[node.kind]
    if not skill or api.HasGatheringSkill(skill) then
      node.provenance = answer.provenance
      out[#out + 1] = node
    end
  end
  return out
end

ns.Facade:Register("Gathering", Gathering)
