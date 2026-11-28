local _, ns = ...

local EMPTY = { sourcePriority = {} }

local Plan = {}

function Plan:Use(plan) self.current = plan end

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

function Plan:Character()
  if type(TauracleCharacter) ~= "table" then TauracleCharacter = {} end
  return TauracleCharacter
end

function Plan:Spec() return choice().spec end

function Plan:WizardDone() return choice().wizardDone == true end

function Plan:SaveChoice(spec, mode, safe)
  local c = self:Character()
  c.schema, c.spec, c.mode, c.safe, c.wizardDone = 1, spec, mode == "complete" and "complete" or "fast", safe == true, true
end

function Plan:Goal() return self:Mode() == "complete" and "complete" or (self:Safe() and "safe" or "fast") end

function Plan:SetGoal(goal)
  local c = self:Character()
  c.schema, c.mode, c.safe = 1, goal == "complete" and "complete" or "fast", goal == "safe"
end

function Plan:ResetWizard() self:Character().wizardDone = nil end

function Plan:Mode() return choice().mode == "complete" and "complete" or "fast" end

function Plan:Safe() return choice().safe == true end

local DEFAULT_ORDER = { RouteSource = { StepsFor = { "RestedXP", "Aggregate" } } }

function Plan:SourceOrder(portName, field)
  local byPort = self:Get().sourcePriority[portName]
  local defaults = DEFAULT_ORDER[portName]
  return (byPort and byPort[field]) or (defaults and defaults[field])
end

ns.Plan = Plan
ns.Boot:Step("Kernel\\Plan.lua")
