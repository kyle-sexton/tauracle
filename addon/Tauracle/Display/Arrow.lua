-- The route arrow: a movable arrow pointing at the route step with the distance in yards, as RestedXP's
-- (RXPGuides map.lua DrawArrow). It redraws ten times a second while shown and fades out where the game gives
-- no direction (another continent, an instance). The art is RestedXP's, copied by tools/vendor.mjs.
local _, ns = ...

local api = ns.ClientApi

local Arrow = { interval = 0.1, elapsed = 0 }
local TEXTURE = "Interface\\AddOns\\Tauracle\\Vendor\\Textures\\arrow"

function Arrow:Draw()
  local t = self.target
  local rotation, yards
  if t.instance then
    rotation, yards = api.WorldVectorAt(t.instance, t.x, t.y)
  else
    rotation, yards = api.WorldVector(t.uiMapId, t.x, t.y)
  end
  if not rotation or self.covered then
    self.frame:SetAlpha(0)
    return
  end
  self.frame:SetAlpha(1)
  self.frame.arrow:SetRotation(rotation)
  self.frame.text:SetText(string.format("%d yd", math.floor(yards)))
end

local function build()
  local frame = api.CreateFrame("Frame", "TauracleArrow", api.Global("UIParent"))
  frame:SetSize(40, 40)
  if not frame:IsUserPlaced() then frame:SetPoint("TOP", api.Global("UIParent"), "TOP", 0, -150) end
  frame:SetMovable(true)
  frame:SetClampedToScreen(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", function(f) f:StartMoving() end)
  frame:SetScript("OnDragStop", function(f) f:StopMovingOrSizing() end)
  frame.arrow = frame:CreateTexture(nil, "OVERLAY")
  frame.arrow:SetAllPoints()
  frame.arrow:SetTexture(TEXTURE)
  frame.text = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  frame.text:SetPoint("TOP", frame, "BOTTOM", 0, -2)
  frame:SetScript("OnUpdate", function(_, elapsed)
    Arrow.elapsed = Arrow.elapsed + elapsed
    if Arrow.elapsed < Arrow.interval or not Arrow.target then return end
    Arrow.elapsed = 0
    Arrow:Draw()
  end)
  return frame
end

--- Points the arrow at { uiMapId, x, y } (0..1 on that map) or at a world point { instance, x, y } (yards); nil
--- hides it.
function Arrow:SetTarget(point)
  self.target = point
  if not point then
    if self.frame then self.frame:Hide() end
    return
  end
  self.frame = self.frame or build()
  self.frame:Show()
  self:Draw()
end

--- Hides the arrow while the Tauracle window is open (its distance drew over the window), and shows it again after.
function Arrow:Cover(covered)
  self.covered = covered
  if self.frame and self.target then self:Draw() end
end

ns.Arrow = Arrow
ns.Boot:Step("Display\\Arrow.lua")
