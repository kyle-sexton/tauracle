-- The flight timer: a small movable line while the player flies, "Flight to <stop>: 1:05", counting down from the
-- flight's time (Features/Travel/Flights.lua), as RestedXP's flight bar (RXPGuides Timers.lua:216-231) shows it.
local _, ns = ...

local api = ns.ClientApi

local FlightTimer = { interval = 0.5, elapsed = 0 }

--- The timer's text for a flight { to, seconds, started } at `now` (ClientApi.Uptime): the time left, "arriving" past it.
function FlightTimer.Text(flight, now)
  local left = flight.seconds - (now - flight.started)
  local place = string.match(flight.to or "", "^([^,]+)") or "?"
  if left <= 0 then return "Flight to " .. place .. ": arriving" end
  return "Flight to " .. place .. ": " .. ns.Flights.Clock(left)
end

local function build()
  local frame = api.CreateFrame("Frame", "TauracleFlightTimer", api.Global("UIParent"), "BackdropTemplate")
  frame:SetSize(220, 22)
  if not frame:IsUserPlaced() then frame:SetPoint("TOP", api.Global("UIParent"), "TOP", 0, -200) end
  frame:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
  frame:SetBackdropColor(0, 0, 0, 0.7)
  frame:SetMovable(true)
  frame:SetClampedToScreen(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", function(f) f:StartMoving() end)
  frame:SetScript("OnDragStop", function(f) f:StopMovingOrSizing() end)
  frame.text = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  frame.text:SetPoint("CENTER")
  frame:SetScript("OnUpdate", function(f, elapsed)
    FlightTimer.elapsed = FlightTimer.elapsed + elapsed
    if FlightTimer.elapsed < FlightTimer.interval or not FlightTimer.flight then return end
    FlightTimer.elapsed = 0
    f.text:SetText(FlightTimer.Text(FlightTimer.flight, api.Uptime()))
  end)
  return frame
end

--- Shows the timer for a flight { to, seconds, started }.
function FlightTimer:Start(flight)
  self.flight = flight
  self.frame = self.frame or build()
  -- Under the step frame, in the arrow's place (Display/Arrow.lua hides the arrow on a taxi), unless the player moved it.
  local line = ns.RouteLine and ns.RouteLine.frame
  if line and line:IsShown() and not self.frame:IsUserPlaced() then
    self.frame:ClearAllPoints()
    self.frame:SetPoint("TOP", line, "BOTTOM", 0, -4)
  end
  self.frame.text:SetText(FlightTimer.Text(flight, api.Uptime()))
  self.frame:Show()
end

function FlightTimer:Stop()
  self.flight = nil
  if self.frame then self.frame:Hide() end
end

ns.FlightTimer = FlightTimer
ns.Boot:Step("Display\\FlightTimer.lua")
