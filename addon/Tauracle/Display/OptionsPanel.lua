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

local function button(parent, spec)
  local b = api.CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(spec.width, 24)
  b:SetPoint("TOPLEFT", spec.x, spec.y)
  b:SetText(spec.text)
  b:SetScript("OnClick", spec.onClick)
  return b
end

local function options(model)
  local list = {}
  for _, group in ipairs(model.groups) do
    for _, o in ipairs(group.options) do
      if o.kind == nil then list[#list + 1] = o end
    end
  end
  return list
end

function Panel:Refresh(model)
  if self.target.GenerateMenu then self.target:GenerateMenu() end
  for i, o in ipairs(options(model)) do
    self.checks[i]:SetChecked(o.value == true)
    self.labels[i]:SetText(o.note and (o.label .. " " .. o.note) or o.label)
    if o.useAccount then
      self.useAccount[i]:Show()
    else
      self.useAccount[i]:Hide()
    end
  end
  if self.goal.GenerateMenu then self.goal:GenerateMenu() end
  self.dateLine:SetText("Research as of: " .. (model.researchAsOf or "not in the plan"))
  self.refreshLine:SetText("Last refresh: " .. (model.lastRun or "not yet"))
end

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
  self.target = api.RadioDropdown(
    frame,
    model.target.choices,
    function(value) return service:PanelModel().target.value == value end,
    changed(function(value) service[model.target.method](service, value) end)
  )
  self.target:SetWidth(200)
  self.target:SetPoint("TOPLEFT", 160, y)
  y = y - ROW - 8
  for i, o in ipairs(options(model)) do
    self.checks[i], self.labels[i] = checkbox(frame, y, changed(function(on) service:Set(o.key, on) end))
    self.useAccount[i] = button(frame, {
      x = 420,
      y = y,
      width = 160,
      text = "Use account setting",
      onClick = changed(function() service:UseAccount(o.key) end),
    })
    y = y - ROW
  end
  y = y - 8
  local goalText = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  goalText:SetPoint("TOPLEFT", 20, y - 6)
  goalText:SetText("Goal")
  self.goal = api.RadioDropdown(
    frame,
    model.goals,
    function(value) return service:PanelModel().goal == value end,
    function(value) service:SetGoal(value) end
  )
  self.goal:SetWidth(200)
  self.goal:SetPoint("TOPLEFT", 120, y)
  y = y - ROW - 8
  for i, action in ipairs(model.actions) do
    button(frame, {
      x = 20 + (i - 1) * 170,
      y = y,
      width = 160,
      text = action.label,
      onClick = changed(function() ns.OptionsView.Run(service, action) end),
    })
  end
  y = y - ROW - 8
  self.dateLine = line(frame, y, "")
  self.refreshLine = line(frame, y - 20, "")
  line(frame, y - 48, model.credit)
  frame:SetScript("OnShow", function()
    service:ResetTarget()
    Panel:Refresh(service:PanelModel())
  end)
  self.frame = frame
  return frame
end

ns.OptionsPanel = Panel
ns.Boot:Step("Display\\OptionsPanel.lua")
