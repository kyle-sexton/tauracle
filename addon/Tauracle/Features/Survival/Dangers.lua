-- Dangerous mobs on the world map: RestedXP's elites, rares and patrols with its notes ("Charge / Stun") on the map of
-- the zone the player is in, as RestedXP loads them per zone, keeping only the mobs that threaten the player's level. One pin per
-- place: a patrol shows at the start of its path, and pins within the merge radius draw as one (Display/MapPins.lua).
-- World map only, as RestedXP draws them. The data is unverified on Forever, so each pin carries the mark.
-- Near the player or the step's aim, the nearest marked one (an elite, rare, boss or patrol) is named on the step
-- frame (Display/RouteLine.lua), with an optional sound; with none, the nearest pack of the mobs the step asks the
-- player to kill (many of their spawns in one spot), with an alert on screen.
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

-- How many spawns of the step's kill mobs one spot holds to count as a pack. Basis: judgment (four or more spawns in
-- one objective dot pull several mobs at once), to tune in play.
DangerPins.PACK_SPAWNS = 4

--- The packs among `kills` (Route:Kills, { { name, points } }) on uiMapId: the spots their spawns group into, as the
--- objective dots group them (QuestObjectives.Cluster), holding at least PACK_SPAWNS spawns. Each is { uiMapId, x, y,
--- n (spawns), name (the mob with the most spawns there, the first of a tie), kinds (how many mobs) }.
function DangerPins.Packs(kills, uiMapId)
  local objectives, points, out = ns.QuestObjectives, {}, {}
  if not objectives then return out end
  for _, kill in ipairs(kills or {}) do
    for _, p in ipairs(kill.points or {}) do
      if p.uiMapId == uiMapId then points[#points + 1] = { uiMapId = uiMapId, x = p.x, y = p.y, name = kill.name or "?" } end
    end
  end
  for _, spot in ipairs(objectives.Cluster(points, objectives.CLUSTER_RADIUS)) do
    if spot.n >= DangerPins.PACK_SPAWNS then
      local count, order = {}, {}
      for _, p in ipairs(spot.points) do
        if not count[p.name] then count[p.name], order[#order + 1] = 0, p.name end
        count[p.name] = count[p.name] + 1
      end
      local name = order[1]
      for _, other in ipairs(order) do if count[other] > count[name] then name = other end end
      out[#out + 1] = { uiMapId = uiMapId, x = spot.x, y = spot.y, n = spot.n, name = name, kinds = #order }
    end
  end
  return out
end

--- The step frame's words for a pack: "Bloodfury Harpy pack (6 spawns) near", "... (12 spawns, 3 kinds) near".
function DangerPins.PackWarning(pack)
  return string.format("%s pack (%d spawns%s) near", pack.name, pack.n, pack.kinds > 1 and (", " .. pack.kinds .. " kinds") or "")
end

--- The nearest pack of `kills` within NEAR_YARDS of any of `places` (MapPoints), `yards(a, b)` measuring; returns the
--- pack (Packs) and its yards, or nil.
function DangerPins.NearestPack(kills, places, yards)
  local best, bestYards, maps = nil, nil, {}
  for _, at in ipairs(places) do
    if not maps[at.uiMapId] then
      maps[at.uiMapId] = true
      for _, pack in ipairs(DangerPins.Packs(kills, at.uiMapId)) do
        for _, place in ipairs(places) do
          local d = yards(pack, place)
          if d and d <= DangerPins.NEAR_YARDS and (not bestYards or d < bestYards) then best, bestYards = pack, d end
        end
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

-- The mobs the step on the step frame asks the player to kill (Route:Kills).
local function kills()
  local route, line = ns.Facade.Route, ns.RouteLine
  local step = line and line.step
  return (step and route and route.Kills) and route:Kills(step) or {}
end

-- Whether `key` was last heard SOUND_EVERY seconds ago or more (or never), marking it heard now when it was.
local function due(self, key)
  self.heard = self.heard or {}
  local now = api.Now()
  if self.heard[key] and now - self.heard[key] < DangerPins.SOUND_EVERY then return false end
  self.heard[key] = now
  return true
end

-- The nearest marked mob near `where`: the row, its yards and its map, or nil.
local function nearestMarked(self, where)
  local faction, level = api.PlayerFaction(), self.level or api.PlayerLevel() or 1
  local maps, best, bestYards, bestMap = {}, nil, nil, nil
  for _, p in ipairs(where) do
    if not maps[p.uiMapId] then
      maps[p.uiMapId] = true
      local answer = rowsOn(p.uiMapId, faction)
      local row, d = DangerPins.Nearest(answer and answer.value, p.uiMapId, level, where, api.YardsBetween)
      if row and (not bestYards or d < bestYards) then best, bestYards, bestMap = row, d, p.uiMapId end
    end
  end
  return best, bestYards, bestMap, level
end

--- Names on the step frame the nearest marked mob (dangerWarning), else the nearest pack of the step's kill mobs
--- (dangerPackWarning); `self.shown` keeps the words. A marked mob plays the alert sound at most once per mob per
--- SOUND_EVERY seconds (dangerWarningSound); a pack named shows the on-screen alert at most once per spot per
--- SOUND_EVERY. Journalled as `danger-near` when the mob named changes, `danger-pack` when the pack does.
function DangerPins:Check()
  local line = ns.RouteLine
  local warn, packs = ns.Features:IsOn("dangerWarning"), ns.Features:IsOn("dangerPackWarning")
  local where = (warn or packs) and places() or {}
  local best, bestYards, bestMap, level
  if warn then best, bestYards, bestMap, level = nearestMarked(self, where) end
  local key = best and string.format("%s:%s:%.3f:%.3f", best.name, tostring(bestMap), best.x, best.y) or nil
  if key ~= self.near then
    self.near = key
    if key then ns.Journal:Append("danger-near", best.name, { uiMapId = bestMap, yards = math.floor(bestYards), level = level }) end
  end
  local pack, packYards
  if packs then pack, packYards = DangerPins.NearestPack(kills(), where, api.YardsBetween) end
  local packKey = pack and string.format("pack:%s:%s:%.3f:%.3f", pack.name, tostring(pack.uiMapId), pack.x, pack.y) or nil
  if packKey ~= self.pack then
    self.pack = packKey
    if packKey then
      ns.Journal:Append("danger-pack", pack.name, { uiMapId = pack.uiMapId, x = pack.x, y = pack.y, spawns = pack.n,
        kinds = pack.kinds, yards = math.floor(packYards) })
    end
  end
  local shown = (best and { name = best.name, text = DangerPins.Warning(best) })
    or (pack and { name = pack.name, text = DangerPins.PackWarning(pack) }) or nil
  self.shown = shown and shown.text or nil
  if line and line.SetDanger then line:SetDanger(shown) end
  if best and ns.Features:IsOn("dangerWarningSound") and due(self, key) then api.AlertSound() end
  if pack and not best and ns.Alert and due(self, packKey) then ns.Alert:Show(DangerPins.PackWarning(pack)) end
end

-- Seconds after leaving combat in which a death still counts as in that fight: the game can end combat before
-- PLAYER_DEAD arrives. Basis: judgment.
DangerPins.COMBAT_GRACE = 2

--- One `death` entry: where (uiMapId, x, y), the level, the route step on the step frame (its id, its guide index and
--- its place in the route), the danger line then shown ("none" without one), and the seconds since the fight began
--- when the player died in or just after combat (omitted otherwise).
function DangerPins:Death()
  local uiMapId, x, y = api.PlayerMapPosition()
  local route = ns.Facade.Route
  local current = route and route.current
  local step = current and current.value
  local now = api.Now()
  local fighting = self.combatFrom and (not self.combatTo or now - self.combatTo <= DangerPins.COMBAT_GRACE)
  ns.Journal:Append("death", step and step.id or "no step", {
    uiMapId = uiMapId, x = x, y = y, level = api.PlayerLevel(), step = step and step.id, index = step and step.index,
    position = current and current.position, danger = self.shown or "none",
    combatSeconds = fighting and (now - self.combatFrom) or nil,
  })
end

ns.Events:On("PLAYER_REGEN_DISABLED", function() DangerPins.combatFrom, DangerPins.combatTo = api.Now(), nil end)
ns.Events:On("PLAYER_REGEN_ENABLED", function() DangerPins.combatTo = api.Now() end)
ns.Events:On("PLAYER_DEAD", function() DangerPins:Death() end)

local function refresh() DangerPins:Refresh() end
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA" }) do ns.Events:On(event, refresh) end
ns.Events:On("PLAYER_LEVEL_UP", function(level) DangerPins:Refresh(level) end)
ns.Features:OnChange("dangerPins", refresh)
ns.Features:OnChange("dangerWarning", function() DangerPins:Check() end)
ns.Features:OnChange("dangerPackWarning", function() DangerPins:Check() end)

-- The player moves: every two seconds the warning looks again, as the minimap pins do (Display/MapPins.lua).
if api.Ticker then
  ns.Events:On("PLAYER_ENTERING_WORLD", function()
    if DangerPins.ticker then return end
    DangerPins.ticker = api.Ticker(2, api.Protect("danger warning", function() DangerPins:Check() end))
  end)
end

ns.DangerPins = DangerPins
ns.Boot:Step("Features\\Survival\\Dangers.lua")
