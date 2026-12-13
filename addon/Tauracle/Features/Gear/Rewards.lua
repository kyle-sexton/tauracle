local _, ns = ...

local api = ns.ClientApi

local MARKS = {
  upgrade = { texture = "Interface\\Buttons\\CheckButtonHilight", blend = "ADD" },
  later = { texture = "Interface\\Icons\\INV_Misc_PocketWatch_01", size = 16 },
  vendor = { texture = "Interface\\MoneyFrame\\UI-GoldIcon", size = 16 },
  trinket = { texture = "Interface\\Icons\\INV_Jewelry_Talisman_07", size = 16 },
  guide = { texture = "Interface\\RaidFrame\\ReadyCheck-Ready", size = 16, point = "TOPLEFT", x = 2 },
}

local Rewards = {}

function Rewards:Mark(index, kind)
  local button = api.RewardButton(index)
  if not button then return end
  button.tauracleMarks = button.tauracleMarks or {}
  local mark = button.tauracleMarks[kind]
  if not mark then
    local style = MARKS[kind]
    mark = button:CreateTexture(nil, "OVERLAY")
    mark:SetTexture(style.texture)
    if style.blend then
      mark:SetBlendMode(style.blend)
      mark:SetAllPoints()
    else
      mark:SetSize(style.size, style.size)
      local point = style.point or "TOPRIGHT"
      mark:SetPoint(point, button, point, style.x or -2, -2)
    end
    button.tauracleMarks[kind] = mark
  end
  mark:Show()
end

function Rewards.GuidePick(questId, count)
  local route = ns.Facade.Route
  local pick = questId and route and route:GuideReward(questId)
  return (pick and pick >= 1 and pick <= count) and pick or nil
end

function Rewards:Clear()
  for i = 1, 10 do
    local button = api.RewardButton(i)
    for _, mark in pairs(button and button.tauracleMarks or {}) do mark:Hide() end
  end
end

function Rewards:Advise(announce)
  self:Clear()
  if not ns.Features:IsOn("rewardHighlight") then return end
  local links = api.QuestChoiceLinks()
  if #links < 2 then return end
  local questId = api.QuestId()
  local advice = ns.Facade.Gear:AdviseRewards(questId, links)
  local guide = Rewards.GuidePick(questId, #links)
  ns.CombatQueue:Run(function()
    for _, u in ipairs(advice.upgrades) do self:Mark(u.index, u.fromLevel and "later" or "upgrade") end
    for _, index in ipairs(advice.trinkets) do self:Mark(index, "trinket") end
    if advice.vendor then self:Mark(advice.vendor, "vendor") end
    if guide then self:Mark(guide, "guide") end
  end)
  if not announce then return end
  if guide and guide ~= advice.best then
    ns.Notices:Say(string.format("Tauracle: the route's guide takes reward %d, %s", guide, api.ItemName(links[guide]) or "?"))
  end
  if advice.best then
    local from = advice.bestFrom and (", an upgrade from level " .. advice.bestFrom) or ""
    ns.Notices:Say(string.format("Tauracle: take reward %d, %s%s", advice.best, api.ItemName(links[advice.best]) or "?", from))
  elseif advice.vendor then
    ns.Notices:Say(string.format("Tauracle: no reward is an upgrade; reward %d, %s, sells for most", advice.vendor, api.ItemName(links[advice.vendor]) or "?"))
  end
end

function Rewards:OnQuestComplete() self:Advise(true) end

ns.Events:On("QUEST_DETAIL", function() Rewards:Advise(false) end)
ns.Events:On("QUEST_COMPLETE", function() Rewards:OnQuestComplete() end)
ns.Events:On("QUEST_FINISHED", function() Rewards:Clear() end)
ns.Features:OnChange("rewardHighlight", function() Rewards:Clear() end)

ns.Rewards = Rewards
ns.Boot:Step("Features\\Gear\\Rewards.lua")
