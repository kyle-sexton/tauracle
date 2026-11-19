-- The plan Claude writes outside the game (Generated/Plan.lua sets ns.GeneratedPlan). Absent, it is empty.
local _, ns = ...

local EMPTY = { sourcePriority = {} }

local Plan = {}

function Plan:Use(plan) self.current = plan end

--- The plan for the logged-in character: Generated/Plan.lua holds ns.GeneratedPlan.characters[name].
function Plan:Get()
  if self.current then return self.current end
  local characters = ns.GeneratedPlan and ns.GeneratedPlan.characters
  return characters and characters[ns.ClientApi.PlayerName()] or EMPTY
end

--- The source ids the plan ranks for one port field, or nil when it ranks none.
function Plan:SourceOrder(portName, field)
  local byPort = self:Get().sourcePriority[portName]
  return byPort and byPort[field]
end

ns.Plan = Plan
