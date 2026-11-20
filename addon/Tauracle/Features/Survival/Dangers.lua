-- Dangerous mobs on the world map: RestedXP's elites, rares and patrols with its notes ("Charge / Stun") on the map of
-- the zone the player is in, as RestedXP loads them per zone, keeping only the mobs that threaten the player's level. One pin per
-- place: a patrol shows at the start of its path, and pins within the merge radius draw as one (Display/MapPins.lua).
-- World map only, as RestedXP draws them. The data is unverified on Forever, so each pin carries the mark.
-- Near the player or the step's aim, the nearest marked one (an elite, rare, boss or patrol) is named on the step
-- frame (Display/RouteLine.lua), with an optional sound.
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

local function rowsOn(uiMapId, faction)
  local answer = ns.Sources and faction and uiMapId and ns.Sources:Ask("SurvivalSource", "DangersOn", faction, uiMapId)
  return answer
end

--- The danger pins for a map at a level, for the player's faction.
function DangerPins:PinsFor(uiMapId, level, faction)
  local answer = rowsOn(uiMapId, faction)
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
  self.level = level
  local pins = (uiMapId and ns.Features:IsOn("dangerPins")) and self:PinsFor(uiMapId, level, api.PlayerFaction()) or {}
  ns.CombatQueue:Run(function()
    local count = ns.MapPins:Replace(LAYER, pins)
    local seen = tostring(uiMapId) .. ":" .. count
    if uiMapId and seen ~= self.journaled then ns.Journal:Append("danger-pins", "map:" .. uiMapId, { uiMapId = uiMapId, count = count, level = level }) end
    self.journaled, self.count = seen, count
  end)
end

-- How near a marked mob is named on the step frame, and how often its sound may repeat. Basis: the owner's decision
-- (about 100 yards; once per mob per 5 minutes).
DangerPins.NEAR_YARDS, DangerPins.SOUND_EVERY = 100, 300

-- A row's kind as the warning names it ("elite", "rare elite", "patrol"); nil for a plain mob standing still.
local function kind(row)
  local class = row.class and row.class ~= "Normal" and string.lower(row.class) or nil
  if row.patrol or (row.move and string.find(row.move, "[Pp]atrol")) then class = class and (class .. " patrol") or "patrol" end
  return class
end

--- Whether RestedXP marks a row as dangerous beyond its level: an elite, rare or boss, or a patrol.
function DangerPins.Marked(row) return kind(row) ~= nil end

--- The step frame's words for a marked mob: "Ogre (elite, lvl 7) near".
function DangerPins.Warning(row) return string.format("%s (%s, lvl %s) near", row.name, kind(row), levels(row)) end

--- The nearest marked mob among `rows` (on uiMapId) that threatens `level`, within NEAR_YARDS of any of `places`
--- (MapPoints), `yards(a, b)` measuring; returns the row and its yards, or nil.
function DangerPins.Nearest(rows, uiMapId, level, places, yards)
  local best, bestYards
  for _, row in ipairs(rows or {}) do
    if DangerPins.Marked(row) and DangerPins.Threat(row, level) then
      local point = { uiMapId = uiMapId, x = row.x, y = row.y }
      for _, place in ipairs(places) do
        local d = yards(point, place)
        if d and d <= DangerPins.NEAR_YARDS and (not bestYards or d < bestYards) then best, bestYards = row, d end
      end
    end
  end
  return best, bestYards
end

-- Where the warning looks: the player and the step's aim (the route arrow's target, else the step's own point).
local function places()
  local out = {}
  local uiMapId, x, y = api.PlayerMapPosition()
  if uiMapId then out[1] = { uiMapId = uiMapId, x = x, y = y } end
  local aim = ns.Arrow and ns.Arrow.target
  local route, line = ns.Facade.Route, ns.RouteLine
  if not aim and route and line and line.step then aim = route:Point(line.step) end
  if aim and aim.uiMapId then out[#out + 1] = aim end
  return out
end

--- Names the nearest marked mob on the step frame (dangerWarning), and plays the alert sound for it at most once per
--- mob per SOUND_EVERY seconds (dangerWarningSound); journalled as `danger-near` when the mob named changes.
function DangerPins:Check()
  local line = ns.RouteLine
  if not ns.Features:IsOn("dangerWarning") then
    self.near = nil
    if line and line.SetDanger then line:SetDanger(nil) end
    return
  end
  local where, faction, level = places(), api.PlayerFaction(), self.level or api.PlayerLevel() or 1
  local maps, best, bestYards, bestMap = {}, nil, nil, nil
  for _, p in ipairs(where) do
    if not maps[p.uiMapId] then
      maps[p.uiMapId] = true
      local answer = rowsOn(p.uiMapId, faction)
      local row, d = DangerPins.Nearest(answer and answer.value, p.uiMapId, level, where, api.YardsBetween)
      if row and (not bestYards or d < bestYards) then best, bestYards, bestMap = row, d, p.uiMapId end
    end
  end
  local key = best and string.format("%s:%s:%.3f:%.3f", best.name, tostring(bestMap), best.x, best.y) or nil
  if key ~= self.near then
    self.near = key
    if key then ns.Journal:Append("danger-near", best.name, { uiMapId = bestMap, yards = math.floor(bestYards), level = level }) end
  end
  if line and line.SetDanger then line:SetDanger(best and { name = best.name, text = DangerPins.Warning(best) } or nil) end
  if best and ns.Features:IsOn("dangerWarningSound") then
    self.heard = self.heard or {}
    local now = api.Now()
    if not self.heard[key] or now - self.heard[key] >= DangerPins.SOUND_EVERY then
      self.heard[key] = now
      api.AlertSound()
    end
  end
end

local function refresh() DangerPins:Refresh() end
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA" }) do ns.Events:On(event, refresh) end
ns.Events:On("PLAYER_LEVEL_UP", function(level) DangerPins:Refresh(level) end)
ns.Features:OnChange("dangerPins", refresh)
ns.Features:OnChange("dangerWarning", function() DangerPins:Check() end)

-- The player moves: every two seconds the warning looks again, as the minimap pins do (Display/MapPins.lua).
if api.Ticker then
  ns.Events:On("PLAYER_ENTERING_WORLD", function()
    if DangerPins.ticker then return end
    DangerPins.ticker = api.Ticker(2, api.Protect("danger warning", function() DangerPins:Check() end))
  end)
end

ns.DangerPins = DangerPins
ns.Boot:Step("Features\\Survival\\Dangers.lua")
