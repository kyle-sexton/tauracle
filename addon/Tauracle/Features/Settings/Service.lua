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

--- With "Write the game's chat log" on, turns the game's chat log on (switched off, the player's own /chatlog
--- holds), and journals whether it is on. While it is on and chat notices are on, one probe line goes to chat so
--- tools/watch.mjs can tell whether the file holds what an addon adds to a chat frame.
function Settings:ChatLog()
  if not ns.Features:IsOn("chatLog") then return end
  local on = api.ChatLogging()
  if on == false then on = api.ChatLogging(true) end
  ns.Journal:Append("chat-log", "login", { on = on == true })
  if on and ns.Features:IsOn("chatNotices") then api.Print("Tauracle: chat log probe " .. api.Clock(api.Now())) end
end

ns.Events:On("PLAYER_LOGIN", function()
  Settings:ApplyPlan()
  Settings:ChatLog()
end)
ns.Features:OnChange("gameSettings", function() Settings:ApplyPlan() end)
-- Only a real change: a wizard save redraws every slice and must not journal the log again.
ns.Settings:OnChange("chatLog", function() Settings:ChatLog() end)

ns.Facade:Register("Settings", Settings)
ns.Boot:Step("Features\\Settings\\Service.lua")
