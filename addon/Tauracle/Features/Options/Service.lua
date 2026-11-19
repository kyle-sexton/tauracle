-- Options slice: the menu under the game's AddOns settings. The AceConfig dialog (Adapters/OptionsView/AceConfig.lua)
-- when AceConfig-3.0 loaded, else the canvas (Display/OptionsPanel.lua): exactly one Tauracle entry. Both show the
-- view model (Display/Options.lua) and hand each change back here; the settings port journals and defers it.
local _, ns = ...

local api = ns.ClientApi

-- `target` is the menu's "Change settings for" choice: "account" (All characters) or "character".
local Options = { target = "account" }

--- The view model: the settings port's groups and options, and the menu's target.
function Options:Model() return ns.OptionsView.Model(ns.Settings, self.target) end

function Options:SetTarget(target) self.target = target end

--- Each view calls this as the menu opens or closes, so the menu starts on All characters each time.
function Options:ResetTarget() self.target = "account" end

--- The canvas's model: the view model, the goals and the saved one, and the data dates.
function Options:PanelModel()
  local model = self:Model()
  model.goals, model.goal = ns.Facade.Onboarding.modes, ns.Plan:Goal()
  model.researchAsOf, model.lastRun = ns.Plan:Get().researchAsOf, ns.GeneratedPlan and ns.GeneratedPlan.refreshedAt
  return model
end

--- Saves for the menu's target, so each control edits the value it shows; a perCharacter option too, since at
--- All characters the menu shows the account's value.
function Options:Set(key, value) ns.Settings:Set(key, value, self.target) end

--- Clears the target's values: one key, a group name, or "all". For This character only, its overrides.
function Options:Reset(scope) ns.Settings:Reset(scope, self.target) end

--- Drops this character's override, so the option shows the account's value again.
function Options:UseAccount(key) ns.Settings:ClearOverride(key) end

function Options:SetGoal(goal)
  ns.Plan:SetGoal(goal)
  ns.Journal:Append("options", "goal", { goal = goal })
  ns.Features:Changed()
end

--- Clears wizardDone and opens the wizard, over the closed settings window.
function Options:RunSetupAgain()
  ns.Plan:ResetWizard()
  ns.Journal:Append("options", "setup", { setup = "again" })
  ns.CombatQueue:Run(function()
    api.CloseOptions()
    ns.Facade.Onboarding:Open()
  end)
end

--- Offers the combat setup and the loot settings again (Features/CombatSetup), over the closed settings window.
function Options:CombatSetupAgain()
  ns.Journal:Append("options", "combat-setup", { setup = "again" })
  ns.CombatQueue:Run(function()
    api.CloseOptions()
    ns.Facade.CombatSetup:Offer("again")
  end)
end

--- Lists the menu under the game's AddOns settings; once.
function Options:Register()
  if self.registered then return end
  self.registered = true
  if ns.OptionsViews.AceConfig:Register(self) then return end
  ns.Boot:Step("missing:AceConfig-3.0")
  local frame = ns.OptionsPanel:Build(self)
  if not api.RegisterOptionsPanel(frame, "Tauracle") then ns.Boot:Step("missing:SettingsApi") end
end

--- Opens the menu out of combat.
function Options:Open()
  ns.CombatQueue:Run(function() api.OpenOptions() end)
end

ns.Events:On("PLAYER_LOGIN", function() Options:Register() end)

ns.Facade:Register("Options", Options)
ns.Boot:Step("Features\\Options\\Service.lua")
