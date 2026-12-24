local _, ns = ...

local ClientApi = ns.ClientApi
local plain = ClientApi.plain

local ROLES = { TANK = true, HEALER = true, DAMAGER = true }

local function roleOf(unit)
  if not UnitGroupRolesAssigned then return nil end
  local role = plain(UnitGroupRolesAssigned(unit))
  return ROLES[role] and role or nil
end

local function instanceType()
  if plain(IsInInstance()) ~= true or not GetInstanceInfo then return "none" end
  return plain(select(2, GetInstanceInfo())) or "none"
end

function ClientApi.GroupSnapshot()
  local raid = plain(IsInRaid()) == true
  local grouped = raid or plain(IsInGroup()) == true
  local snap = {
    grouped = grouped,
    raid = raid,
    size = grouped and (plain(GetNumGroupMembers()) or 1) or 1,
    instance = instanceType(),
    members = {},
  }
  if not grouped then return snap end
  local prefix, count = "party", plain(GetNumSubgroupMembers()) or 0
  if raid then
    prefix, count = "raid", snap.size
  end
  for i = 1, count do
    local unit = prefix .. i
    if plain(UnitExists(unit)) == true and plain(UnitIsUnit(unit, "player")) ~= true then
      local _, classFile, classId = UnitClass(unit)
      snap.members[#snap.members + 1] = {
        unit = unit,
        guid = plain(UnitGUID(unit)),
        class = plain(classFile),
        classId = plain(classId),
        role = roleOf(unit),
      }
    end
  end
  return snap
end

local function inspectWindowUp()
  local frame = InspectFrame
  return frame ~= nil and frame:IsShown() == true
end

function ClientApi.InspectStart(unit)
  if ClientApi.InCombat() or inspectWindowUp() or not (CanInspect and NotifyInspect) then return false end
  if plain(CanInspect(unit)) ~= true then return false end
  return ClientApi.Protect("InspectStart", function()
    NotifyInspect(unit)
    return true
  end)() == true
end

function ClientApi.InspectSpec(unit)
  local get = C_SpecializationInfo and C_SpecializationInfo.GetInspectSpecialization
  if not get then return nil end
  local ok, spec = pcall(get, unit)
  spec = ok and plain(spec) or nil
  return type(spec) == "number" and spec > 0 and spec or nil
end

function ClientApi.InspectDone()
  if ClearInspectPlayer and not inspectWindowUp() then ClientApi.Protect("InspectDone", ClearInspectPlayer)() end
end

function ClientApi.SpecInfo(classId, specId)
  local count = C_SpecializationInfo and C_SpecializationInfo.GetNumSpecializationsForClassID
  if not (classId and specId and count and GetSpecializationInfoForClassID) then return nil end
  local ok, n = pcall(count, classId)
  for i = 1, (ok and plain(n)) or 0 do
    local okInfo, id, name, _, _, role = pcall(GetSpecializationInfoForClassID, classId, i)
    if okInfo and plain(id) == specId then return plain(name), ROLES[plain(role)] and plain(role) or nil end
  end
  return nil
end

ns.Boot:Step("Core\\ClientApi\\Group.lua")
