-- A small movable dialog: a title, then rows (text lines, labelled dropdowns and switches) top to bottom, and
-- buttons along the bottom. Rows can share space: Cursor() returns the next row's place and Cursor(y) moves back to
-- it, so pages of rows shown one at a time stack in one area; the dialog is as tall as its longest page. The wizard
-- (Features/Onboarding/Wizard.lua) builds one; callers show it out of combat.
local _, ns = ...

local api = ns.ClientApi

local ROW = 30

local Dialog = {}
Dialog.__index = Dialog

function Dialog.New(name, title, width)
  local frame = api.CreateFrame("Frame", name, api.Global("UIParent"), "BackdropTemplate")
  frame:SetSize(width or 380, 80)
  frame:SetPoint("CENTER")
  frame:SetFrameStrata("DIALOG")
  frame:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background", edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", edgeSize = 24, insets = { left = 6, right = 6, top = 6, bottom = 6 } })
  frame:SetMovable(true)
  frame:SetClampedToScreen(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", function(f) f:StartMoving() end)
  frame:SetScript("OnDragStop", function(f) f:StopMovingOrSizing() end)
  local heading = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  heading:SetPoint("TOP", 0, -16)
  heading:SetText(title)
  frame:Hide()
  return setmetatable({ frame = frame, y = -44, bottom = -44, buttons = 0 }, Dialog)
end

local function grow(self, height)
  self.y = self.y - height
  if self.y < self.bottom then
    self.bottom = self.y
    self.frame:SetHeight(-self.y + 50)
  end
end

function Dialog:Cursor(y)
  if y then self.y = y end
  return self.y
end

--- Text over `lines` lines (default one); returns the font string so its text can change.
function Dialog:Text(text, lines)
  local line = self.frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  line:SetPoint("TOPLEFT", 20, self.y)
  line:SetPoint("RIGHT", -20, 0)
  line:SetJustifyH("LEFT")
  line:SetJustifyV("TOP")
  line:SetText(text)
  grow(self, 20 * (lines or 1))
  return line
end

--- A labelled dropdown over entries { { label, value } }; onChange(value), when given, runs on each pick. Returns
--- a control with Get(), Set(value) and Show(shown).
function Dialog:Dropdown(label, entries, onChange)
  local text = self.frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  text:SetPoint("TOPLEFT", 20, self.y - 6)
  text:SetText(label)
  local control = {}
  local dropdown = api.RadioDropdown(self.frame, entries,
    function(value) return control.value == value end,
    function(value)
      control.value = value
      if onChange then onChange(value) end
    end)
  dropdown:SetWidth(200)
  dropdown:SetPoint("TOPRIGHT", -20, self.y)
  function control.Get() return control.value end
  function control.Set(value)
    control.value = value
    if dropdown.GenerateMenu then dropdown:GenerateMenu() end
  end
  function control.Show(shown)
    text:SetShown(shown)
    dropdown:SetShown(shown)
  end
  grow(self, ROW)
  return control
end

--- A switch with a label and a one-line description under it; onClick(checked) runs on each click. Returns a
--- control with Get(), Set(checked, label, description) and Show(shown).
function Dialog:Check(onClick)
  local check = api.CreateFrame("CheckButton", nil, self.frame, "UICheckButtonTemplate")
  check:SetPoint("TOPLEFT", 16, self.y)
  check:SetScript("OnClick", function(f) onClick(f:GetChecked() == true) end)
  local label = self.frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  label:SetPoint("LEFT", check, "RIGHT", 4, 0)
  local description = self.frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  description:SetPoint("TOPLEFT", 46, self.y - 26)
  description:SetPoint("RIGHT", -20, 0)
  description:SetJustifyH("LEFT")
  description:SetWordWrap(false)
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
  grow(self, ROW + 14)
  return control
end

--- A button along the bottom, left to right; anchor "right" places it from the right edge instead.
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

function Dialog:Show() self.frame:Show() end
function Dialog:Hide() self.frame:Hide() end
function Dialog:IsShown() return self.frame:IsShown() end

ns.Dialog = Dialog
ns.Boot:Step("Display\\Dialog.lua")
