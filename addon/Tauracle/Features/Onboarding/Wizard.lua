-- The setup wizard (Display/Dialog.lua): one step at a time from the Onboarding service's step model
-- (Onboarding.Flow): the goal, the spec with the class and talent points (and, when the account already has
-- settings, "Keep my current settings"), then each option group's switches with their descriptions, preset to the
-- goal's recommended values. Back, Skip and Next (Finish on the last step). It only shows the model and hands
-- each click back; the service saves the result.
local _, ns = ...

local Wizard = {}

local TITLES = { goal = "Your goal", spec = "Your spec", Combat = "Combat setup" }
local INTROS = {
  goal = "How do you want to level? The next steps recommend settings for this goal.",
  spec = "Tauracle plans talents, gear and macros for this spec.",
  group = "Recommended for your goal; change any you like. These apply to all your characters.",
  Combat = "For this character only. With combat setup on, Tauracle lists the macros, bar slots and mouse buttons it would set after you finish, and changes nothing until you confirm.",
}

local function tabsText(tabs)
  local parts = {}
  for i, tab in ipairs(tabs) do parts[i] = string.format("%s %d", tostring(tab.name), tab.points or 0) end
  return #parts > 0 and ("Talent points: " .. table.concat(parts, ", ")) or "Talent points: none yet"
end

local function onOff(value) return value and "on" or "off" end

-- The label, and the recommendation only when the switch no longer shows it.
local function label(o)
  if o.value == o.recommended then return o.label end
  return string.format("%s |cff999999(recommended: %s)|r", o.label, onOff(o.recommended))
end

local function mostOptions(groups)
  local most = 0
  for _, group in ipairs(groups) do most = math.max(most, #group.options) end
  return most
end

local function build(model, rows)
  local d = ns.Dialog.New("TauracleWizard", "Tauracle setup", 480)
  local protect = function(fn) return ns.ClientApi.Protect("TauracleWizard", fn) end
  Wizard.stepLine = d:Text("")
  Wizard.introLine = d:Text("", 3)
  local top = d:Cursor()
  Wizard.mode = d:Dropdown("Goal", model.modes, protect(function(goal) Wizard:Edit(function(f) f:SetGoal(goal) end) end))
  d:Cursor(top)
  Wizard.classLine = d:Text("")
  Wizard.tabsLine = d:Text("")
  Wizard.spec = d:Dropdown("Spec", model.specs, protect(function(spec) Wizard:Edit(function(f) f:SetSpec(spec) end) end))
  Wizard.keep = d:Check(protect(function(on) Wizard:Edit(function(f) f:SetKeep(on) end) end))
  d:Cursor(top)
  Wizard.rows, Wizard.keys = {}, {}
  for i = 1, rows do
    Wizard.rows[i] = d:Check(protect(function(on) Wizard:Edit(function(f) f:SetValue(Wizard.keys[i], on) end) end))
  end
  Wizard.back = d:Button("Back", protect(function() Wizard:Edit(function(f) f:Back() end) end))
  Wizard.skip = d:Button("Skip", protect(function() Wizard:Advance(Wizard.flow:Skip()) end))
  Wizard.next = d:Button("Next", protect(function() Wizard:Advance(Wizard.flow:Next()) end), "right")
  return d
end

--- Shows the flow's current step.
function Wizard:Render()
  local step = self.flow:Current()
  local kind = step.kind
  self.stepLine:SetText(string.format("Step %d of %d: %s", step.number, step.count, TITLES[step.id] or step.id))
  self.introLine:SetText(INTROS[step.id] or INTROS[kind])
  self.mode.Show(kind == "goal")
  self.mode.Set(step.goal)
  local onSpec = kind == "spec"
  self.classLine:SetShown(onSpec)
  self.tabsLine:SetShown(onSpec)
  self.spec.Show(onSpec)
  self.spec.Set(step.spec)
  self.keep.Show(onSpec and step.canKeep)
  self.keep.Set(step.keep, "Keep my current settings",
    "They apply to all your characters. Untick to review each group with the values recommended for your goal.")
  for i, row in ipairs(self.rows) do
    local o = kind == "group" and step.options[i]
    row.Show(o and true or false)
    self.keys[i] = o and o.key or nil
    if o then row.Set(o.value, label(o), o.description) end
  end
  self.back:SetShown(not step.first)
  self.next:SetText(step.last and "Finish" or "Next")
end

function Wizard:Edit(change)
  change(self.flow)
  self:Render()
end

--- After Next or Skip: closes and hands back the result once the flow is finished, else shows the next step.
function Wizard:Advance(finished)
  if not finished then return self:Render() end
  self.dialog:Hide()
  if self.onFinish then self.onFinish(self.flow:Result()) end
end

--- Shows the setup for a model (Onboarding:Model) and its steps (Onboarding.Flow); onFinish(result) runs on Finish.
function Wizard:Show(model, flow, onFinish)
  self.dialog = self.dialog or build(model, mostOptions(flow.input.groups))
  self.flow, self.onFinish = flow, onFinish
  self.classLine:SetText("Class: " .. tostring(model.className or model.classFile))
  self.tabsLine:SetText(tabsText(model.tabs))
  self:Render()
  self.dialog:Show()
end

ns.Wizard = Wizard
ns.Boot:Step("Features\\Onboarding\\Wizard.lua")
