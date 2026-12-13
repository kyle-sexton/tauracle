local _, ns = ...

local api = ns.ClientApi
local LINES = 12

local panel

local function render()
  if not panel then
    panel = api.CreateFrame("Frame", "TauracleTalentPlan", api.Global("UIParent"), "BackdropTemplate")
    panel:SetSize(260, 40 + LINES * 14)
    panel:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    panel:SetBackdropColor(0, 0, 0, 0.85)
    panel.title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    panel.title:SetPoint("TOPLEFT", 10, -10)
    panel.title:SetText("Tauracle talent plan")
    panel.body = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.body:SetPoint("TOPLEFT", 10, -30)
    panel.body:SetJustifyH("LEFT")
    panel.spend = api.CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    panel.spend:SetSize(240, 22)
    panel.spend:SetPoint("BOTTOMLEFT", 10, 8)
    panel.spend:SetScript("OnClick", api.Protect("TalentSpend", function()
      ns.Facade.Talents:Spend("click")
      render()
    end))
  end
  local lines = ns.Facade.Talents:PlanLines(LINES)
  panel.body:SetText(#lines > 0 and table.concat(lines, "\n") or "No talent plan for this spec yet.")
  local action = ns.Facade.Talents:SpendAction()
  panel:SetHeight(40 + LINES * 14 + (action and 30 or 0))
  panel.spend:SetText(action and action.label or "")
  panel.spend:SetShown(action ~= nil)
  return panel
end

local function showBeside(talentFrame)
  if not ns.Features:IsOn("talentPlan") then return end
  ns.CombatQueue:Run(function()
    local frame = render()
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", talentFrame, "TOPRIGHT", 4, 0)
    frame.beside = talentFrame
    frame:Show()
    if not talentFrame.tauracleHidden then
      talentFrame:HookScript("OnHide", function() if frame.beside == talentFrame then frame:Hide() end end)
      talentFrame.tauracleHidden = true
    end
  end)
end

ns.TalentPanel = { Render = render }

local hooked = false
ns.Events:On("PLAYER_ENTERING_WORLD", function()
  if not hooked then
    hooked = true
    api.OnTalentFrameShow(showBeside)
  end
  ns.Facade.Training:Notify()
  ns.Facade.Talents:Notify()
end)
local levelPointUntold = false
local function tellLevelPoint()
  if levelPointUntold and ns.Facade.Talents:Notify() then levelPointUntold = false end
end
ns.Events:On("PLAYER_LEVEL_UP", function(level)
  ns.Facade.Training:Notify(level)
  levelPointUntold = true
  tellLevelPoint()
  api.After(1, tellLevelPoint)
end)
ns.Events:On("TRAIT_TREE_CURRENCY_INFO_UPDATED", tellLevelPoint)
ns.Events:On("LEARNED_SPELL_IN_SKILL_LINE", function() ns.Facade.Training:Notify() end)
local trainingQueued = false
local function queueTraining()
  if trainingQueued then return end
  trainingQueued = true
  api.After(0.5, function()
    trainingQueued = false
    ns.Facade.Training:Notify()
  end)
end
ns.Events:On("SPELLS_CHANGED", queueTraining)
ns.Events:On("SKILL_LINES_CHANGED", queueTraining)
ns.Features:OnChange("talentPlan", function()
  if not panel or not panel:IsShown() then return end
  if ns.Features:IsOn("talentPlan") then render() else panel:Hide() end
end)
ns.Events:On("CHARACTER_POINTS_CHANGED", function()
  if ns.Facade.Talents:Notify() then levelPointUntold = false end
  if panel and panel:IsShown() then render() end
end)
ns.Boot:Step("Features\\Talents\\Panel.lua")
