-- Options slice: the panel under the game's AddOns settings (Display/OptionsPanel.lua). It reads the model,
-- applies each change through the owning kernel call, and journals it. Changes apply out of combat.
local _, ns = ...

local api = ns.ClientApi

local Options = {}

--- What the panel shows: each feature's switch, the goals and the saved one, and the data dates.
function Options:Model()
  local features = {}
  for i, feature in ipairs(ns.Features.list) do
    features[i] = { name = feature.name, label = feature.label, on = ns.Features:IsOn(feature.name) }
  end
  return {
    features = features, goals = ns.Facade.Onboarding.modes, goal = ns.Plan:Goal(),
    researchAsOf = ns.Plan:Get().researchAsOf, lastRun = ns.GeneratedPlan and ns.GeneratedPlan.refreshedAt,
  }
end

function Options:Toggle(name, on)
  ns.Features:Set(name, on)
  ns.Journal:Append("options", name, { [name] = on == true })
end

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

--- Builds the panel and lists it under the game's AddOns settings; once.
function Options:Register()
  if self.registered then return end
  self.registered = true
  local frame = ns.OptionsPanel:Build(self)
  if not api.RegisterOptionsPanel(frame, "Tauracle") then ns.Boot:Step("missing:SettingsApi") end
end

--- Opens the panel out of combat.
function Options:Open()
  ns.CombatQueue:Run(function() api.OpenOptions() end)
end

ns.Events:On("PLAYER_LOGIN", function() Options:Register() end)

ns.Facade:Register("Options", Options)
ns.Boot:Step("Features\\Options\\Service.lua")
