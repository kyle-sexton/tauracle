-- The options canvas (Features/Options/Service.lua registers it under the game's AddOns settings): a switch per
-- feature, the goal dropdown, "Run setup again", "Set up combat again" and the data dates. It shows the service's model and hands each
-- change back; it refreshes from the model each time it opens.
local _, ns = ...

local api = ns.ClientApi

local ROW = 26

local Panel = { checks = {} }

local function checkbox(parent, y, label, onClick)
  local check = api.CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
  check:SetPoint("TOPLEFT", 16, y)
  check:SetScript("OnClick", function(self) onClick(self:GetChecked() == true) end)
  local text = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  text:SetPoint("LEFT", check, "RIGHT", 4, 0)
  text:SetText(label)
  return check
end

local function line(parent, y, text)
  local fontString = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  fontString:SetPoint("TOPLEFT", 20, y)
  fontString:SetText(text)
  return fontString
end

--- Shows the model's switches, goal and dates.
function Panel:Refresh(model)
  for i, feature in ipairs(model.features) do self.checks[i]:SetChecked(feature.on) end
  if self.goal.GenerateMenu then self.goal:GenerateMenu() end
  self.dateLine:SetText("Research as of: " .. (model.researchAsOf or "not in the plan"))
  self.refreshLine:SetText("Last refresh: " .. (model.lastRun or "not yet"))
end

--- Builds the canvas for a service (Options): returns its frame.
function Panel:Build(service)
  local frame = api.CreateFrame("Frame", "TauracleOptions", api.Global("UIParent"))
  local model = service:Model()
  local heading = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  heading:SetPoint("TOPLEFT", 16, -16)
  heading:SetText("Tauracle")
  local y = -48
  for i, feature in ipairs(model.features) do
    self.checks[i] = checkbox(frame, y, feature.label, function(on) service:Toggle(feature.name, on) end)
    y = y - ROW
  end
  y = y - 8
  local goalText = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  goalText:SetPoint("TOPLEFT", 20, y - 6)
  goalText:SetText("Goal")
  self.goal = api.RadioDropdown(frame, model.goals,
    function(value) return service:Model().goal == value end,
    function(value) service:SetGoal(value) end)
  self.goal:SetWidth(200)
  self.goal:SetPoint("TOPLEFT", 120, y)
  y = y - ROW - 8
  local button = api.CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  button:SetSize(140, 24)
  button:SetPoint("TOPLEFT", 20, y)
  button:SetText("Run setup again")
  button:SetScript("OnClick", function() service:RunSetupAgain() end)
  local combat = api.CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  combat:SetSize(180, 24)
  combat:SetPoint("TOPLEFT", 170, y)
  combat:SetText("Set up combat again")
  combat:SetScript("OnClick", function() service:CombatSetupAgain() end)
  y = y - ROW - 8
  self.dateLine = line(frame, y, "")
  self.refreshLine = line(frame, y - 20, "")
  frame:SetScript("OnShow", function() Panel:Refresh(service:Model()) end)
  self.frame = frame
  return frame
end

ns.OptionsPanel = Panel
ns.Boot:Step("Display\\OptionsPanel.lua")
