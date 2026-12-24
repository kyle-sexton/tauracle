local _, ns = ...

local api = ns.ClientApi

local LootRoll = {}

function LootRoll.Text(v)
  if not (v and (v.isUpgrade or v.fromLevel)) then return nil end
  local text = v.fromLevel and ("Upgrade from level " .. v.fromLevel) or "Upgrade"
  if v.percent then return string.format("%s +%.1f%%", text, 100 * v.percent) end
  return text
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
  if text then
    frame.tauracleVerdict:Show()
  else
    frame.tauracleVerdict:Hide()
  end
end

local show = api.Protect("loot roll", function(rollId) LootRoll:Show(rollId) end)
ns.Events:On("START_LOOT_ROLL", function(rollId)
  api.After(0, function() show(rollId) end)
end)

ns.LootRoll = LootRoll
ns.Boot:Step("Features\\Gear\\LootRoll.lua")
