-- Gathering slice: where the ore, herbs and chests are on a map, for what this character can gather now.
-- Port it reads (NodeSource, implemented by Sources/*): NodesOn(uiMapId) -> GatherNode[]
local _, ns = ...

local api = ns.ClientApi
local SKILL = { ore = "mining", herb = "herbalism" }

local Gathering = {}

--- Sourced<GatherNode>[] for the map: chests always; ore and herbs only with the profession trained and
--- the node's minimum skill reached.
function Gathering:NodesOn(uiMapId)
  local answer = ns.Sources:Ask("NodeSource", "NodesOn", uiMapId)
  local out = {}
  for _, node in ipairs(answer and answer.value or {}) do
    local skill = SKILL[node.kind]
    local level = skill and api.GatheringSkill(skill) or 0
    if not skill or (level > 0 and (node.minSkill or 1) <= level) then
      node.provenance = answer.provenance
      out[#out + 1] = node
    end
  end
  return out
end

ns.Facade:Register("Gathering", Gathering)
ns.Boot:Step("Features\\Gathering\\Service.lua")
