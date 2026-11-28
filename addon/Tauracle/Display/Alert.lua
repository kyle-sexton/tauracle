local _, ns = ...

local api = ns.ClientApi
local GLOW = "Interface\\FullScreenTextures\\LowHealth"
local HOLD, FADE = 3, 1.5

local Alert = {}

local function build(self)
  if self.frame then return self.frame end
  local parent = api.Global("UIParent")
  local glow = api.CreateFrame("Frame", nil, parent)
  glow:SetAllPoints(parent)
  glow:SetFrameStrata("FULLSCREEN_DIALOG")
  glow.texture = glow:CreateTexture(nil, "BACKGROUND")
  glow.texture:SetTexture(GLOW)
  glow.texture:SetBlendMode("ADD")
  glow.texture:SetAllPoints(glow)
  glow:Hide()
  local frame = api.CreateFrame("Frame", nil, parent)
  frame:SetSize(800, 90)
  frame:SetPoint("TOP", parent, "TOP", 0, -160)
  frame:SetFrameStrata("FULLSCREEN_DIALOG")
  frame.text = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
  frame.text:SetPoint("TOP", frame, "TOP")
  frame.text:SetWidth(800)
  frame.text:SetTextColor(1, 0.2, 0.2)
  frame:Hide()
  frame:SetScript("OnUpdate", function(f, elapsed)
    f.age = f.age + elapsed
    local alpha = f.age < HOLD and 1 or math.max(0, 1 - (f.age - HOLD) / FADE)
    f:SetAlpha(alpha)
    if not Alert.bound then glow:SetAlpha(alpha * 0.8) end
    if alpha <= 0 then
      f:Hide()
      if not Alert.bound then glow:Hide() end
    end
  end)
  self.frame, self.glow = frame, glow
  return frame
end

function Alert:Show(text)
  local frame = build(self)
  frame.text:SetText(text)
  frame.age = 0
  frame:SetAlpha(1)
  frame:Show()
  if not self.bound then
    self.glow:SetAlpha(0.8)
    self.glow:Show()
  end
end

function Alert:BindHealth(fraction)
  if not api.HealthAlphaSupported() then return false end
  build(self)
  self.bound = true
  self.glow:SetAlpha(api.HealthAlpha(fraction))
  self.glow:Show()
  return true
end

function Alert:Unbind()
  if not self.bound then return end
  self.bound = false
  self.glow:Hide()
end

ns.Alert = Alert
ns.Boot:Step("Display\\Alert.lua")
