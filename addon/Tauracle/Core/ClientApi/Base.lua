-- ClientApi: the only files that call game APIs (Core/ClientApi/*.lua). Everything else asks this table, so tests
-- swap in a stub. This file creates the table and its helpers; each area file adds its own calls.
-- A value the game marks secret (Midnight-era restriction) comes back as nil.
local _, ns = ...

local function plain(value)
  if issecretvalue and issecretvalue(value) then return nil end
  return value
end

local ClientApi = { plain = plain }
ns.ClientApi = ClientApi

function ClientApi.Now() return time() end
function ClientApi.InCombat() return plain(InCombatLockdown()) == true end

function ClientApi.PlayerLevel() return plain(UnitLevel("player")) end
function ClientApi.PlayerName() return plain(UnitName("player")) end

function ClientApi.PlayerClass()
  local _, classFile = UnitClass("player")
  return plain(classFile)
end

function ClientApi.PlayerFaction() return plain(UnitFactionGroup("player")) end

--- The player's money in copper.
function ClientApi.Money() return plain(GetMoney()) or 0 end

--- The player's reaction with a faction (4 Neutral, 5 Friendly, 6 Honored, ...) and its name, or nil.
function ClientApi.FactionStanding(factionId)
  local data = C_Reputation and C_Reputation.GetFactionDataByID and C_Reputation.GetFactionDataByID(factionId)
  if not data then return nil end
  return plain(data.reaction), plain(data.name)
end

function ClientApi.PlayerRaceId()
  local _, _, raceId = UnitRace("player")
  return plain(raceId)
end

function ClientApi.PlayerClassId()
  local _, _, classId = UnitClass("player")
  return plain(classId)
end

--- The race the game names in filters ("Tauren", "Scourge", "NightElf"), not the localized name.
function ClientApi.PlayerRaceFile()
  local _, raceFile = UnitRace("player")
  return plain(raceFile)
end

function ClientApi.PlayerGender()
  local sex = plain(UnitSex("player"))
  return (sex == 2 and "MALE") or (sex == 3 and "FEMALE") or nil
end

function ClientApi.Locale() return GetLocale() end

--- Experience into the current level, and the experience the level needs.
--- Whether the player has a living enemy targeted (one they can attack).
function ClientApi.HostileTarget()
  return plain(UnitExists("target")) == true and plain(UnitCanAttack("player", "target")) == true and plain(UnitIsDead("target")) ~= true
end

--- How the unit named `name` is in sight: "target" when the player targets it, "nameplate" when one of the shown
--- nameplates is its, else nil. The plate's unit token is namePlateUnitToken, else its UnitFrame's unit (UNVERIFIED on
--- 1.60.1; friendly nameplates are off by default).
function ClientApi.UnitInSight(name)
  if not name then return nil end
  if plain(UnitName("target")) == name then return "target" end
  local plates = C_NamePlate and C_NamePlate.GetNamePlates and C_NamePlate.GetNamePlates() or {}
  for _, plate in ipairs(plates) do
    local unit = plate.namePlateUnitToken or (plate.UnitFrame and plate.UnitFrame.unit)
    if unit and plain(UnitName(unit)) == name then return "nameplate" end
  end
  return nil
end

function ClientApi.PlayerXP() return plain(UnitXP("player")) or 0, plain(UnitXPMax("player")) or 1 end

--- Runs fn once after `seconds`.
function ClientApi.After(seconds, fn) C_Timer.After(seconds, fn) end

--- Runs fn every `seconds` until the returned ticker is cancelled.
function ClientApi.Ticker(seconds, fn) return C_Timer.NewTicker(seconds, fn) end

--- Whether the player is in a dungeon, raid, battleground or arena (where unit data is secret on Forever).
function ClientApi.InInstance() return plain(IsInInstance()) == true end

--- The class name in the game's language ("Druid").
function ClientApi.PlayerClassName() return plain((UnitClass("player"))) end

-- Tauracle's own failures are caught here so none reaches the game's error handler (which, replaced or
-- reached in combat, can taint Blizzard code). ClientApi.OnError(where, message) hears the first per place.
local errorCount, reportedAt = 0, {}

--- fn wrapped so a failure returns nil, is counted, and is reported once for `where`.
function ClientApi.Protect(where, fn)
  local function finish(ok, ...)
    if ok then return ... end
    errorCount = errorCount + 1
    if not reportedAt[where] and ClientApi.OnError then
      reportedAt[where] = true
      ClientApi.OnError(where, tostring((...)))
    end
    return nil
  end
  return function(...) return finish(pcall(fn, ...)) end
end

function ClientApi.ErrorCount() return errorCount end

function ClientApi.HasBit(mask, bitValue) return bit.band(mask, bitValue) ~= 0 end

--- Whether this client has the event; registering one it does not have raises an error.
function ClientApi.IsEventKnown(event)
  if C_EventUtils and C_EventUtils.IsEventValid then return C_EventUtils.IsEventValid(event) == true end
  return true
end

ns.Boot:Step("Core\\ClientApi\\Base.lua")
