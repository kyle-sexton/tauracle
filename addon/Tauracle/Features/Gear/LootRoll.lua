-- Shows the Gear verdict on each group loot roll frame ("Upgrade +N%"). An overlay only: the player rolls.
local _, ns = ...

local api = ns.ClientApi

local LootRoll = {}

--- The overlay text for a verdict, or nil when the item is no upgrade.
function LootRoll.Text(v)
  if not (v and v.isUpgrade) then return nil end
  if v.percent then return string.format("Upgrade +%.1f%%", 100 * v.percent) end
  return "Upgrade"
end

function LootRoll:Show(rollId)
  local frame = api.LootRollFrame(rollId)
  if not frame then return end
  if not frame.tauracleVerdict then
    local label = frame:CreateFontString(nil, "OVERLAY", "GameFontGreenSmall")
    label:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", 4, 2)
    frame.tauracleVerdict = label
  end
  local link = api.LootRollLink(rollId)
  local text = ns.Features:IsOn("gearVerdicts") and link and LootRoll.Text(ns.Facade.Gear:EvaluateItem(link))
  frame.tauracleVerdict:SetText(text or "")
  if text then frame.tauracleVerdict:Show() else frame.tauracleVerdict:Hide() end
end

-- The game opens its roll frame on the same event; the overlay waits a frame so it lands on the shown one.
local show = api.Protect("loot roll", function(rollId) LootRoll:Show(rollId) end)
ns.Events:On("START_LOOT_ROLL", function(rollId) api.After(0, function() show(rollId) end) end)

ns.LootRoll = LootRoll
ns.Boot:Step("Features\\Gear\\LootRoll.lua")
