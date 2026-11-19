-- When a quest offers a choice of rewards, highlight the one the plan prefers. It never selects it:
-- the player clicks the reward and the Complete button.
local _, ns = ...

local api = ns.ClientApi

local Rewards = {}

function Rewards:Mark(index)
  local button = api.RewardButton(index)
  if not button then return end
  if not button.tauracleGlow then
    local glow = button:CreateTexture(nil, "OVERLAY")
    glow:SetTexture("Interface\\Buttons\\CheckButtonHilight")
    glow:SetBlendMode("ADD")
    glow:SetAllPoints()
    button.tauracleGlow = glow
  end
  button.tauracleGlow:Show()
end

function Rewards:Clear()
  for i = 1, 10 do
    local button = api.RewardButton(i)
    if button and button.tauracleGlow then button.tauracleGlow:Hide() end
  end
end

function Rewards:OnQuestComplete()
  self:Clear()
  if not ns.Features:IsOn("rewardHighlight") then return end
  local links = api.QuestChoiceLinks()
  if #links < 2 then return end
  local pick = ns.Facade.Gear:ChooseReward(api.QuestId(), links)
  if not pick then return end
  ns.CombatQueue:Run(function() self:Mark(pick.index) end)
  api.Print(string.format("Tauracle: take reward %d, %s", pick.index, api.ItemName(links[pick.index]) or "?"))
end

ns.Events:On("QUEST_COMPLETE", function() Rewards:OnQuestComplete() end)
ns.Features:OnChange("rewardHighlight", function() Rewards:Clear() end)

ns.Rewards = Rewards
ns.Boot:Step("Features\\Gear\\Rewards.lua")
