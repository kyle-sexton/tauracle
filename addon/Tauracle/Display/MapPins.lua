-- The only code that draws on the world map. Slices hand it pins by layer; one pin per key, so a spot
-- two sources both know shows once (Brief AC2). Pins from an untrusted source carry the unverified mark.
-- Pin = { key, point = MapPoint, label, title?, icon?, minimap?, provenance }. Highlight(key) marks the pins
-- already drawn whose key is `key` or starts with it (the route's next quest), and keeps the mark across redraws.
local _, ns = ...

local api = ns.ClientApi
local PINS_LIB = "HereBeDragonsTauracle-Pins-2.0"
local ICON = "Interface\\GossipFrame\\AvailableQuestIcon"

-- Draws through HereBeDragons-Pins (vendored from Questie's Libs) into pooled frames.
local hbdRenderer = { frames = {}, used = {}, minimap = {} }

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
  frame.glow = frame:CreateTexture(nil, "OVERLAY")
  frame.glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
  frame.glow:SetBlendMode("ADD")
  frame.glow:SetPoint("CENTER")
  frame.glow:SetSize(44, 44)
  frame:SetScript("OnEnter", function(f)
    local tip = api.Global("GameTooltip")
    tip:SetOwner(f, "ANCHOR_RIGHT")
    tip:AddLine(f.pin.title or f.pin.label)
    if f.pin.label ~= "" then tip:AddLine("Level " .. f.pin.label, 1, 1, 1) end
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
  for _, frame in ipairs(self.minimap[layer] or {}) do
    if pins then pins:RemoveMinimapIcon(self, frame) end
    frame:Hide()
    self.frames[#self.frames + 1] = frame
  end
  self.used[layer], self.minimap[layer] = {}, {}
end

local function place(self, layer, pin, list)
  local frame = acquire(self)
  frame.pin = pin
  frame.icon:SetTexture(pin.icon or ICON)
  frame.level:SetText(pin.label)
  frame.badge:SetShown(pin.unverified)
  frame.glow:SetShown(pin.highlighted == true)
  local used = list[layer] or {}
  list[layer] = used
  used[#used + 1] = frame
  return frame
end

function hbdRenderer:Draw(layer, pin)
  local pins = api.Library(PINS_LIB)
  if not pins then return end
  local p = pin.point
  pins:AddWorldMapIconMap(self, place(self, layer, pin, self.used), p.uiMapId, p.x, p.y, 3)
  if pin.minimap then pins:AddMinimapIconMap(self, place(self, layer, pin, self.minimap), p.uiMapId, p.x, p.y, false, true) end
end

function hbdRenderer:Highlight()
  for _, list in ipairs({ self.used, self.minimap }) do
    for _, frames in pairs(list) do
      for _, frame in ipairs(frames) do frame.glow:SetShown(frame.pin.highlighted == true) end
    end
  end
end

local function matches(pinKey, key)
  return key ~= nil and (pinKey == key or string.sub(pinKey, 1, #key) == key)
end

local MapPins = { renderer = hbdRenderer, drawn = {} }

--- Replaces every pin in `layer`. Returns the number drawn.
function MapPins:Replace(layer, pins)
  self.renderer:Clear(layer)
  local seen, count, drawn = {}, 0, {}
  self.drawn[layer] = drawn
  for _, pin in ipairs(pins) do
    if not seen[pin.key] then
      seen[pin.key] = true
      pin.unverified = pin.provenance.trust == "unverified"
      pin.highlighted = matches(pin.key, self.highlighted)
      drawn[#drawn + 1] = pin
      self.renderer:Draw(layer, pin)
      count = count + 1
    end
  end
  return count
end

--- Marks the drawn pins whose key is `key` or starts with it, unmarking the rest; nil clears. Returns the count.
function MapPins:Highlight(key)
  self.highlighted = key
  local count = 0
  for _, pins in pairs(self.drawn) do
    for _, pin in ipairs(pins) do
      pin.highlighted = matches(pin.key, key)
      if pin.highlighted then count = count + 1 end
    end
  end
  if self.renderer.Highlight then self.renderer:Highlight() end
  return count
end

ns.MapPins = MapPins
if not api.Library(PINS_LIB) then ns.Boot:Step("missing:" .. PINS_LIB) end
ns.Boot:Step("Display\\MapPins.lua")
