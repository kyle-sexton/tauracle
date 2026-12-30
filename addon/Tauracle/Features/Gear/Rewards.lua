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
    for _, mark in pairs(button and button.tauracleMarks or {}) do
      mark:Hide()
    end
  end
end

local function unscored(advice)
  local open = {}
  for _, list in ipairs({ advice.unsettled or {}, advice.trinkets }) do
    for _, index in ipairs(list) do
      open[#open + 1] = index
    end
  end
  table.sort(open)
  if #open == 0 then return nil end
  return "the score does not settle " .. table.concat(open, " and ") .. " (hover to see why)"
end

local function allLoaded(links, count)
  for i = 1, count do
    if not (links[i] and api.ItemLoaded(links[i])) then return false end
  end
  return true
end

local function markRewards(self, advice, guide)
  ns.CombatQueue:Run(function()
    for _, u in ipairs(advice.upgrades) do
      self:Mark(u.index, u.fromLevel and "later" or "upgrade")
    end
    for _, index in ipairs(advice.trinkets) do
      self:Mark(index, "trinket")
    end
    if advice.vendor then self:Mark(advice.vendor, "vendor") end
    if guide then self:Mark(guide, "guide") end
  end)
end

local function announceRewards(advice, links, guide)
  local open = unscored(advice)
  if guide and guide ~= advice.best then
    ns.Notices:Say(
      string.format("Tauracle: the route's guide takes reward %d, %s", guide, api.ItemName(links[guide]) or "?")
    )
  end
  if advice.best then
    local from = advice.bestFrom and (", an upgrade from level " .. advice.bestFrom) or ""
    local train = advice.bestTrain and ("; train " .. advice.bestTrain .. " first") or ""
    ns.Notices:Say(
      string.format(
        "Tauracle: take reward %d, %s%s%s%s",
        advice.best,
        api.ItemName(links[advice.best]) or "?",
        from,
        train,
        open and "; " .. open or ""
      )
    )
  elseif advice.vendor or open then
    local none = open and "no reward scores as an upgrade, but " .. open or "no reward is an upgrade"
    local sale = advice.vendor
      and string.format("; reward %d, %s, sells for most", advice.vendor, api.ItemName(links[advice.vendor]) or "?")
    ns.Notices:Say("Tauracle: " .. none .. (sale or ""))
  end
end

function Rewards:Advise(announce)
  self:Clear()
  self.loading = nil
  if not ns.Features:IsOn("rewardHighlight") then return end
  local links, count = api.QuestChoiceLinks(), api.QuestChoices()
  if count < 2 then return end
  if not allLoaded(links, count) then
    self.loading = { announce = announce }
    return
  end
  local questId = api.QuestId()
  local advice = ns.Facade.Gear:AdviseRewards(questId, links)
  local guide = Rewards.GuidePick(questId, #links)
  markRewards(self, advice, guide)
  if announce then announceRewards(advice, links, guide) end
end

function Rewards:Resume()
  if self.loading then self:Advise(self.loading.announce) end
end

function Rewards:OnQuestComplete() self:Advise(true) end

ns.Events:On("QUEST_DETAIL", function() Rewards:Advise(false) end)
ns.Events:On("QUEST_COMPLETE", function() Rewards:OnQuestComplete() end)
ns.Events:On("QUEST_FINISHED", function()
  Rewards.loading = nil
  Rewards:Clear()
end)
ns.Events:On("GET_ITEM_INFO_RECEIVED", function() Rewards:Resume() end)
ns.Events:On("QUEST_ITEM_UPDATE", function() Rewards:Resume() end)
ns.Features:OnChange("rewardHighlight", function() Rewards:Clear() end)

ns.Rewards = Rewards
ns.Boot:Step("Features\\Gear\\Rewards.lua")
