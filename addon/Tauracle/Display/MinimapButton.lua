-- The minimap button: a click opens or closes the Tauracle window; a dot on it says a notice came that the player has
-- not read (Kernel/Notices.lua). Dragged, it slides around the minimap's edge; the angle is kept for the account.
local _, ns = ...

local api = ns.ClientApi

local SIZE, DEFAULT_ANGLE, EDGE = 31, 225, 10

local MinimapButton = {}

--- The button's offset from the minimap's centre at `angle` degrees on a minimap `radius` across from its centre.
function MinimapButton.Offset(angle, radius)
  local r = math.rad(angle)
  return math.cos(r) * (radius + EDGE), math.sin(r) * (radius + EDGE)
end

--- The angle, in whole degrees 0 to 359, from the centre (cx, cy) to the cursor (x, y).
function MinimapButton.Angle(x, y, cx, cy)
  -- Lua 5.1 names the two-argument arctangent atan2; 5.3 on folds it into atan.
  local degrees = math.deg((math.atan2 or math.atan)(y - cy, x - cx))
  return math.floor(degrees + 0.5) % 360
end

--- Whether the dot shows: a notice is unread.
function MinimapButton.Lit(unread) return unread > 0 end

local function angle() return tonumber(ns.Settings:Remembered("minimapAngle")) or DEFAULT_ANGLE end

local function placeAt(self, degrees)
  local minimap = api.Global("Minimap")
  local x, y = MinimapButton.Offset(degrees, minimap:GetWidth() / 2)
  self.button:ClearAllPoints()
  self.button:SetPoint("CENTER", minimap, "CENTER", x, y)
end

local function follow(self)
  local x, y, cx, cy = api.CursorOnMinimap()
  self.dragAngle = MinimapButton.Angle(x, y, cx, cy)
  placeAt(self, self.dragAngle)
end

function MinimapButton:Build()
  local minimap = api.Global("Minimap")
  if self.button or not minimap then return self.button end
  local b = api.CreateFrame("Button", "TauracleMinimapButton", minimap)
  b:SetSize(SIZE, SIZE)
  b:SetFrameStrata("MEDIUM")
  b:SetFrameLevel(8)
  b:RegisterForClicks("LeftButtonUp")
  b:RegisterForDrag("LeftButton")
  b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
  local icon = b:CreateTexture(nil, "BACKGROUND")
  icon:SetTexture("Interface\\Icons\\INV_Misc_Book_09")
  icon:SetSize(20, 20)
  icon:SetPoint("CENTER", 0, 1)
  local border = b:CreateTexture(nil, "OVERLAY")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  border:SetSize(53, 53)
  border:SetPoint("TOPLEFT")
  local dot = b:CreateTexture(nil, "OVERLAY", nil, 7)
  dot:SetTexture("Interface\\Buttons\\WHITE8X8")
  dot:SetVertexColor(1, 0.55, 0)
  dot:SetSize(8, 8)
  dot:SetPoint("TOPRIGHT", -3, -3)
  dot:Hide()
  b:SetScript("OnClick", function() ns.Facade.Window:Toggle() end)
  b:SetScript("OnDragStart", function()
    b:SetScript("OnUpdate", function() follow(self) end)
  end)
  b:SetScript("OnDragStop", function()
    b:SetScript("OnUpdate", nil)
    if self.dragAngle then ns.Settings:Remember("minimapAngle", self.dragAngle) end
  end)
  b:SetScript("OnEnter", function()
    local tip = api.Global("GameTooltip")
    tip:SetOwner(b, "ANCHOR_LEFT")
    tip:SetText("Tauracle")
    tip:AddLine(MinimapButton.Lit(ns.Notices:Unread()) and "New notices: click to read them." or "Click to open or close.", 1, 1, 1)
    tip:Show()
  end)
  b:SetScript("OnLeave", function() api.Global("GameTooltip"):Hide() end)
  self.button, self.dot = b, dot
  placeAt(self, angle())
  self:Update()
  return b
end

--- Shows the dot while a notice is unread.
function MinimapButton:Update()
  if self.dot then self.dot:SetShown(MinimapButton.Lit(ns.Notices:Unread())) end
end

ns.Notices:OnChange(function() MinimapButton:Update() end)
ns.Events:On("PLAYER_LOGIN", function() MinimapButton:Build() end)

ns.MinimapButton = MinimapButton
ns.Boot:Step("Display\\MinimapButton.lua")
