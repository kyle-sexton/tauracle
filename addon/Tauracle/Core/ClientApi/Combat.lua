local _, ns = ...
local ClientApi = ns.ClientApi
local plain = ClientApi.plain

local function plainEach(n, ...)
  if n == 0 then return end
  return plain((...)), plainEach(n - 1, select(2, ...))
end

function ClientApi.CombatLogEvent()
  local get = CombatLogGetCurrentEventInfo or (C_CombatLog and C_CombatLog.GetCurrentEventInfo)
  if not get then return nil end
  return plainEach(select("#", get()), get())
end

function ClientApi.PlayerGuid() return plain(UnitGUID("player")) end

function ClientApi.UnitInfo(unit)
  if plain(UnitExists(unit)) ~= true then return nil end
  local guid = plain(UnitGUID(unit))
  if not guid then return nil end
  return { guid = guid, name = plain(UnitName(unit)), level = plain(UnitLevel(unit)),
    classification = plain(UnitClassification(unit)), npcId = ClientApi.NpcIdFromGuid(guid) }
end

local LOOKED = { "target", "focus", "mouseover", "targettarget", "pettarget", "party1target", "party2target",
  "party3target", "party4target" }

function ClientApi.VisibleUnits()
  local out = {}
  for _, unit in ipairs(LOOKED) do out[#out + 1] = ClientApi.UnitInfo(unit) end
  for _, plate in ipairs(C_NamePlate and C_NamePlate.GetNamePlates and C_NamePlate.GetNamePlates() or {}) do
    local unit = plate.namePlateUnitToken or (plate.UnitFrame and plate.UnitFrame.unit)
    out[#out + 1] = unit and ClientApi.UnitInfo(unit) or nil
  end
  return out
end

function ClientApi.UnitBrief(unit)
  local _, classFile = UnitClass(unit)
  local health, maximum = plain(UnitHealth(unit)), plain(UnitHealthMax(unit))
  return { level = plain(UnitLevel(unit)), class = plain(classFile), dead = plain(UnitIsDeadOrGhost(unit)) == true,
    health = (health and maximum and maximum > 0) and math.floor(health * 100 / maximum + 0.5) or nil }
end

function ClientApi.FormName()
  local index = GetShapeshiftForm and plain(GetShapeshiftForm()) or 0
  if not index or index <= 0 then return nil end
  local _, _, _, spellId = GetShapeshiftFormInfo(index)
  spellId = plain(spellId)
  return spellId and ClientApi.SpellName(spellId) or nil
end

function ClientApi.PlayerMaxima()
  return plain(UnitHealthMax("player")), plain(UnitPowerMax("player", 0))
end

function ClientApi.ZoneText() return plain(GetZoneText and GetZoneText()) or "" end

ns.Boot:Step("Core\\ClientApi\\Combat.lua")
