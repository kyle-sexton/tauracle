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
  local plan = ns.Plan:Get()
  if not plan.cvars then return end
  if type(TauracleCharacter) ~= "table" then TauracleCharacter = {} end
  local stamp = plan.researchAsOf or "plan"
  if TauracleCharacter.settingsApplied == stamp then return end
  TauracleCharacter.settingsApplied = stamp
  self:Apply(plan.cvars, "plan:" .. stamp)
end

ns.Events:On("PLAYER_LOGIN", function() Settings:ApplyPlan() end)

ns.Facade:Register("Settings", Settings)
ns.Boot:Step("Features\\Settings\\Service.lua")
