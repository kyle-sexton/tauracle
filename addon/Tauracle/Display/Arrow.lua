-- The route arrow: a small arrow pointing at the route step, labelled with the step and the distance ("Step 107 · 88 yd"),
-- as RestedXP's (RXPGuides map.lua DrawArrow). It sits under the step frame (Display/RouteLine.lua) and moves with it;
-- within ARRIVED yards it shows a check mark and "here" instead of pointing. It redraws ten times a second while shown
-- and fades out where the game gives no direction (another continent, an instance). The art is RestedXP's, copied by
-- tools/vendor.mjs.
local _, ns = ...

local api = ns.ClientApi

local Arrow = { interval = 0.1, elapsed = 0, SIZE = 28, ARRIVED = 10 }
local TEXTURE = "Interface\\AddOns\\Tauracle\\Vendor\\Textures\\arrow"
local CHECK = "Interface\\Buttons\\UI-CheckBox-Check"

--- The label under the arrow: "<step> · <n> yd", "<step> · here" within ARRIVED yards; no step part when `step` is nil.
function Arrow.Label(step, yards)
  local distance = yards < Arrow.ARRIVED and "here" or string.format("%d yd", math.floor(yards))
  return step and (step .. " \194\183 " .. distance) or distance
end

function Arrow:Draw()
  local t = self.target
  local rotation, yards
  if t.instance then
    rotation, yards = api.WorldVectorAt(t.instance, t.x, t.y)
  else
    rotation, yards = api.WorldVector(t.uiMapId, t.x, t.y)
  end
  if not rotation or self.covered or self.held then
    self.frame:SetAlpha(0)
    return
  end
  self.frame:SetAlpha(1)
  local arrived = yards < Arrow.ARRIVED
  if arrived ~= self.frame.arrived then
    self.frame.arrived = arrived
    self.frame.arrow:SetTexture(arrived and CHECK or TEXTURE)
  end
  self.frame.arrow:SetRotation(arrived and 0 or rotation)
  -- A ghost's arrow points at the corpse or a spirit healer, not the step.
  local ghost = api.PlayerGhost and api.PlayerGhost()
  self.frame.text:SetText(Arrow.Label(not ghost and self.stepLabel or nil, yards))
end

-- Under the step frame when there is one; the arrow is not dragged on its own.
local function place(frame)
  local parent, line = api.Global("UIParent"), ns.RouteLine and ns.RouteLine.frame
  frame:ClearAllPoints()
  if line then
    frame:SetPoint("TOP", line, "BOTTOM", 0, -4)
  else
    frame:SetPoint("TOP", parent, "TOP", 0, -150)
  end
end

local function build()
  local frame = api.CreateFrame("Frame", "TauracleArrow", api.Global("UIParent"))
  frame:SetSize(Arrow.SIZE, Arrow.SIZE)
  frame:SetUserPlaced(false)
  place(frame)
  frame:EnableMouse(false)
  frame.arrow = frame:CreateTexture(nil, "OVERLAY")
  frame.arrow:SetAllPoints()
  frame.arrow:SetTexture(TEXTURE)
  frame.arrived = false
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
  if not self.frame then
    self.frame = build()
  elseif not self.placed and ns.RouteLine and ns.RouteLine.frame then
    place(self.frame)
  end
  self.placed = ns.RouteLine ~= nil and ns.RouteLine.frame ~= nil
  self.frame:Show()
  self:Draw()
end

--- Hides the arrow while the Tauracle window is open (its distance drew over the window), and shows it again after.
function Arrow:Cover(covered)
  self.covered = covered
  if self.frame and self.target then self:Draw() end
end

--- Hides the arrow while held (the step frame hidden in combat), apart from the window's cover.
function Arrow:Hold(held)
  self.held = held
  if self.frame and self.target then self:Draw() end
end

ns.Arrow = Arrow
ns.Boot:Step("Display\\Arrow.lua")
