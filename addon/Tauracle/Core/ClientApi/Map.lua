local _, ns = ...
local ClientApi = ns.ClientApi
local plain = ClientApi.plain

function ClientApi.PlayerMapId() return plain(C_Map.GetBestMapForUnit("player")) end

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

function ClientApi.BindLocation() return GetBindLocation and plain(GetBindLocation()) or nil end

function ClientApi.AreaName(areaId) return areaId and C_Map.GetAreaInfo and plain(C_Map.GetAreaInfo(areaId)) or nil end

function ClientApi.BoundAt(areaId)
  local bound, area = ClientApi.BindLocation(), ClientApi.AreaName(areaId)
  if not (bound and area) then return nil end
  return bound == area
end

function ClientApi.TaxiNodes()
  local nodes = {}
  for i = 1, plain(NumTaxiNodes()) or 0 do
    nodes[#nodes + 1] = { index = i, name = plain(TaxiNodeName(i)), kind = plain(TaxiNodeGetType(i)) }
  end
  return nodes
end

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

function ClientApi.MapPosFromWorld(instance, x, y, uiMapId)
  local hbd = ClientApi.Library("HereBeDragonsTauracle-2.0")
  if hbd then return hbd:GetZoneCoordinatesFromWorld(x, y, uiMapId) end
  if not (C_Map.GetMapPosFromWorldPos and CreateVector2D) then return nil end
  local _, position = C_Map.GetMapPosFromWorldPos(instance, CreateVector2D(y, x), uiMapId)
  if not position then return nil end
  local mx, my = position:GetXY()
  return plain(mx), plain(my)
end

function ClientApi.WorldToMap(instance, x, y, uiMapId)
  local hbd = ClientApi.Library("HereBeDragonsTauracle-2.0")
  if not (hbd and instance and x and y and uiMapId) then return nil end
  return hbd:GetZoneCoordinatesFromWorldInstance(x, y, instance, uiMapId)
end

function ClientApi.MapToWorld(uiMapId, x, y)
  local hbd = ClientApi.Library("HereBeDragonsTauracle-2.0")
  if not (hbd and uiMapId and x and y) then return nil end
  return hbd:GetWorldCoordinatesFromZone(x, y, uiMapId)
end

function ClientApi.PlayerWorldPosition()
  local hbd = ClientApi.Library("HereBeDragonsTauracle-2.0")
  if not hbd then return nil end
  local x, y, instance = hbd:GetPlayerWorldPosition()
  x, y, instance = plain(x), plain(y), plain(instance)
  if not (x and y and instance) then return nil end
  return x, y, instance
end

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

function ClientApi.SubZoneText() return plain(GetSubZoneText and GetSubZoneText()) or "" end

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

function ClientApi.MapType(uiMapId)
  local info = uiMapId and C_Map.GetMapInfo(uiMapId)
  return info and plain(info.mapType)
end

function ClientApi.YardsTo(uiMapId, x, y)
  local hbd = ClientApi.Library("HereBeDragonsTauracle-2.0")
  if not hbd then return nil end
  local px, py, playerMap = hbd:GetPlayerZonePosition()
  if not (px and playerMap) then return nil end
  return hbd:GetZoneDistance(playerMap, px, py, uiMapId, x, y)
end

function ClientApi.MapSize(uiMapId)
  local hbd = ClientApi.Library("HereBeDragonsTauracle-2.0")
  if not (hbd and uiMapId) then return nil end
  local width, height = hbd:GetZoneSize(uiMapId)
  if not (width and height and width > 0 and height > 0) then return nil end
  return width, height
end

function ClientApi.YardsBetween(a, b)
  local hbd = ClientApi.Library("HereBeDragonsTauracle-2.0")
  if not (hbd and a and b and a.uiMapId and b.uiMapId) then return nil end
  return hbd:GetZoneDistance(a.uiMapId, a.x, a.y, b.uiMapId, b.x, b.y)
end

local mapWatchers, watchedMap, mapWatcher = {}, false, nil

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

local GATHER_TRACKING = { [2580] = "mining", [2383] = "herbalism" }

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
