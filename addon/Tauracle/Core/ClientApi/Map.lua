-- Maps and positions.
local _, ns = ...
local ClientApi = ns.ClientApi
local plain = ClientApi.plain

function ClientApi.PlayerMapId() return plain(C_Map.GetBestMapForUnit("player")) end

--- uiMapId, x, y (0..1) of the player on their current map, or nil (instances hide the position).
function ClientApi.PlayerMapPosition()
  local uiMapId = ClientApi.PlayerMapId()
  local position = uiMapId and C_Map.GetPlayerMapPosition(uiMapId, "player")
  if not position then return nil end
  local x, y = position:GetXY()
  return uiMapId, plain(x), plain(y)
end

function ClientApi.MapName(uiMapId)
  local info = uiMapId and C_Map.GetMapInfo(uiMapId)
  return info and plain(info.name)
end

--- The name of the place the hearthstone is bound at ("Thunder Bluff"), or nil.
function ClientApi.BindLocation() return GetBindLocation and plain(GetBindLocation()) or nil end

--- The name of area `areaId`, or nil.
function ClientApi.AreaName(areaId) return areaId and C_Map.GetAreaInfo and plain(C_Map.GetAreaInfo(areaId)) or nil end

--- Whether the hearthstone is bound at area `areaId` (GetBindLocation's name against C_Map.GetAreaInfo's, as
--- RestedXP's .bindlocation compares them); nil when either name is unknown.
function ClientApi.BoundAt(areaId)
  local bound, area = ClientApi.BindLocation(), ClientApi.AreaName(areaId)
  if not (bound and area) then return nil end
  return bound == area
end

--- The flight master's nodes while the taxi map is open: { index, name, kind } ("CURRENT", "REACHABLE", "NONE").
function ClientApi.TaxiNodes()
  local nodes = {}
  for i = 1, plain(NumTaxiNodes()) or 0 do
    nodes[#nodes + 1] = { index = i, name = plain(TaxiNodeName(i)), kind = plain(TaxiNodeGetType(i)) }
  end
  return nodes
end

--- The uiMapId of the continent a map lies on (Enum.UIMapType.Continent = 2), or nil.
function ClientApi.MapContinent(uiMapId)
  local info = uiMapId and C_Map.GetMapInfo(uiMapId)
  for _ = 1, 8 do
    if not info then return nil end
    local mapType, parent = plain(info.mapType), plain(info.parentMapID)
    if mapType == 2 then return plain(info.mapID) end
    if not parent or parent == 0 or mapType == nil or mapType < 2 then return nil end
    info = C_Map.GetMapInfo(parent)
  end
  return nil
end

--- A world point (x, y as RestedXP and HereBeDragons write them, on world `instance`) as 0..1 on uiMapId.
--- Through the vendored HereBeDragons when it loaded; else C_Map.GetMapPosFromWorldPos, whose vector is
--- (y, x) in that convention. nil when the point is not on the map.
function ClientApi.MapPosFromWorld(instance, x, y, uiMapId)
  local hbd = ClientApi.Library("HereBeDragonsTauracle-2.0")
  if hbd then return hbd:GetZoneCoordinatesFromWorld(x, y, uiMapId) end
  if not (C_Map.GetMapPosFromWorldPos and CreateVector2D) then return nil end
  local _, position = C_Map.GetMapPosFromWorldPos(instance, CreateVector2D(y, x), uiMapId)
  if not position then return nil end
  local mx, my = position:GetXY()
  return plain(mx), plain(my)
end

--- A world point (yards, HereBeDragons' convention) as 0..1 on uiMapId, only when it lies on that map's world
--- `instance` and inside the map; nil otherwise, or without the vendored HereBeDragons.
function ClientApi.WorldToMap(instance, x, y, uiMapId)
  local hbd = ClientApi.Library("HereBeDragonsTauracle-2.0")
  if not (hbd and instance and x and y and uiMapId) then return nil end
  return hbd:GetZoneCoordinatesFromWorldInstance(x, y, instance, uiMapId)
end

--- A point 0..1 on uiMapId as world yards and the world instance, or nil.
function ClientApi.MapToWorld(uiMapId, x, y)
  local hbd = ClientApi.Library("HereBeDragonsTauracle-2.0")
  if not (hbd and uiMapId and x and y) then return nil end
  return hbd:GetWorldCoordinatesFromZone(x, y, uiMapId)
end

--- The player's world position: x, y in yards and the world instance; nil when hidden (instances, secret values).
function ClientApi.PlayerWorldPosition()
  local hbd = ClientApi.Library("HereBeDragonsTauracle-2.0")
  if not hbd then return nil end
  local x, y, instance = hbd:GetPlayerWorldPosition()
  x, y, instance = plain(x), plain(y), plain(instance)
  if not (x and y and instance) then return nil end
  return x, y, instance
end

--- WorldVector for a world point (yards on `instance`): the turned direction and the distance, or nil.
function ClientApi.WorldVectorAt(instance, x, y)
  local hbd = ClientApi.Library("HereBeDragonsTauracle-2.0")
  if not hbd then return nil end
  local px, py, playerInstance = ClientApi.PlayerWorldPosition()
  if not px or playerInstance ~= instance then return nil end
  local angle, yards = hbd:GetWorldVector(instance, px, py, x, y)
  local facing = plain(GetPlayerFacing())
  if not (angle and yards and facing) then return nil end
  return angle - facing, yards
end

--- The name of the spot the player stands in ("Jangolode Mine"), "" between spots.
function ClientApi.SubZoneText() return plain(GetSubZoneText and GetSubZoneText()) or "" end

--- The zone map (Enum.UIMapType.Zone = 3) a map lies in: the map itself, or the first zone among its parents.
function ClientApi.MapZone(uiMapId)
  local info = uiMapId and C_Map.GetMapInfo(uiMapId)
  for _ = 1, 8 do
    if not info then return nil end
    local mapType, parent = plain(info.mapType), plain(info.parentMapID)
    if mapType == 3 then return plain(info.mapID) end
    if not parent or parent == 0 or mapType == nil or mapType < 3 then return nil end
    info = C_Map.GetMapInfo(parent)
  end
  return nil
end

--- Enum.UIMapType of a map (3 = Zone, 2 = Continent), or nil.
function ClientApi.MapType(uiMapId)
  local info = uiMapId and C_Map.GetMapInfo(uiMapId)
  return info and plain(info.mapType)
end

--- Yards from the player to a point (0..1 on uiMapId), or nil when either is unknown or on another world.
function ClientApi.YardsTo(uiMapId, x, y)
  local hbd = ClientApi.Library("HereBeDragonsTauracle-2.0")
  if not hbd then return nil end
  local px, py, playerMap = hbd:GetPlayerZonePosition()
  if not (px and playerMap) then return nil end
  return hbd:GetZoneDistance(playerMap, px, py, uiMapId, x, y)
end

--- Yards between two MapPoints ({ uiMapId, x, y }, 0..1), or nil when either is unknown or they lie on two worlds.
function ClientApi.YardsBetween(a, b)
  local hbd = ClientApi.Library("HereBeDragonsTauracle-2.0")
  if not (hbd and a and b and a.uiMapId and b.uiMapId) then return nil end
  return hbd:GetZoneDistance(a.uiMapId, a.x, a.y, b.uiMapId, b.x, b.y)
end

-- The world map is read from an own frame's OnUpdate, never through a hook on Blizzard's map frame (GatherLite's
-- worldmap.lua does the same, so its protected transitions are never tainted).
local mapWatchers, watchedMap, mapWatcher = {}, false, nil

--- Calls fn(uiMapId) when the world map opens on, or moves to, another map; fn(nil) when it closes.
function ClientApi.WatchWorldMap(fn)
  mapWatchers[#mapWatchers + 1] = ClientApi.Protect("world map watch", fn)
  if mapWatcher then return end
  mapWatcher = CreateFrame("Frame")
  local elapsed = 0
  mapWatcher:SetScript("OnUpdate", function(_, dt)
    elapsed = elapsed + dt
    if elapsed < 0.25 then return end
    elapsed = 0
    local map = WorldMapFrame and WorldMapFrame:IsVisible() and plain(WorldMapFrame:GetMapID()) or nil
    if map == watchedMap then return end
    watchedMap = map
    for _, watcher in ipairs(mapWatchers) do watcher(map) end
  end)
end

-- Find Minerals and Find Herbs, the tracking spells GatherLite's tracking.lua looks for.
local GATHER_TRACKING = { [2580] = "mining", [2383] = "herbalism" }

--- The minimap tracking as read: { active = whether any spell tracking is on, kinds = { mining = name, herbalism = name } }
--- naming the gathering trackers the character has; nil when this client has no tracking API. Read only: turning
--- tracking on (C_Minimap.SetTracking) is an acting call this addon never makes.
function ClientApi.GatheringTracking()
  if not (C_Minimap and C_Minimap.GetNumTrackingTypes and C_Minimap.GetTrackingInfo) then return nil end
  local out = { active = false, kinds = {} }
  for index = 1, plain(C_Minimap.GetNumTrackingTypes()) or 0 do
    local info = C_Minimap.GetTrackingInfo(index)
    if info then
      local id = plain(info.spellID)
      if not id and C_Spell and C_Spell.GetSpellName then
        for spellId in pairs(GATHER_TRACKING) do
          if plain(info.name) and plain(info.name) == C_Spell.GetSpellName(spellId) then id = spellId end
        end
      end
      if plain(info.active) and (plain(info.type) == "spell" or id) then out.active = true end
      if GATHER_TRACKING[id] then out.kinds[GATHER_TRACKING[id]] = plain(info.name) end
    end
  end
  return out
end

--- The direction to a point (0..1 on uiMapId) turned by the player's facing, in radians for
--- Texture:SetRotation, and the distance in yards, as RestedXP's arrow (RXPGuides map.lua:123-139). nil without
--- a facing (instances) or when the point is on another world.
function ClientApi.WorldVector(uiMapId, x, y)
  local hbd = ClientApi.Library("HereBeDragonsTauracle-2.0")
  if not hbd then return nil end
  local wx, wy, instance = hbd:GetWorldCoordinatesFromZone(x, y, uiMapId)
  local px, py, playerInstance = hbd:GetPlayerWorldPosition()
  if not (wx and px) or instance ~= playerInstance then return nil end
  local angle, yards = hbd:GetWorldVector(instance, px, py, wx, wy)
  local facing = plain(GetPlayerFacing())
  if not (angle and yards and facing) then return nil end
  return angle - facing, yards
end

--- Opens the world map on a map (uiMapId); it never moves the player. Call it out of combat (CombatQueue).
function ClientApi.OpenWorldMap(uiMapId)
  if OpenWorldMap then return OpenWorldMap(uiMapId) end
  if WorldMapFrame and ShowUIPanel then
    ShowUIPanel(WorldMapFrame)
    WorldMapFrame:SetMapID(uiMapId)
  end
end

ns.Boot:Step("Core\\ClientApi\\Map.lua")
