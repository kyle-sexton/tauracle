-- The options canvas, listed under the game's AddOns settings only when AceConfig-3.0 did not load
-- (Features/Options/Service.lua): the "Change settings for" choice, a switch per option (with "(this character)"
-- and a "Use account setting" button while this character overrides it), the goal dropdown, the view model's
-- menu-wide actions (Display/Options.lua) and the data dates. It shows the service's model and hands each change
-- back; it redraws from the model after each change and each time it opens, on All characters.
local _, ns = ...

local api = ns.ClientApi

local ROW = 26

local Panel = { checks = {}, labels = {}, useAccount = {} }

local function checkbox(parent, y, onClick)
  local check = api.CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
  check:SetPoint("TOPLEFT", 16, y)
  check:SetScript("OnClick", function(self) onClick(self:GetChecked() == true) end)
  local text = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  text:SetPoint("LEFT", check, "RIGHT", 4, 0)
  return check, text
end

local function line(parent, y, text)
  local fontString = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  fontString:SetPoint("TOPLEFT", 20, y)
  fontString:SetText(text)
  return fontString
end

local function button(parent, x, y, width, text, onClick)
  local b = api.CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(width, 24)
  b:SetPoint("TOPLEFT", x, y)
  b:SetText(text)
  b:SetScript("OnClick", onClick)
  return b
end

--- Every switch of the model's groups, in menu order; this fallback canvas has no list widget for a set option.
local function options(model)
  local list = {}
  for _, group in ipairs(model.groups) do
    for _, o in ipairs(group.options) do
      if o.kind == nil then list[#list + 1] = o end
    end
  end
  return list
end

--- Shows the model's target, switches, overrides, goal and dates.
function Panel:Refresh(model)
  if self.target.GenerateMenu then self.target:GenerateMenu() end
  for i, o in ipairs(options(model)) do
    self.checks[i]:SetChecked(o.value == true)
    self.labels[i]:SetText(o.note and (o.label .. " " .. o.note) or o.label)
    if o.useAccount then self.useAccount[i]:Show() else self.useAccount[i]:Hide() end
  end
  if self.goal.GenerateMenu then self.goal:GenerateMenu() end
  self.dateLine:SetText("Research as of: " .. (model.researchAsOf or "not in the plan"))
  self.refreshLine:SetText("Last refresh: " .. (model.lastRun or "not yet"))
end

--- Builds the canvas for a service (Options): returns its frame.
function Panel:Build(service)
  local frame = api.CreateFrame("Frame", "TauracleOptions", api.Global("UIParent"))
  local function changed(fn)
    return function(...)
      fn(...)
      Panel:Refresh(service:PanelModel())
    end
  end
  local model = service:PanelModel()
  local heading = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  heading:SetPoint("TOPLEFT", 16, -16)
  heading:SetText("Tauracle")
  local y = -48
  local targetText = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  targetText:SetPoint("TOPLEFT", 20, y - 6)
  targetText:SetText(model.target.label)
  self.target = api.RadioDropdown(frame, model.target.choices,
    function(value) return service:PanelModel().target.value == value end,
    changed(function(value) service[model.target.method](service, value) end))
  self.target:SetWidth(200)
  self.target:SetPoint("TOPLEFT", 160, y)
  y = y - ROW - 8
  for i, o in ipairs(options(model)) do
    self.checks[i], self.labels[i] = checkbox(frame, y, changed(function(on) service:Set(o.key, on) end))
    self.useAccount[i] = button(frame, 420, y, 160, "Use account setting", changed(function() service:UseAccount(o.key) end))
    y = y - ROW
  end
  y = y - 8
  local goalText = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  goalText:SetPoint("TOPLEFT", 20, y - 6)
  goalText:SetText("Goal")
  self.goal = api.RadioDropdown(frame, model.goals,
    function(value) return service:PanelModel().goal == value end,
    function(value) service:SetGoal(value) end)
  self.goal:SetWidth(200)
  self.goal:SetPoint("TOPLEFT", 120, y)
  y = y - ROW - 8
  for i, action in ipairs(model.actions) do
    button(frame, 20 + (i - 1) * 170, y, 160, action.label, changed(function() ns.OptionsView.Run(service, action) end))
  end
  y = y - ROW - 8
  self.dateLine = line(frame, y, "")
  self.refreshLine = line(frame, y - 20, "")
  frame:SetScript("OnShow", function()
    service:ResetTarget()
    Panel:Refresh(service:PanelModel())
  end)
  self.frame = frame
  return frame
end

ns.OptionsPanel = Panel
ns.Boot:Step("Display\\OptionsPanel.lua")
