-- Settings slice: game settings (CVars) from the plan, applied once per plan date and only out of combat.
local _, ns = ...

local api = ns.ClientApi

local Settings = {}

--- Sets each CVar that differs from its wanted value, after combat; records the count under `reason`.
function Settings:Apply(wanted, reason)
  ns.CombatQueue:Run(function()
    local changed = 0
    for name, value in pairs(wanted or {}) do
      if api.GetCVar(name) ~= tostring(value) then
        api.SetCVar(name, tostring(value))
        changed = changed + 1
      end
    end
    ns.Journal:Append("settings", reason, { changed = changed })
  end)
end

--- Applies the plan's CVars when this character has not had this plan's settings yet.
function Settings:ApplyPlan()
  if not ns.Features:IsOn("gameSettings") then return end
  local plan = ns.Plan:Get()
  if not plan.cvars then return end
  local c = ns.Plan:Character()
  local stamp = plan.researchAsOf or "plan"
  if c.settingsApplied == stamp then return end
  c.settingsApplied = stamp
  self:Apply(plan.cvars, "plan:" .. stamp)
end

ns.Events:On("PLAYER_LOGIN", function() Settings:ApplyPlan() end)
ns.Features:OnChange("gameSettings", function() Settings:ApplyPlan() end)

ns.Facade:Register("Settings", Settings)
ns.Boot:Step("Features\\Settings\\Service.lua")
