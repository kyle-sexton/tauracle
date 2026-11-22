-- The only code that draws on the world map and minimap. Slices hand it pins by layer; one pin per key, so a spot
-- two sources both know shows once (Brief AC2), and pins of any layers that stand within MERGE_RADIUS of each other
-- on one map draw as one pin whose tooltip lists them all (T17), the layer earliest in LAYER_ORDER in front.
-- Pin = { key, point = MapPoint, label, title?, lines? = { { text, r?, g?, b?, once? } } (or a function that returns them, run
-- on the first hover), icon?, dot? = { r, g, b } (a small round dot of that colour instead of the icon), collapse?
-- (a merged tooltip lists its repeats once, MapPins.TooltipLines), noSource? (no source line), minimap?, world?
-- (false: minimap only), spread? (shows on every zone map that holds its spot and on the continent, as a route step), dim? (drawn half transparent), menu? (a function returning the right-click choices,
-- { { text, run } }, MapPins.Menu), provenance }.
-- World-map pins show on their own zone map only, never on the continent or world maps (T16), except a pin that
-- spreads; a minimap pin shows
-- only between MINIMAP_NEAR and MINIMAP_FAR yards from the player, where the game's own tracking dot has not taken
-- over (as GatherLite's minimap module does). Pins from an untrusted source carry the unverified mark.
-- Highlight(key) marks the drawn pins whose key, or a merged pin's key, is `key` or starts with it, across redraws.
-- SetLines(layer, lines) draws paths on the world map while it shows the path's own map; the minimap gets no lines.
local _, ns = ...

local api = ns.ClientApi
local PINS_LIB = "HereBeDragonsTauracle-Pins-2.0"
local ICON = "Interface\\GossipFrame\\AvailableQuestIcon"
-- A round alpha mask the game ships. A vertex colour on it came out near black in game (its colour channels are not
-- white), so it serves only as the black rim; a dot is a plain colour texture cut round by MASK, as EllesmereUI
-- (interface 16001) cuts its round icons.
local RIM = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMaskSmall"
local MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
-- Pixels: an icon pin, a dot on the world map, a dot on the minimap; the glow around a pin is GLOW times its size.
local ICON_SIZE, DOT_WORLD, DOT_MINIMAP, GLOW = 16, 10, 8, 44 / 16
-- The alpha of a dimmed pin (an objective off the route, an unverified shared spot): faded, its colour still plain.
-- Basis: judgment.
local DIM = 0.6
-- HereBeDragons-Pins world-map flag 0: the pin's own map only (1 parent zone, 2 continent, 3 world).
local ZONE_ONLY, CONTINENT = 0, 2

-- GatherLite's node merge radius in map units (scripts/methods.lua NODE_RANGE), about 30 yards on a zone map.
local MERGE_RADIUS = 0.0065
-- GatherLite's minimap defaults (scripts/config.lua): 400 yards out, hidden within 70.
local MINIMAP_NEAR, MINIMAP_FAR = 70, 400
local LAYER_ORDER = { "route", "turnins", "quests", "objectives", "dangers", "townsfolk", "gathering" }

local rank = {}
for i, layer in ipairs(LAYER_ORDER) do rank[layer] = i end
local function layerRank(layer) return rank[(string.gsub(layer, ":.*$", ""))] or #LAYER_ORDER + 1 end

-- The tooltip lines of one pin: its own lines, else its title and level; then its source, unless noSource.
local function pinLines(pin)
  local lines = {}
  if type(pin.lines) == "function" then pin.lines = pin.lines() end
  if pin.lines then
    for _, line in ipairs(pin.lines) do lines[#lines + 1] = line end
  else
    lines[#lines + 1] = { pin.title or pin.label }
    if pin.label ~= "" and pin.title then lines[#lines + 1] = { "Level " .. pin.label, 1, 1, 1 } end
  end
  if not pin.noSource then
    local p = pin.provenance
    lines[#lines + 1] = { "Source: " .. p.sourceId .. (pin.unverified and " (unverified)" or ""), 0.6, 0.6, 0.6 }
  end
  return lines
end

-- The tooltip of a drawn pin and the pins merged into it (MapPins.Group), each pin's lines apart from the next by a
-- blank line. Pins that `collapse` and share their first line (an objective's quest) show it once, with each other line
-- once and how many pins repeat it: "Collect Razormane Backstabber x3", or "(3 spots)" after a line that ends in a count;
-- a line marked `once` (where an objective's item comes from) shows once with no count. Other pins whose lines are
-- all the same (one herb from one source, twice) show once, the first line with how many: "Silverleaf (2)".
local function signature(lines)
  local parts = {}
  for i, line in ipairs(lines) do
    parts[i] = table.concat({ tostring(line[1]), tostring(line[2]), tostring(line[3]), tostring(line[4]) }, "")
  end
  return table.concat(parts, "")
end

local function tooltipLines(group)
  local blocks, byHead, bySame = {}, {}, {}
  for _, pin in ipairs(group) do
    local lines = pinLines(pin)
    local head = pin.collapse and lines[1] and lines[1][1]
    local block = head and byHead[head]
    local same = not head and signature(lines)
    if same and bySame[same] then
      bySame[same].repeats = bySame[same].repeats + 1
      lines = {}
    elseif not block then
      block = { lines = { lines[1] }, counts = { 1 }, at = {}, repeats = 1 }
      blocks[#blocks + 1] = block
      if head then byHead[head] = block end
      if same then bySame[same] = block end
    end
    for i = 2, #lines do
      local at = head and block.at[lines[i][1]]
      if at then
        block.counts[at] = block.counts[at] + 1
      else
        block.lines[#block.lines + 1] = lines[i]
        block.counts[#block.lines] = 1
        if head then block.at[lines[i][1]] = #block.lines end
      end
    end
  end
  local out = {}
  for b, block in ipairs(blocks) do
    if b > 1 then out[#out + 1] = { " " } end
    for i, line in ipairs(block.lines) do
      local n = block.counts[i]
      if i == 1 and block.repeats > 1 then line = { line[1] .. " (" .. block.repeats .. ")", line[2], line[3], line[4] } end
      if n > 1 and not line.once then
        local text = line[1] .. (string.find(line[1], " x%d+$") and string.format(" (%d spots)", n) or (" x" .. n))
        line = { text, line[2], line[3], line[4] }
      end
      out[#out + 1] = line
    end
  end
  return out
end

-- Draws through HereBeDragons-Pins (vendored from RXPGuides' libs) into pooled frames.
local hbdRenderer = { frames = {}, used = {}, minimap = {} }

-- Cuts `texture` to a disc.
local function round(frame, texture)
  local mask = frame:CreateMaskTexture()
  mask:SetTexture(MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
  mask:SetAllPoints(texture)
  texture:AddMaskTexture(mask)
end

local function acquire(self)
  local frame = table.remove(self.frames)
  if frame then return frame end
  frame = api.CreateFrame("Frame", nil, api.Global("UIParent"))
  frame:SetSize(ICON_SIZE, ICON_SIZE)
  -- A dark rim behind a dot, so it reads on the light parts of the map.
  frame.ring = frame:CreateTexture(nil, "BACKGROUND")
  frame.ring:SetTexture(RIM)
  frame.ring:SetVertexColor(0, 0, 0, 0.8)
  frame.ring:SetPoint("CENTER")
  frame.dot = frame:CreateTexture(nil, "ARTWORK")
  frame.dot:SetAllPoints()
  round(frame, frame.dot)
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
    for _, line in ipairs(tooltipLines(ns.MapPins.Group(f.pin))) do tip:AddLine(line[1], line[2], line[3], line[4]) end
    tip:Show()
  end)
  frame:SetScript("OnLeave", function() api.Global("GameTooltip"):Hide() end)
  frame:SetScript("OnMouseUp", api.Protect("map pin menu", function(f, button)
    if button ~= "RightButton" or not f.pin then return end
    local title, items = ns.MapPins.Menu(f.pin)
    if items then
      api.Global("GameTooltip"):Hide()
      api.ContextMenu(f, title, items)
    end
  end))
  return frame
end

local function release(self, frame)
  frame:Hide()
  frame.pin = nil
  self.frames[#self.frames + 1] = frame
end

-- Sets every look a pooled frame carries, since a frame comes back for any layer's pin.
local function place(self, pin, minimap)
  local frame = acquire(self)
  frame.pin = pin
  local dot = pin.dot
  local size = dot and (minimap and DOT_MINIMAP or DOT_WORLD) or ICON_SIZE
  frame:SetSize(size, size)
  frame.icon:SetTexture(pin.icon or ICON)
  frame.icon:SetVertexColor(1, 1, 1)
  frame.icon:SetShown(dot == nil)
  if dot then frame.dot:SetColorTexture(dot[1], dot[2], dot[3]) end
  frame.dot:SetShown(dot ~= nil)
  frame.ring:SetSize(size + 2, size + 2)
  frame.ring:SetShown(dot ~= nil)
  frame.glow:SetSize(size * GLOW, size * GLOW)
  frame.level:SetText(pin.label)
  frame.badge:SetShown(pin.unverified)
  frame.glow:SetShown(pin.highlighted == true)
  frame:SetAlpha(pin.dim and DIM or 1)
  return frame
end

function hbdRenderer:Clear(layer)
  local pins = api.Library(PINS_LIB)
  for _, frame in ipairs(self.used[layer] or {}) do
    if pins then pins:RemoveWorldMapIcon(self, frame) end
    release(self, frame)
  end
  for _, frame in pairs(self.minimap[layer] or {}) do
    if pins then pins:RemoveMinimapIcon(self, frame) end
    release(self, frame)
  end
  self.used[layer], self.minimap[layer] = {}, {}
end

function hbdRenderer:Draw(layer, pin)
  local pins = api.Library(PINS_LIB)
  if not pins or pin.world == false then return end
  local p = pin.point
  local used = self.used[layer] or {}
  self.used[layer] = used
  used[#used + 1] = place(self, pin)
  -- By its world point, HereBeDragons shows the pin on every zone map the spot lies on (Mulgore around Thunder Bluff),
  -- which a pin on its own map never reaches when that map's parent is the continent.
  local wx, wy, inst = nil, nil, nil
  if pin.spread and api.MapToWorld then wx, wy, inst = api.MapToWorld(p.uiMapId, p.x, p.y) end
  if wx and pins.AddWorldMapIconWorld then
    pins:AddWorldMapIconWorld(self, used[#used], inst, wx, wy, CONTINENT)
  else
    pins:AddWorldMapIconMap(self, used[#used], p.uiMapId, p.x, p.y, pin.spread and CONTINENT or ZONE_ONLY)
  end
end

--- How many of `layer`'s world-map pin frames show now: HereBeDragons parents each to a pin on the open world map's
--- canvas, so a frame is visible only while the map shows it.
function hbdRenderer:Shown(layer)
  local n = 0
  for _, frame in ipairs(self.used[layer] or {}) do
    if frame:IsVisible() then n = n + 1 end
  end
  return n
end

--- Shows or hides a drawn pin's minimap icon (MapPins:UpdateMinimap decides by distance).
function hbdRenderer:SetMinimap(layer, pin, shown)
  local pins = api.Library(PINS_LIB)
  if not pins then return end
  local list = self.minimap[layer] or {}
  self.minimap[layer] = list
  local frame = list[pin]
  if shown and not frame then
    frame = place(self, pin, true)
    list[pin] = frame
    pins:AddMinimapIconMap(self, frame, pin.point.uiMapId, pin.point.x, pin.point.y, false, false)
  elseif not shown and frame then
    pins:RemoveMinimapIcon(self, frame)
    release(self, frame)
    list[pin] = nil
  end
end

--- Draws `segments` ({ { x1, y1, x2, y2 } }, 0..1 on the map the world map shows) on the world map's canvas, as
--- RXPGuides map.lua:465-529 draws its guide lines; an empty list hides them.
function hbdRenderer:DrawLines(segments)
  local map = api.Global("WorldMapFrame")
  local canvas = map and map.GetCanvas and map:GetCanvas()
  if not canvas then return end
  local frame = self.lineFrame
  if not frame then
    frame = api.CreateFrame("Frame", nil, canvas)
    frame:SetAllPoints(canvas)
    frame:SetFrameLevel(2010)
    self.lineFrame, self.lineObjects = frame, {}
  end
  local w, h = canvas:GetWidth(), canvas:GetHeight()
  for i, s in ipairs(segments) do
    local line = self.lineObjects[i]
    if not line then
      line = frame:CreateLine(nil, "OVERLAY")
      line:SetColorTexture(1, 0.82, 0, 0.85)
      line:SetThickness(4)
      self.lineObjects[i] = line
    end
    line:SetStartPoint("TOPLEFT", frame, s[1] * w, -s[2] * h)
    line:SetEndPoint("TOPLEFT", frame, s[3] * w, -s[4] * h)
    line:Show()
  end
  for i = #segments + 1, #self.lineObjects do self.lineObjects[i]:Hide() end
end

function hbdRenderer:Highlight()
  for _, frames in pairs(self.used) do
    for _, frame in ipairs(frames) do frame.glow:SetShown(frame.pin.highlighted == true) end
  end
  for _, frames in pairs(self.minimap) do
    for _, frame in pairs(frames) do frame.glow:SetShown(frame.pin.highlighted == true) end
  end
end

local function matches(pinKey, key)
  return key ~= nil and (pinKey == key or string.sub(pinKey, 1, #key) == key)
end

local function groupMatches(pin, key)
  if matches(pin.key, key) then return true end
  for _, member in ipairs(pin.members or {}) do
    if matches(member.key, key) then return true end
  end
  return false
end

local MapPins = {
  renderer = hbdRenderer, HbdRenderer = hbdRenderer, layers = {}, drawn = {}, shown = {}, listeners = {},
  MERGE_RADIUS = MERGE_RADIUS, MINIMAP_NEAR = MINIMAP_NEAR, MINIMAP_FAR = MINIMAP_FAR, TooltipLines = tooltipLines,
}

--- Whether a minimap pin `yards` from the player shows: beyond the near radius, within the far one.
function MapPins.MinimapVisible(yards, near, far)
  return yards ~= nil and yards > (near or MINIMAP_NEAR) and yards <= (far or MINIMAP_FAR)
end

--- A drawn pin and the pins merged into it, front pin first.
function MapPins.Group(pin)
  local group = { pin }
  for _, member in ipairs(pin.members or {}) do group[#group + 1] = member end
  return group
end

--- The right-click menu of a drawn pin: the title and choices ({ text, run }) of the first pin in its group with a
--- `menu`; nil when none has one or it offers nothing now.
function MapPins.Menu(pin)
  for _, p in ipairs(MapPins.Group(pin)) do
    if p.menu then
      local items = p.menu()
      if items and #items > 0 then return p.title, items end
    end
  end
  return nil
end

local function cell(v) return math.floor(v / MERGE_RADIUS) end

--- The front pins of every layer, each holding in `members` the pins within the merge radius behind it; with the
--- mapPinMerge switch off only pins at the very same spot merge.
local function merge(layers)
  local switch = ns.Settings and ns.Settings:Option("mapPinMerge") and ns.Features
  local radius = (switch and not switch:IsOn("mapPinMerge")) and 0 or MERGE_RADIUS
  local names = {}
  for layer in pairs(layers) do names[#names + 1] = layer end
  table.sort(names, function(a, b)
    local ra, rb = layerRank(a), layerRank(b)
    if ra ~= rb then return ra < rb end
    return a < b
  end)
  local grid, fronts = {}, {}
  for _, layer in ipairs(names) do
    for _, pin in ipairs(layers[layer]) do
      pin.members, pin.groupMinimap = nil, nil
      local p = pin.point
      local cx, cy = cell(p.x), cell(p.y)
      local front
      for dx = -1, 1 do
        for dy = -1, 1 do
          local bucket = grid[p.uiMapId .. ":" .. (cx + dx) .. ":" .. (cy + dy)]
          for _, other in ipairs(bucket or {}) do
            local ox, oy = other.point.x - p.x, other.point.y - p.y
            if not front and ox * ox + oy * oy <= radius * radius then front = other end
          end
        end
      end
      if front then
        front.members = front.members or {}
        front.members[#front.members + 1] = pin
        -- A merged minimap pin keeps its spot on the minimap through the pin in front.
        if pin.minimap then front.groupMinimap = true end
      else
        local key = p.uiMapId .. ":" .. cx .. ":" .. cy
        grid[key] = grid[key] or {}
        table.insert(grid[key], pin)
        fronts[layer] = fronts[layer] or {}
        table.insert(fronts[layer], pin)
      end
    end
  end
  return fronts
end

local function signature(pins)
  local keys = {}
  for i, pin in ipairs(pins or {}) do
    local members = {}
    for j, member in ipairs(pin.members or {}) do members[j] = member.key end
    keys[i] = pin.key .. "+" .. table.concat(members, "+") .. (pin.highlighted and "!" or "")
  end
  return table.concat(keys, "|")
end

-- Redraws `changed` and every other layer whose front pins the merge changed.
local function redraw(self, changed)
  local fronts = merge(self.layers)
  local layers = {}
  for layer in pairs(self.layers) do layers[layer] = true end
  for layer in pairs(self.drawn) do layers[layer] = true end
  for layer in pairs(layers) do
    local pins = fronts[layer] or {}
    for _, pin in ipairs(pins) do pin.highlighted = groupMatches(pin, self.highlighted) end
    if layer == changed or signature(pins) ~= self.signatures[layer] then
      self.signatures[layer] = signature(pins)
      self.renderer:Clear(layer)
      self.shown[layer] = {}
      for _, pin in ipairs(pins) do self.renderer:Draw(layer, pin) end
    end
    self.drawn[layer] = pins
  end
  self:UpdateMinimap()
end
MapPins.signatures = {}

--- Merges and draws every layer again (the merge switch changed).
function MapPins:Redraw()
  self.signatures = {}
  redraw(self)
end

--- Replaces every pin in `layer` and redraws the layers the change touches. Returns the number of distinct pins.
function MapPins:Replace(layer, pins)
  local seen, list = {}, {}
  for _, pin in ipairs(pins) do
    if not seen[pin.key] then
      seen[pin.key] = true
      pin.unverified = pin.provenance.trust == "unverified"
      list[#list + 1] = pin
    end
  end
  self.layers[layer] = list
  redraw(self, layer)
  return #list
end

--- Shows the minimap icons of the drawn minimap pins in range of the player, hides the rest, and tells each
--- layer's listeners when its count changes. `yardsTo(point)` defaults to ClientApi.YardsTo.
function MapPins:UpdateMinimap(yardsTo)
  yardsTo = yardsTo or function(p) return api.YardsTo and api.YardsTo(p.uiMapId, p.x, p.y) end
  for layer, pins in pairs(self.drawn) do
    local shown, count = self.shown[layer] or {}, 0
    self.shown[layer] = shown
    for _, pin in ipairs(pins) do
      local visible = (pin.minimap == true or pin.groupMinimap == true) and MapPins.MinimapVisible(yardsTo(pin.point))
      if visible then count = count + 1 end
      if (shown[pin] == true) ~= visible then
        shown[pin] = visible or nil
        if self.renderer.SetMinimap then self.renderer:SetMinimap(layer, pin, visible) end
      end
    end
    if count ~= (self.minimapCounts or {})[layer] then
      self.minimapCounts = self.minimapCounts or {}
      self.minimapCounts[layer] = count
      for _, fn in ipairs(self.listeners[layer] or {}) do fn(count) end
    end
  end
end

--- The world-map pins of `layer` showing on the open world map now; 0 while it is closed.
function MapPins:Shown(layer) return self.renderer.Shown and self.renderer:Shown(layer) or 0 end

--- The minimap pins of `layer` shown now.
function MapPins:MinimapCount(layer) return (self.minimapCounts or {})[layer] or 0 end

--- Calls fn(count) when the number of `layer`'s minimap pins in range changes.
function MapPins:OnMinimapCount(layer, fn)
  self.listeners[layer] = self.listeners[layer] or {}
  table.insert(self.listeners[layer], fn)
end

--- The segments of every layer's lines on map `uiMapId`, each { x1, y1, x2, y2 } (0..1); {} for no map.
function MapPins.Segments(lineLayers, uiMapId)
  local out = {}
  if not uiMapId then return out end
  local names = {}
  for layer in pairs(lineLayers) do names[#names + 1] = layer end
  table.sort(names)
  for _, layer in ipairs(names) do
    for _, line in ipairs(lineLayers[layer]) do
      if line.uiMapId == uiMapId then
        for i = 2, #line.points do
          local a, b = line.points[i - 1], line.points[i]
          out[#out + 1] = { a[1], a[2], b[1], b[2] }
        end
      end
    end
  end
  return out
end

MapPins.lineLayers = {}

--- Draws the lines of every layer on the map the world map shows now (nil: the last one it showed).
function MapPins:DrawLines()
  if self.renderer.DrawLines then self.renderer:DrawLines(MapPins.Segments(self.lineLayers, self.shownMap)) end
end

--- Replaces the paths of `layer` ({ { uiMapId, points = { { x, y } } } }, 0..1), drawn on the world map while it shows
--- their own map (T16: zone maps only). Returns the number of lines.
function MapPins:SetLines(layer, lines)
  self.lineLayers[layer] = lines
  if not self.watchingMap and api.WatchWorldMap then
    self.watchingMap = true
    api.WatchWorldMap(function(uiMapId)
      MapPins.shownMap = uiMapId
      MapPins:DrawLines()
    end)
  end
  self:DrawLines()
  return #lines
end

--- Marks the drawn pins whose key, or a merged pin's key, is `key` or starts with it, unmarking the rest; nil
--- clears. Returns the count.
function MapPins:Highlight(key)
  self.highlighted = key
  local count = 0
  for _, pins in pairs(self.drawn) do
    for _, pin in ipairs(pins) do
      pin.highlighted = groupMatches(pin, key)
      if pin.highlighted then count = count + 1 end
    end
  end
  if self.renderer.Highlight then self.renderer:Highlight() end
  return count
end

ns.MapPins = MapPins
if not api.Library(PINS_LIB) then ns.Boot:Step("missing:" .. PINS_LIB) end

-- The player moves: every two seconds the minimap pins in range are redrawn.
if ns.Events and api.Ticker then
  ns.Events:On("PLAYER_ENTERING_WORLD", function()
    if MapPins.ticker then return end
    MapPins.ticker = api.Ticker(2, api.Protect("minimap pins", function()
      if not api.InCombat() then MapPins:UpdateMinimap() end
    end))
  end)
end
ns.Boot:Step("Display\\MapPins.lua")
