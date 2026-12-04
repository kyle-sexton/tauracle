local _, ns = ...

local api = ns.ClientApi

local TOP, GAP, BUTTONS = 44, 12, 40
local CAP = 0.7
local PAD = 6
local INSET = 20

local Dialog = {}
Dialog.__index = Dialog

function Dialog.Size(content, screen, around)
  local fixed = around or (TOP + GAP + BUTTONS)
  local cap = screen and math.floor(screen * CAP)
  if cap and fixed + content > cap then return { height = cap, view = cap - fixed, scroll = true } end
  return { height = fixed + content, view = content, scroll = false }
end

function Dialog.Stack(rows)
  local offsets, y = {}, 0
  for i, row in ipairs(rows) do
    if row.shown then
      offsets[i] = y
      y = y + row.height
    else
      offsets[i] = false
    end
  end
  return offsets, y
end

function Dialog.New(name, title, width)
  width = width or 380
  local frame = api.CreateFrame("Frame", name, api.Global("UIParent"), "BackdropTemplate")
  frame:SetSize(width, 80)
  frame:SetPoint("CENTER")
  frame:SetFrameStrata("DIALOG")
  frame:SetToplevel(true)
  -- A solid ground, as the window's (the dialog texture let the window's text and buttons show through).
  frame:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", edgeSize = 24, insets = { left = 6, right = 6, top = 6, bottom = 6 } })
  frame:SetBackdropColor(0.05, 0.05, 0.05, 1)
  frame:SetMovable(true)
  frame:SetClampedToScreen(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", function(f) f:StartMoving() end)
  frame:SetScript("OnDragStop", function(f) f:StopMovingOrSizing() end)
  local heading = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  heading:SetPoint("TOP", 0, -16)
  heading:SetText(title)
  local scroll = api.CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 0, -TOP)
  scroll:SetPoint("TOPRIGHT", -28, -TOP)
  local content = api.CreateFrame("Frame", nil, scroll)
  content:SetSize(width - 28, 1)
  scroll:SetScrollChild(content)
  frame:Hide()
  return setmetatable({ frame = frame, scroll = scroll, content = content, width = width - 28 - 2 * INSET,
    rows = {}, buttons = 0 }, Dialog)
end

local function addRow(self, regions, height)
  local row = { regions = regions, height = height }
  self.rows[#self.rows + 1] = row
  return row
end

local function textHeight(fontString) return math.max(fontString:GetStringHeight() or 0, 14) end

-- Stacks the shown rows and sizes the frame to them.
local function layout(self)
  local rows = {}
  for i, row in ipairs(self.rows) do
    rows[i] = { shown = row.regions[1].region:IsShown() == true, height = row.height() }
  end
  local offsets, total = Dialog.Stack(rows)
  for i, row in ipairs(self.rows) do
    if offsets[i] then
      for _, r in ipairs(row.regions) do
        local y = type(r.y) == "function" and r.y() or r.y
        r.region:ClearAllPoints()
        r.region:SetPoint("TOPLEFT", self.content, "TOPLEFT", r.x, -(offsets[i] + y))
      end
    end
  end
  local size = Dialog.Size(total, api.ScreenHeight())
  self.content:SetHeight(math.max(total, 1))
  self.scroll:SetHeight(size.view)
  local bar = self.scroll.ScrollBar
  if type(bar) == "table" then bar:SetShown(size.scroll) end
  self.frame:SetHeight(size.height)
  self.scrolling = size.scroll
end

--- Stacks the shown rows and sizes the frame to them, now and again on the next frame: text set in the same frame as
--- it is measured, or while the dialog is hidden, can measure short until the game draws it, and a short row lets its
--- text run over the row below.
function Dialog:Layout()
  layout(self)
  self.frame:SetScript("OnUpdate", function(f)
    f:SetScript("OnUpdate", nil)
    layout(self)
  end)
end

--- Text, wrapped in full over as many lines as it needs; returns the font string so its text can change.
function Dialog:Text(text)
  local line = self.content:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  line:SetWidth(self.width)
  line:SetJustifyH("LEFT")
  line:SetJustifyV("TOP")
  line:SetWordWrap(true)
  line:SetText(text)
  addRow(self, { { region = line, x = INSET, y = 0 } }, function() return textHeight(line) + PAD end)
  return line
end

function Dialog:Dropdown(label, entries, onChange)
  local text = self.content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  text:SetText(label)
  local control = {}
  local dropdown = api.RadioDropdown(self.content, entries,
    function(value) return control.value == value end,
    function(value)
      control.value = value
      if onChange then onChange(value) end
    end)
  dropdown:SetWidth(200)
  function control.Get() return control.value end
  function control.Set(value)
    control.value = value
    if dropdown.GenerateMenu then dropdown:GenerateMenu() end
  end
  function control.Show(shown)
    text:SetShown(shown)
    dropdown:SetShown(shown)
  end
  addRow(self, { { region = text, x = INSET, y = 6 }, { region = dropdown, x = self.width + INSET - 200, y = 0 } },
    function() return 30 end)
  return control
end

function Dialog:Check(onClick)
  local check = api.CreateFrame("CheckButton", nil, self.content, "UICheckButtonTemplate")
  check:SetScript("OnClick", function(f) onClick(f:GetChecked() == true) end)
  local label = self.content:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  label:SetWidth(self.width - 30)
  label:SetJustifyH("LEFT")
  label:SetWordWrap(true)
  local description = self.content:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  description:SetWidth(self.width - 30)
  description:SetJustifyH("LEFT")
  description:SetJustifyV("TOP")
  description:SetWordWrap(true)
  local control = { label = label, description = description }
  function control.Get() return check:GetChecked() == true end
  function control.Set(checked, text, line)
    check:SetChecked(checked == true)
    label:SetText(text)
    description:SetText(line or "")
  end
  function control.Show(shown)
    check:SetShown(shown)
    label:SetShown(shown)
    description:SetShown(shown)
  end
  local function under() return 6 + textHeight(label) + 4 end
  addRow(self, { { region = check, x = INSET - 4, y = 0 }, { region = label, x = INSET + 26, y = 6 },
    { region = description, x = INSET + 26, y = under } }, function()
    local text = description:GetText()
    local body = (text and text ~= "") and (textHeight(description) + 4) or 0
    return math.max(26, 6 + textHeight(label)) + body + PAD
  end)
  return control
end

function Dialog:Button(text, onClick, anchor)
  local button = api.CreateFrame("Button", nil, self.frame, "UIPanelButtonTemplate")
  button:SetSize(110, 24)
  if anchor == "right" then
    button:SetPoint("BOTTOMRIGHT", -20, 16)
  else
    button:SetPoint("BOTTOMLEFT", 20 + self.buttons * 120, 16)
  end
  button:SetText(text)
  button:SetScript("OnClick", onClick)
  self.buttons = self.buttons + 1
  return button
end

local asks = {}

function Dialog.Ask(name, title, text, yes, onAnswer)
  local d = asks[name]
  if not d then
    d = Dialog.New(name, title, 460)
    local answer = api.Protect(name, function(said)
      d:Hide()
      if d.onAnswer then d.onAnswer(said) end
    end)
    d.body = d:Text("")
    d.yes = d:Button("", function() answer(true) end)
    d:Button("Not now", function() answer(false) end)
    asks[name] = d
  end
  d.body:SetText(text)
  d.yes:SetText(yes)
  d.onAnswer = onAnswer
  d:Show()
  return d
end

function Dialog:Show()
  self:Layout()
  self.frame:Show()
  self.frame:Raise()
end
function Dialog:Hide() self.frame:Hide() end
function Dialog:IsShown() return self.frame:IsShown() end

ns.Dialog = Dialog
ns.Boot:Step("Display\\Dialog.lua")
