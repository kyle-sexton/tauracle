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

--- The character's saved choice (CharacterChoice), made when missing. Read at call time: the game restores
--- the save after every file has run.
function Plan:Character()
  if type(TauracleCharacter) ~= "table" then TauracleCharacter = {} end
  return TauracleCharacter
end

--- The spec the character chose in the wizard, or nil.
function Plan:Spec() return choice().spec end

function Plan:WizardDone() return choice().wizardDone == true end

--- Saves the wizard's answer: spec id, mode ("fast" | "complete") and safe; marks the wizard done.
function Plan:SaveChoice(spec, mode, safe)
  local c = self:Character()
  c.schema, c.spec, c.mode, c.safe, c.wizardDone = 1, spec, mode == "complete" and "complete" or "fast", safe == true, true
end

--- The goal the wizard offers: "complete", "safe" (fast on the survival route) or "fast".
function Plan:Goal() return self:Mode() == "complete" and "complete" or (self:Safe() and "safe" or "fast") end

--- Saves a goal (a Goal value) alone: mode and safe; the spec and wizardDone stay as they are.
function Plan:SetGoal(goal)
  local c = self:Character()
  c.schema, c.mode, c.safe = 1, goal == "complete" and "complete" or "fast", goal == "safe"
end

--- Clears wizardDone so the wizard opens again.
function Plan:ResetWizard() self:Character().wizardDone = nil end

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
