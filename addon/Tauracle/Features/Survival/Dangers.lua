-- Dangerous mobs on the world map: RestedXP's elites, rares and patrols with its notes ("Charge / Stun") on the map of
-- the zone the player is in, as RestedXP loads them per zone, keeping only the mobs that threaten the player's level. One pin per
-- place: a patrol shows at the start of its path, and pins within the merge radius draw as one (Display/MapPins.lua).
-- World map only, as RestedXP draws them. The data is unverified on Forever, so each pin carries the mark.
local _, ns = ...

local api = ns.ClientApi
local LAYER = "dangers"
local ICON = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_8"

local DangerPins = {}

--- Whether a mob row threatens a player of `level`: RestedXP's own rule (Tips.lua:399, 456), which it never applies
--- (it sets no MaxLevel on the step): its top level is at least the player's less 1 for a normal mob, less 3 for an
--- elite, rare or boss.
function DangerPins.Threat(row, level)
  local buffer = row.class == "Normal" and 1 or 3
  return (row.max or 0) >= level - buffer
end

local function levels(row)
  if row.min and row.min ~= row.max then return row.min .. "-" .. row.max end
  return tostring(row.max or "?")
end

local function lines(row)
  local out = { { row.name .. " (" .. levels(row) .. ")" } }
  out[#out + 1] = { (row.class or "") .. (row.move and (" - " .. row.move) or ""), 1, 1, 1 }
  if row.notes then out[#out + 1] = { row.notes, 1, 0.82, 0 } end
  return out
end

--- The danger pins for a map at a level, for the player's faction.
function DangerPins:PinsFor(uiMapId, level, faction)
  local answer = ns.Sources and faction and ns.Sources:Ask("SurvivalSource", "DangersOn", faction, uiMapId)
  local pins = {}
  for _, row in ipairs(answer and answer.value or {}) do
    if DangerPins.Threat(row, level) then
      pins[#pins + 1] = {
        key = string.format("danger:%s:%d:%.3f:%.3f", row.name, uiMapId, row.x, row.y),
        point = { uiMapId = uiMapId, x = row.x, y = row.y }, label = levels(row), title = row.name, icon = ICON,
        lines = lines(row), provenance = answer.provenance,
      }
    end
  end
  return pins
end

--- Redraws the layer for the player's map; `level` overrides the player's (PLAYER_LEVEL_UP arrives before UnitLevel
--- catches up). A changed map or count is journalled as `danger-pins`.
function DangerPins:Refresh(level)
  local uiMapId = api.PlayerMapId()
  level = tonumber(level) or api.PlayerLevel() or 1
  local pins = (uiMapId and ns.Features:IsOn("dangerPins")) and self:PinsFor(uiMapId, level, api.PlayerFaction()) or {}
  ns.CombatQueue:Run(function()
    local count = ns.MapPins:Replace(LAYER, pins)
    local seen = tostring(uiMapId) .. ":" .. count
    if uiMapId and seen ~= self.journaled then ns.Journal:Append("danger-pins", "map:" .. uiMapId, { uiMapId = uiMapId, count = count, level = level }) end
    self.journaled, self.count = seen, count
  end)
end

local function refresh() DangerPins:Refresh() end
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA" }) do ns.Events:On(event, refresh) end
ns.Events:On("PLAYER_LEVEL_UP", function(level) DangerPins:Refresh(level) end)
ns.Features:OnChange("dangerPins", refresh)

ns.DangerPins = DangerPins
ns.Boot:Step("Features\\Survival\\Dangers.lua")
