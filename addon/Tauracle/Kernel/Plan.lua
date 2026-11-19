-- The plan Claude writes outside the game (Generated/Plan.lua sets ns.GeneratedPlan). Absent, it is empty.
local _, ns = ...

local EMPTY = { sourcePriority = {} }

local Plan = {}

function Plan:Use(plan) self.current = plan end

function Plan:Get() return self.current or ns.GeneratedPlan or EMPTY end

--- The source ids the plan ranks for one port field, or nil when it ranks none.
function Plan:SourceOrder(portName, field)
  local byPort = self:Get().sourcePriority[portName]
  return byPort and byPort[field]
end

ns.Plan = Plan
