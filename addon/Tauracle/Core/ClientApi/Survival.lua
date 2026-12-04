local _, ns = ...
local ClientApi = ns.ClientApi
local plain = ClientApi.plain

function ClientApi.PlayerHealth()
  local health, maximum = UnitHealth("player"), UnitHealthMax("player")
  if issecretvalue and (issecretvalue(health) or issecretvalue(maximum)) then return nil, nil, true end
  return health, maximum, false
end

function ClientApi.PlayerMana()
  local mana, maximum = UnitPower("player", 0), UnitPowerMax("player", 0)
  if issecretvalue and (issecretvalue(mana) or issecretvalue(maximum)) then return nil, nil, true end
  return mana, maximum, false
end

function ClientApi.PlayerDead() return plain(UnitIsDeadOrGhost("player")) == true end

local function alphaPath()
  return UnitHealthPercent ~= nil and C_CurveUtil ~= nil and C_CurveUtil.CreateCurve ~= nil and Enum ~= nil
    and Enum.LuaCurveType ~= nil and Enum.LuaCurveType.Step ~= nil
end

function ClientApi.HealthProbe()
  local _, _, secret = ClientApi.PlayerHealth()
  return { check = issecretvalue ~= nil, secret = secret, alphaPath = alphaPath() }
end

ClientApi.HealthAlphaSupported = alphaPath

local curves = {}

function ClientApi.HealthAlpha(fraction)
  local curve = curves[fraction]
  if not curve then
    curve = C_CurveUtil.CreateCurve()
    curve:SetType(Enum.LuaCurveType.Step)
    curve:AddPoint(0, 1)
    curve:AddPoint(fraction, 0)
    curves[fraction] = curve
  end
  return UnitHealthPercent("player", false, curve)
end

function ClientApi.BreathLeft()
  return GetMirrorTimerProgress and plain(GetMirrorTimerProgress("BREATH")) or nil
end

function ClientApi.AlertSound()
  local kit = SOUNDKIT and SOUNDKIT.RAID_WARNING
  if kit and PlaySound then PlaySound(kit, "Master") end
  if FlashClientIcon then FlashClientIcon() end
end

function ClientApi.BagItemCounts()
  local counts = {}
  for bag = 0, 4 do
    for slot = 1, C_Container.GetContainerNumSlots(bag) do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      local id = info and plain(info.itemID)
      if id then counts[id] = (counts[id] or 0) + (plain(info.stackCount) or 1) end
    end
  end
  return counts
end

ns.Boot:Step("Core\\ClientApi\\Survival.lua")
