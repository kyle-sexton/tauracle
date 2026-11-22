-- The route arrow: a small arrow pointing at the route step, labelled with the step and the distance ("Step 107 · 88 yd"),
-- as RestedXP's (RXPGuides map.lua DrawArrow). It sits under the step frame (Display/RouteLine.lua) and moves with it;
-- within ARRIVED yards of the step it shows a check mark and "here" instead of pointing, and "in area" in place of the
-- distance while the player is inside an objective area (a target with `area`). A target on a travel leg (`leg`: a
-- zone crossing, dock, flight master or cave entrance, a ghost's corpse or spirit healer) names the leg and keeps
-- pointing: only the step is ever "here". It redraws ten times a second while shown
-- and fades out where the game gives no direction (another continent, an instance) and while the player is on a taxi. The art is RestedXP's, copied by
-- tools/vendor.mjs.
local _, ns = ...

local api = ns.ClientApi

local Arrow = { interval = 0.1, elapsed = 0, SIZE = 28, ARRIVED = 10, FOLLOW = 1, followed = 0 }
local TEXTURE = "Interface\\AddOns\\Tauracle\\Vendor\\Textures\\arrow"
local CHECK = "Interface\\Buttons\\UI-CheckBox-Check"

-- A travel leg's name on the arrow, by its kind (the guide plan's); a crossing or cave names its zone or cave.
local LEGS = { crossing = "Next zone", dock = "Dock", flight = "Flight master", cave = "Cave entrance", corpse = "Corpse",
  healer = "Spirit healer" }

--- The label under the arrow: "<step> · <n> yd", "<step> · here" within ARRIVED yards, "<step> · in area" when `area`;
--- no step part when `step` is nil. `mark` is a patrol's: "sight" says "in sight", "trail" keeps the distance (the
--- arrow leads along a walk, so a path point is never "here"). `leg` ({ kind, name? }, a kind other than "step") is
--- the travel leg the arrow points at: "<leg> · <n> yd" at any distance, and "Cross into <zone>" at a crossing.
function Arrow.Label(step, yards, area, mark, leg)
  local d = string.format("%d yd", math.floor(yards))
  if leg and leg.kind ~= "step" then
    if leg.kind == "crossing" and yards < Arrow.ARRIVED then return "Cross into " .. (leg.name or "the next zone") end
    return (leg.name or LEGS[leg.kind] or leg.kind) .. " \194\183 " .. d
  end
  local distance = (area and "in area") or (mark == "sight" and "in sight")
    or (mark ~= "trail" and yards < Arrow.ARRIVED and "here") or d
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
  -- The window's cover ends once its frame is gone, even if its OnHide never came.
  if self.covered and self.coverFrame and not self.coverFrame:IsShown() then self.covered = false end
  -- On a taxi the flight timer (Display/FlightTimer.lua) has the screen: the arrow's label drew over it.
  local flying = api.OnTaxi and api.OnTaxi()
  if not rotation or self.covered or self.held or flying then
    self.frame:SetAlpha(0)
    return
  end
  self.frame:SetAlpha(1)
  local arrived = yards < Arrow.ARRIVED and not t.trail and not t.sight and not (t.leg and t.leg.kind ~= "step")
  if arrived ~= self.frame.arrived then
    self.frame.arrived = arrived
    -- A check mark this client lacks falls back to the arrow, pointing up; the label still says "here".
    if self.frame.arrow:SetTexture(arrived and CHECK or TEXTURE) == false then self.frame.arrow:SetTexture(TEXTURE) end
  end
  self.frame.arrow:SetRotation(arrived and 0 or rotation)
  -- A ghost's arrow points at the corpse or a spirit healer, not the step.
  local ghost = api.PlayerGhost and api.PlayerGhost()
  self.frame.text:SetText(Arrow.Label(not ghost and self.stepLabel or nil, yards, t.area, (t.sight and "sight") or (t.trail and "trail") or nil,
    t.leg))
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
  frame:SetMovable(true) -- SetUserPlaced errors on a frame that is not movable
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
    -- `follow` (the route's) aims again as the player moves, once a FOLLOW seconds; it may set a new target.
    if Arrow.follow and Arrow.followed >= Arrow.FOLLOW then
      Arrow.followed = 0
      Arrow.follow()
      if not Arrow.target then return end
    end
    Arrow:Draw()
  end)
  return frame
end

--- Points the arrow at { uiMapId, x, y } (0..1 on that map) or at a world point { instance, x, y } (yards), either with
--- `area` (the player is inside the objective area), `trail` (a point along a patrol) or `sight` (the patrolling NPC is
--- in sight), and `leg` (Arrow.Label's) when it points at a travel leg; nil hides it.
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

--- Hides the arrow while the Tauracle window is open (its distance drew over the window), and shows it again after;
--- `frame` is the window, so the cover ends when it is no longer shown.
function Arrow:Cover(covered, frame)
  self.covered, self.coverFrame = covered, covered and frame or nil
  if self.frame and self.target then self:Draw() end
end

--- Hides the arrow while held (the step frame hidden in combat), apart from the window's cover.
function Arrow:Hold(held)
  self.held = held
  if self.frame and self.target then self:Draw() end
end

ns.Arrow = Arrow
ns.Boot:Step("Display\\Arrow.lua")
