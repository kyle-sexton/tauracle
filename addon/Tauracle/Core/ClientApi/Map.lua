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

ns.Boot:Step("Core\\ClientApi\\Map.lua")
