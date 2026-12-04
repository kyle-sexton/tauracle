local _, ns = ...

local EMPTY = { sourcePriority = {} }

local Plan = {}

function Plan:Use(plan) self.current = plan end

local function has(list, value)
  for _, v in ipairs(list or {}) do if v == value then return true end end
  return false
end

function Plan.ForMode(plan, mode)
  local varies = false
  for _, m in ipairs(plan.macros or {}) do if m.modes then varies = true end end
  for _, b in ipairs(plan.buffs or {}) do if b.modes then varies = true end end
  if not varies then return plan end
  local out = {}
  for k, v in pairs(plan) do out[k] = v end
  if plan.macros then
    out.macros = {}
    for _, m in ipairs(plan.macros) do
      local over = m.modes and mode and m.modes[mode]
      if over ~= "skip" then
        local copy = {}
        for k, v in pairs(m) do if k ~= "modes" then copy[k] = v end end
        for k, v in pairs(type(over) == "table" and over or {}) do copy[k] = v end
        out.macros[#out.macros + 1] = copy
      end
    end
  end
  if plan.buffs then
    out.buffs = {}
    for _, b in ipairs(plan.buffs) do
      if not b.modes or has(b.modes, mode) then out.buffs[#out.buffs + 1] = b end
    end
  end
  return out
end

function Plan:Profile()
  local settings = ns.Settings
  local value = settings and settings:Option("playProfile") and settings:Get("playProfile")
  if value and value ~= "auto" then return value end
end

local function generatedPlan()
  local generated = ns.GeneratedPlan
  if not generated then return EMPTY end
  local classId = ns.ClientApi.PlayerClassId()
  local byClass = generated.plans and generated.plans[classId]
  if not byClass then return EMPTY end
  local spec = type(TauracleCharacter) == "table" and TauracleCharacter.spec or generated.defaults[classId]
  return byClass[spec] or EMPTY
end

function Plan:Get()
  local plan, mode = self.current or generatedPlan(), self:Profile()
  local cached = self.resolved
  if cached and cached.plan == plan and cached.mode == mode then return cached.value end
  self.resolved = { plan = plan, mode = mode, value = Plan.ForMode(plan, mode) }
  return self.resolved.value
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
