-- The plan Claude writes outside the game (Generated/Plan.lua sets ns.GeneratedPlan). Absent, it is empty.
local _, ns = ...

local EMPTY = { sourcePriority = {} }

local Plan = {}

function Plan:Use(plan) self.current = plan end

--- The plan for the logged-in character's class and spec. Generated/Plan.lua holds
--- ns.GeneratedPlan.plans[classId][specId] and defaults[classId] (the class's leveling spec);
--- the character's own choice is TauracleCharacter.spec (saved per character).
function Plan:Get()
  if self.current then return self.current end
  local generated = ns.GeneratedPlan
  if not generated then return EMPTY end
  local classId = ns.ClientApi.PlayerClassId()
  local byClass = generated.plans and generated.plans[classId]
  if not byClass then return EMPTY end
  local spec = type(TauracleCharacter) == "table" and TauracleCharacter.spec or generated.defaults[classId]
  return byClass[spec] or EMPTY
end

--- The source ids the plan ranks for one port field, or nil when it ranks none.
function Plan:SourceOrder(portName, field)
  local byPort = self:Get().sourcePriority[portName]
  return byPort and byPort[field]
end

ns.Plan = Plan
ns.Boot:Step("Kernel\\Plan.lua")
