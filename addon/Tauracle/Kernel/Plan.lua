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

local function trim(s) return (string.gsub(s, "^%s*(.-)%s*$", "%1")) end

local function settleConditions(conds, grouped)
  local kept = {}
  for _, c in ipairs(conds) do
    local parts, alive = {}, true
    for p in string.gmatch(c, "[^,]+") do
      local t = trim(p)
      if t == "group" then
        alive = alive and grouped
      elseif t == "nogroup" then
        alive = alive and not grouped
      elseif t ~= "" then
        parts[#parts + 1] = t
      end
    end
    if alive then
      if #parts == 0 then return "always" end
      kept[#kept + 1] = "[" .. table.concat(parts, ",") .. "]"
    end
  end
  if #kept == 0 then return "never" end
  return kept
end

local function hasGroupToken(text)
  for c in string.gmatch(text, "%[([^%]]*)%]") do
    for p in string.gmatch(c, "[^,]+") do
      local t = trim(p)
      if t == "group" or t == "nogroup" then return true end
    end
  end
  return false
end

local function splitClause(clause)
  local conds, at = {}, 1
  local text = trim(clause)
  while string.sub(text, at, at) == "[" do
    local close = string.find(text, "]", at, true)
    if not close then break end
    conds[#conds + 1] = string.sub(text, at + 1, close - 1)
    at = close + 1
    while string.sub(text, at, at) == " " do at = at + 1 end
  end
  return conds, string.sub(text, at)
end

local function settleLine(line, grouped)
  if string.sub(line, 1, 1) ~= "/" or not hasGroupToken(line) then return line end
  local command, args = string.match(line, "^(%S+)%s*(.*)$")
  local out = {}
  for clause in string.gmatch(args .. ";", "([^;]*);") do
    local conds, action = splitClause(clause)
    if not hasGroupToken(clause) then
      out[#out + 1] = trim(clause)
    else
      local settled = settleConditions(conds, grouped)
      if settled == "always" then
        out[#out + 1] = action
        break
      elseif settled ~= "never" then
        out[#out + 1] = table.concat(settled) .. (action ~= "" and (" " .. action) or "")
      end
    end
  end
  if #out == 0 then return nil end
  return command .. " " .. table.concat(out, "; ")
end

function Plan.Specialize(body, grouped)
  if type(body) ~= "string" or not hasGroupToken(body) then return body end
  local lines = {}
  for line in string.gmatch(body .. "\n", "([^\n]*)\n") do
    local settled = settleLine(line, grouped)
    if settled then lines[#lines + 1] = settled end
  end
  return table.concat(lines, "\n")
end

function Plan.ForGroup(plan, grouped)
  if grouped == nil or not plan.macros then return plan end
  local out = {}
  for k, v in pairs(plan) do out[k] = v end
  out.macros = {}
  for i, m in ipairs(plan.macros) do
    local body = Plan.Specialize(m.body, grouped)
    if body == m.body then
      out.macros[i] = m
    else
      local copy = {}
      for k, v in pairs(m) do copy[k] = v end
      copy.body = body
      out.macros[i] = copy
    end
  end
  return out
end

local function setting(key)
  local settings = ns.Settings
  return settings and settings:Option(key) and settings:Get(key)
end

local CHOSEN_GROUP = { solo = false, group = true }

function Plan:Profile()
  local chosen = setting("playMode")
  if chosen == "tank" or chosen == "healer" then return chosen end
  if CHOSEN_GROUP[chosen] ~= nil then return nil end
  local value = setting("playProfile")
  if value and value ~= "auto" then return value end
end

function Plan:Grouped()
  local chosen = CHOSEN_GROUP[setting("playMode")]
  if chosen ~= nil then return chosen end
  if self:Profile() then return nil end
  return self.autoGrouped
end

function Plan:UseAuto(mode)
  if mode == "solo" then
    self.autoGrouped = false
  elseif mode == "group" then
    self.autoGrouped = true
  else
    self.autoGrouped = nil
  end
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
  local plan, mode, grouped = self.current or generatedPlan(), self:Profile(), self:Grouped()
  local cached = self.resolved
  if cached and cached.plan == plan and cached.mode == mode and cached.grouped == grouped then return cached.value end
  self.resolved = { plan = plan, mode = mode, grouped = grouped, value = Plan.ForGroup(Plan.ForMode(plan, mode), grouped) }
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
