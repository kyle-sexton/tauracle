-- Health, breath, the bags' item counts and the alert sound, for the survival alerts (Features/Survival).
local _, ns = ...
local ClientApi = ns.ClientApi
local plain = ClientApi.plain

--- The player's health and maximum health, and whether the game hides them from Lua (secret, as Forever may in
--- combat): then both are nil and the third return is true.
function ClientApi.PlayerHealth()
  local health, maximum = UnitHealth("player"), UnitHealthMax("player")
  if issecretvalue and (issecretvalue(health) or issecretvalue(maximum)) then return nil, nil, true end
  return health, maximum, false
end

--- The player's mana and maximum mana, power type 0 read whatever power the form shows (a druid in Cat or Bear
--- Form keeps its mana), and whether the game hides them (then both are nil and the third return is true). A class
--- without mana has a maximum of 0.
function ClientApi.PlayerMana()
  local mana, maximum = UnitPower("player", 0), UnitPowerMax("player", 0)
  if issecretvalue and (issecretvalue(mana) or issecretvalue(maximum)) then return nil, nil, true end
  return mana, maximum, false
end

function ClientApi.PlayerDead() return plain(UnitIsDeadOrGhost("player")) == true end

-- The no-comparison path, as installed EnhanceQoL_Camelot.lua:1443-1468 reads health: a step curve turned into an
-- alpha by UnitHealthPercent, so a frame shows below a threshold without Lua ever comparing the secret value.
local function alphaPath()
  return UnitHealthPercent ~= nil and C_CurveUtil ~= nil and C_CurveUtil.CreateCurve ~= nil and Enum ~= nil
    and Enum.LuaCurveType ~= nil and Enum.LuaCurveType.Step ~= nil
end

--- What this client offers for reading health: { check = issecretvalue exists, secret = health is secret now,
--- alphaPath = the curve calls exist }.
function ClientApi.HealthProbe()
  local _, _, secret = ClientApi.PlayerHealth()
  return { check = issecretvalue ~= nil, secret = secret, alphaPath = alphaPath() }
end

--- Whether this client has the calls HealthAlpha needs.
ClientApi.HealthAlphaSupported = alphaPath

local curves = {}

--- An alpha of 1 while the player's health is below `fraction` (0..1) and 0 above it, possibly a secret value that only
--- a frame may take (SetAlpha), never to be compared; call only when HealthAlphaSupported().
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

--- Milliseconds of breath left while the breath timer runs, or nil.
function ClientApi.BreathLeft()
  return GetMirrorTimerProgress and plain(GetMirrorTimerProgress("BREATH")) or nil
end

--- The raid warning sound on the master channel, and the taskbar flash when the game is in the background (as
--- RestedXP's drowning warning plays them, Tips.lua:106-111).
function ClientApi.AlertSound()
  local kit = SOUNDKIT and SOUNDKIT.RAID_WARNING
  if kit and PlaySound then PlaySound(kit, "Master") end
  if FlashClientIcon then FlashClientIcon() end
end

--- { [itemId] = count } over the bags.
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
