local _, ns = ...

local function plain(value)
  if issecretvalue and issecretvalue(value) then return nil end
  return value
end

local ClientApi = { plain = plain }
ns.ClientApi = ClientApi

function ClientApi.NumberedFrame(prefix, index)
  -- outside-limit: the game names these frames by a prefix and a number
  -- selene: allow(global_usage)
  return _G[prefix .. index]
end

function ClientApi.Now() return time() end
function ClientApi.InCombat() return plain(InCombatLockdown()) == true end

function ClientApi.PlayerLevel() return plain(UnitLevel("player")) end
function ClientApi.PlayerName() return plain(UnitName("player")) end

function ClientApi.PlayerClass()
  local _, classFile = UnitClass("player")
  return plain(classFile)
end

function ClientApi.PlayerFaction() return plain(UnitFactionGroup("player")) end

function ClientApi.Money() return plain(GetMoney()) or 0 end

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

function ClientApi.PlayerRaceFile()
  local _, raceFile = UnitRace("player")
  return plain(raceFile)
end

function ClientApi.PlayerGender()
  local sex = plain(UnitSex("player"))
  return (sex == 2 and "MALE") or (sex == 3 and "FEMALE") or nil
end

function ClientApi.Locale() return GetLocale() end

function ClientApi.HostileTarget()
  return plain(UnitExists("target")) == true
    and plain(UnitCanAttack("player", "target")) == true
    and plain(UnitIsDead("target")) ~= true
end

function ClientApi.NameplateUnits()
  local units = {}
  for _, plate in ipairs(C_NamePlate and C_NamePlate.GetNamePlates and C_NamePlate.GetNamePlates() or {}) do
    units[#units + 1] = plate.namePlateUnitToken or (plate.UnitFrame and plate.UnitFrame.unit) or nil
  end
  return units
end

function ClientApi.UnitInSight(name)
  if not name then return nil end
  if plain(UnitName("target")) == name then return "target" end
  for _, unit in ipairs(ClientApi.NameplateUnits()) do
    if plain(UnitName(unit)) == name then return "nameplate" end
  end
  return nil
end

function ClientApi.PlayerXP() return plain(UnitXP("player")) or 0, plain(UnitXPMax("player")) or 1 end

function ClientApi.RestedXP() return GetXPExhaustion and plain(GetXPExhaustion()) or 0 end

function ClientApi.Milliseconds() return debugprofilestop and debugprofilestop() or 0 end

function ClientApi.After(seconds, fn) C_Timer.After(seconds, fn) end

function ClientApi.Coalesced(seconds, fn)
  local queued = false
  return function()
    if queued then return end
    queued = true
    ClientApi.After(seconds, function()
      queued = false
      fn()
    end)
  end
end

function ClientApi.Ticker(seconds, fn) return C_Timer.NewTicker(seconds, fn) end

function ClientApi.InInstance() return plain(IsInInstance()) == true end

function ClientApi.PlayerClassName() return plain((UnitClass("player"))) end

local errorCount, reportedAt = 0, {}
local running, lastStarted, startedBefore = {}, nil, nil

function ClientApi.Protect(where, fn)
  local function finish(ok, ...)
    running[#running] = nil
    if ok then return ... end
    errorCount = errorCount + 1
    if not reportedAt[where] and ClientApi.OnError then
      reportedAt[where] = true
      ClientApi.OnError(where, tostring((...)))
    end
    return nil
  end
  return function(...)
    running[#running + 1] = where
    startedBefore, lastStarted = lastStarted, where
    return finish(pcall(fn, ...))
  end
end

function ClientApi.HandlerTrace() return table.concat(running, ">", 1, math.max(#running - 1, 0)), startedBefore end

function ClientApi.BlockedContext()
  local stack = debugstack and debugstack(2, 12, 0) or ""
  return {
    combat = ClientApi.InCombat(),
    dead = plain(UnitIsDeadOrGhost("player")) == true,
    stack = string.sub(stack, 1, 1200),
  }
end

function ClientApi.ErrorCount() return errorCount end

function ClientApi.HasBit(mask, bitValue)
  if bitValue >= 4294967296 then return math.floor(mask / bitValue) % 2 == 1 end
  return bit.band(mask % 4294967296, bitValue) ~= 0
end

function ClientApi.IsEventKnown(event)
  if C_EventUtils and C_EventUtils.IsEventValid then return C_EventUtils.IsEventValid(event) == true end
  return true
end

function ClientApi.AddOnLoaded(name)
  local isLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
  return isLoaded ~= nil and plain(isLoaded(name)) == true
end

function ClientApi.EachBagSlot(fn)
  for bag = 0, 4 do
    for slot = 1, C_Container.GetContainerNumSlots(bag) do
      fn(bag, slot)
    end
  end
end

function ClientApi.ItemSpell(itemId)
  local itemSpell = (C_Item and C_Item.GetItemSpell) or GetItemSpell
  return itemSpell and plain((itemSpell(itemId))) or nil
end

function ClientApi.QuestLogSize()
  local count = C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetNumQuestLogEntries() or GetNumQuestLogEntries()
  return plain(count) or 0
end

function ClientApi.UsableTooltip()
  if GameTooltip and not (GameTooltip.IsForbidden and GameTooltip:IsForbidden()) then return GameTooltip end
  return nil
end

function ClientApi.ShowTooltip(owner, fill, lines)
  local tip = ClientApi.UsableTooltip()
  if not tip then return end
  tip:SetOwner(owner, "ANCHOR_RIGHT")
  fill(tip)
  for _, line in ipairs(lines or {}) do
    tip:AddLine(line, 0.8, 0.8, 0.8, true)
  end
  tip:Show()
end

function ClientApi.MakeDraggable(frame, onStop)
  frame:SetMovable(true)
  frame:SetClampedToScreen(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", function(f) f:StartMoving() end)
  frame:SetScript("OnDragStop", function(f)
    f:StopMovingOrSizing()
    if onStop then onStop(f) end
  end)
end

local FORBIDDEN_ON_SECRET_VALUE_CLIENTS = { COMBAT_LOG_EVENT_UNFILTERED = true }

function ClientApi.IsEventRestricted(event)
  return issecretvalue ~= nil and FORBIDDEN_ON_SECRET_VALUE_CLIENTS[event] == true
end

ns.Boot:Step("Core\\ClientApi\\Base.lua")
