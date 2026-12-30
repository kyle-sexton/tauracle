local _, ns = ...

local api = ns.ClientApi

local Arrow = { interval = 0.1, elapsed = 0, SIZE = 28, ARRIVED = 10, FOLLOW = 1, followed = 0 }
local TEXTURE = "Interface\\AddOns\\Tauracle\\Vendor\\Textures\\arrow"
local CHECK = "Interface\\Buttons\\UI-CheckBox-Check"

local LEGS = {
  crossing = "Next zone",
  dock = "Dock",
  flight = "Flight master",
  cave = "Cave entrance",
  corpse = "Corpse",
  healer = "Spirit healer",
}

function Arrow.Label(step, yards, area, mark, leg)
  local d = string.format("%d yd", math.floor(yards))
  if leg and leg.kind ~= "step" then
    if leg.kind == "crossing" and yards < Arrow.ARRIVED then return "Cross into " .. (leg.name or "the next zone") end
    return (leg.name or LEGS[leg.kind] or leg.kind) .. " \194\183 " .. d
  end
  local distance = (area and "in area")
    or (mark == "sight" and "in sight")
    or (mark ~= "trail" and yards < Arrow.ARRIVED and "here")
    or d
  return step and (step .. " \194\183 " .. distance) or distance
end

local function targetVector(t)
  if t.instance then return api.WorldVectorAt(t.instance, t.x, t.y) end
  return api.WorldVector(t.uiMapId, t.x, t.y)
end

local function isArrived(t, yards)
  return yards < Arrow.ARRIVED and not t.trail and not t.sight and not (t.leg and t.leg.kind ~= "step")
end

local function targetMark(t)
  if t.sight then return "sight" end
  if t.trail then return "trail" end
  return nil
end

local function updateIcon(frame, arrived, rotation)
  if arrived ~= frame.arrived then
    frame.arrived = arrived
    if frame.arrow:SetTexture(arrived and CHECK or TEXTURE) == false then frame.arrow:SetTexture(TEXTURE) end
  end
  frame.arrow:SetRotation(arrived and 0 or rotation)
end

function Arrow:Draw()
  if self.covered and self.coverFrame and not self.coverFrame:IsShown() then self.covered = false end
  if self.covered or self.held or (api.OnTaxi and api.OnTaxi()) then
    self.frame:SetAlpha(0)
    return
  end
  local t = self.target
  local rotation, yards = targetVector(t)
  if not rotation then
    self.frame:SetAlpha(0)
    return
  end
  self.frame:SetAlpha(1)
  updateIcon(self.frame, isArrived(t, yards), rotation)
  local ghost = api.PlayerGhost and api.PlayerGhost()
  self.frame.text:SetText(Arrow.Label(not ghost and self.stepLabel or nil, yards, t.area, targetMark(t), t.leg))
end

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
  frame:SetMovable(true)
  frame:SetUserPlaced(false)
  frame:SetMovable(false)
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
    Arrow.followed = Arrow.followed + Arrow.elapsed
    Arrow.elapsed = 0
    if Arrow.follow and Arrow.followed >= Arrow.FOLLOW then
      Arrow.followed = 0
      Arrow.follow()
      if not Arrow.target then return end
    end
    Arrow:Draw()
  end)
  return frame
end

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

function Arrow:Cover(covered, frame)
  self.covered, self.coverFrame = covered, covered and frame or nil
  if self.frame and self.target then self:Draw() end
end

function Arrow:Hold(held)
  self.held = held
  if self.frame and self.target then self:Draw() end
end

ns.Arrow = Arrow
ns.Boot:Step("Display\\Arrow.lua")
