-- The first-login wizard (Display/Dialog.lua): the class, the talent points per tab, a spec dropdown with the
-- preselected spec, a mode dropdown with level fast preselected, and OK. It only shows the model the
-- Onboarding service builds and hands the answer back.
local _, ns = ...

local Wizard = {}

local function tabsText(tabs)
  local parts = {}
  for i, tab in ipairs(tabs) do parts[i] = string.format("%s %d", tostring(tab.name), tab.points or 0) end
  return #parts > 0 and ("Talent points: " .. table.concat(parts, ", ")) or "Talent points: none yet"
end

local function build(model)
  local d = ns.Dialog.New("TauracleWizard", "Tauracle setup")
  Wizard.classLine = d:Text("")
  Wizard.tabsLine = d:Text("")
  Wizard.spec = d:Dropdown("Spec", model.specs)
  Wizard.mode = d:Dropdown("Goal", model.modes)
  d:Button("OK", function()
    local spec, mode = Wizard.spec.Get(), Wizard.mode.Get()
    if spec == nil or mode == nil then return end
    d:Hide()
    if Wizard.onConfirm then Wizard.onConfirm(spec, mode) end
  end)
  return d
end

--- Shows the wizard for a model (Onboarding:Model); onConfirm(specId, mode) runs on OK.
function Wizard:Show(model, onConfirm)
  self.dialog = self.dialog or build(model)
  self.onConfirm = onConfirm
  self.classLine:SetText("Class: " .. tostring(model.className or model.classFile))
  self.tabsLine:SetText(tabsText(model.tabs))
  self.spec.Set(model.spec)
  self.mode.Set(model.mode)
  self.dialog:Show()
end

ns.Wizard = Wizard
ns.Boot:Step("Features\\Onboarding\\Wizard.lua")
