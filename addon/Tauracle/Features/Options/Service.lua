local _, ns = ...

local api = ns.ClientApi

local Options = { target = "account" }

function Options:Model() return ns.OptionsView.Model(ns.Settings, self.target) end

function Options:SetTarget(target) self.target = target end

function Options:ResetTarget() self.target = "account" end

function Options:PanelModel()
  local model = self:Model()
  model.goals, model.goal = ns.Facade.Onboarding.modes, ns.Plan:Goal()
  model.researchAsOf, model.lastRun = ns.Plan:Get().researchAsOf, ns.GeneratedPlan and ns.GeneratedPlan.refreshedAt
  return model
end

function Options:Set(key, value) ns.Settings:Set(key, value, self.target) end

function Options:Reset(scope) ns.Settings:Reset(scope, self.target) end

function Options:UseAccount(key) ns.Settings:ClearOverride(key) end

function Options:SetGoal(goal)
  ns.Plan:SetGoal(goal)
  ns.Journal:Append("options", "goal", { goal = goal })
  ns.Features:Changed()
end

function Options:RunSetupAgain()
  ns.Plan:ResetWizard()
  ns.Journal:Append("options", "setup", { setup = "again" })
  ns.CombatQueue:Run(function()
    api.CloseOptions()
    ns.Facade.Onboarding:Open()
  end)
end

function Options:CombatSetupAgain()
  ns.Journal:Append("options", "combat-setup", { setup = "again" })
  ns.CombatQueue:Run(function() ns.Facade.CombatSetup:Again() end)
end

function Options:Register()
  if self.registered then return end
  self.registered = true
  if ns.OptionsViews.AceConfig:Register(self) then return end
  ns.Boot:Step("missing:AceConfig-3.0")
  local frame = ns.OptionsPanel:Build(self)
  if not api.RegisterOptionsPanel(frame, "Tauracle") then ns.Boot:Step("missing:SettingsApi") end
end

function Options:Open()
  ns.CombatQueue:Run(function() api.OpenOptions() end)
end

ns.Events:On("PLAYER_LOGIN", function() Options:Register() end)

ns.Facade:Register("Options", Options)
ns.Boot:Step("Features\\Options\\Service.lua")
