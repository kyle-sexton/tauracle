-- A small movable dialog: a title, then rows (text lines and labelled dropdowns) top to bottom, and buttons
-- along the bottom. The wizard (Features/Onboarding/Wizard.lua) builds one; callers show it out of combat.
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
  return setmetatable({ frame = frame, y = -44, buttons = 0 }, Dialog)
end

local function grow(self, height)
  self.y = self.y - height
  self.frame:SetHeight(-self.y + 50)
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

--- A labelled dropdown over entries { { label, value } }; returns a control with Get() and Set(value).
function Dialog:Dropdown(label, entries)
  local text = self.frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  text:SetPoint("TOPLEFT", 20, self.y - 6)
  text:SetText(label)
  local control = {}
  local dropdown = api.RadioDropdown(self.frame, entries,
    function(value) return control.value == value end,
    function(value) control.value = value end)
  dropdown:SetWidth(200)
  dropdown:SetPoint("TOPRIGHT", -20, self.y)
  function control.Get() return control.value end
  function control.Set(value)
    control.value = value
    if dropdown.GenerateMenu then dropdown:GenerateMenu() end
  end
  grow(self, ROW)
  return control
end

--- A button along the bottom, left to right.
function Dialog:Button(text, onClick)
  local button = api.CreateFrame("Button", nil, self.frame, "UIPanelButtonTemplate")
  button:SetSize(110, 24)
  button:SetPoint("BOTTOMLEFT", 20 + self.buttons * 120, 16)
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
