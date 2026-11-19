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

local function choice() return type(TauracleCharacter) == "table" and TauracleCharacter or {} end

--- The character's leveling mode: "fast" (follow the route, the default) or "complete" (route off).
function Plan:Mode() return choice().mode == "complete" and "complete" or "fast" end

--- Whether the character follows the survival route and sees its warnings.
function Plan:Safe() return choice().safe == true end

-- Source order when the plan ranks none for a field whose sources must not fall back to load (id) order.
local DEFAULT_ORDER = { RouteSource = { StepsFor = { "RestedXP", "Aggregate" } } }

--- The source ids the plan ranks for one port field, else the built-in order, else nil.
function Plan:SourceOrder(portName, field)
  local byPort = self:Get().sourcePriority[portName]
  local defaults = DEFAULT_ORDER[portName]
  return (byPort and byPort[field]) or (defaults and defaults[field])
end

ns.Plan = Plan
ns.Boot:Step("Kernel\\Plan.lua")
