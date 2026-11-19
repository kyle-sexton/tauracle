-- The only code that draws on the world map. Slices hand it pins by layer; one pin per key, so a spot
-- two sources both know shows once (Brief AC2). Pins from an untrusted source carry the unverified mark.
-- Pin = { key, point = MapPoint, label, title?, provenance }
local _, ns = ...

local api = ns.ClientApi
local PINS_LIB = "HereBeDragonsTauracle-Pins-2.0"
local ICON = "Interface\\GossipFrame\\AvailableQuestIcon"

-- Draws through HereBeDragons-Pins (vendored from Questie's Libs) into pooled frames.
local hbdRenderer = { frames = {}, used = {} }

local function acquire(self)
  local frame = table.remove(self.frames)
  if frame then return frame end
  frame = api.CreateFrame("Frame", nil, api.Global("UIParent"))
  frame:SetSize(16, 16)
  frame.icon = frame:CreateTexture(nil, "ARTWORK")
  frame.icon:SetAllPoints()
  frame.icon:SetTexture(ICON)
  frame.level = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  frame.level:SetPoint("TOP", frame, "BOTTOM", 0, 2)
  frame.badge = frame:CreateFontString(nil, "OVERLAY", "GameFontRedSmall")
  frame.badge:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 4, 4)
  frame.badge:SetText("?")
  frame:SetScript("OnEnter", function(f)
    local tip = api.Global("GameTooltip")
    tip:SetOwner(f, "ANCHOR_RIGHT")
    tip:AddLine(f.pin.title or f.pin.label)
    tip:AddLine("Level " .. f.pin.label, 1, 1, 1)
    local p = f.pin.provenance
    tip:AddLine("Source: " .. p.sourceId .. (f.pin.unverified and " (unverified)" or ""), 0.6, 0.6, 0.6)
    tip:Show()
  end)
  frame:SetScript("OnLeave", function() api.Global("GameTooltip"):Hide() end)
  return frame
end

function hbdRenderer:Clear(layer)
  local pins = api.Library(PINS_LIB)
  for _, frame in ipairs(self.used[layer] or {}) do
    if pins then pins:RemoveWorldMapIcon(self, frame) end
    frame:Hide()
    self.frames[#self.frames + 1] = frame
  end
  self.used[layer] = {}
end

function hbdRenderer:Draw(layer, pin)
  local pins = api.Library(PINS_LIB)
  if not pins then return end
  local frame = acquire(self)
  frame.pin = pin
  frame.level:SetText(pin.label)
  frame.badge:SetShown(pin.unverified)
  pins:AddWorldMapIconMap(self, frame, pin.point.uiMapId, pin.point.x, pin.point.y, 3)
  local used = self.used[layer] or {}
  self.used[layer] = used
  used[#used + 1] = frame
end

local MapPins = { renderer = hbdRenderer }

--- Replaces every pin in `layer`. Returns the number drawn.
function MapPins:Replace(layer, pins)
  self.renderer:Clear(layer)
  local seen, count = {}, 0
  for _, pin in ipairs(pins) do
    if not seen[pin.key] then
      seen[pin.key] = true
      pin.unverified = pin.provenance.trust == "unverified"
      self.renderer:Draw(layer, pin)
      count = count + 1
    end
  end
  return count
end

ns.MapPins = MapPins
