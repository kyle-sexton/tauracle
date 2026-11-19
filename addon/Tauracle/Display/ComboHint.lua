-- The combo-point count with "finisher ready" at the plan's point count (AC23), for plans that use combo points.
-- It reads GetComboPoints through ClientApi only: never energy, which is secret on Forever, and nothing it
-- shows decides for the player. When the game hides the count it shows nothing and journals that once.
local _, ns = ...

local api = ns.ClientApi

local ComboHint = {}

--- The hint for a point count against the plan's finisher count; nil at 0 points or a hidden count.
function ComboHint.Text(points, finisherAt)
  if type(points) ~= "number" or points < 1 then return nil end
  if points >= finisherAt then return string.format("%d combo points: finisher ready", points) end
  return string.format("%d combo point%s (finisher at %d)", points, points == 1 and "" or "s", finisherAt)
end

local function frame()
  if ComboHint.frame then return ComboHint.frame end
  local f = api.CreateFrame("Frame", "TauracleComboHint", api.Global("UIParent"))
  f:SetSize(320, 30)
  f:SetPoint("CENTER", 0, -160)
  ComboHint.line = f:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
  ComboHint.line:SetPoint("CENTER")
  f:Hide()
  ComboHint.frame = f
  return f
end

local function hide()
  if ComboHint.frame then ComboHint.frame:Hide() end
end

function ComboHint:Update()
  local plan = ns.Plan:Get().comboPoints
  if not (plan and plan.finisherAt and ns.Features:IsOn("comboHint")) then return hide() end
  local points = api.ComboPoints()
  if points == nil and not self.secretSeen then
    self.secretSeen = true
    ns.Journal:Append("combo-hint", "secret", { inCombat = api.InCombat() })
  end
  local text = ComboHint.Text(points, plan.finisherAt)
  if not text then return hide() end
  local f = frame()
  ComboHint.line:SetText(text)
  f:Show()
end

local function update() ComboHint:Update() end

ns.Events:On("UNIT_POWER_UPDATE", function(unit, powerType)
  if unit == "player" and powerType == "COMBO_POINTS" then update() end
end)
-- COMBO_TARGET_CHANGED is the event installed EllesmereUI watches for this; Events skips it if this client lacks it.
for _, event in ipairs({ "PLAYER_TARGET_CHANGED", "COMBO_TARGET_CHANGED", "PLAYER_ENTERING_WORLD" }) do
  ns.Events:On(event, update)
end
ns.Features:OnChange("comboHint", update)

ns.ComboHint = ComboHint
ns.Boot:Step("Display\\ComboHint.lua")
