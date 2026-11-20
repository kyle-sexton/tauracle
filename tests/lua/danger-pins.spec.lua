-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Settings/Options.lua
-- loads: addon/Tauracle/Features/Survival/Options.lua
-- loads: addon/Tauracle/Display/MapPins.lua
-- loads: addon/Tauracle/Sources/RestedXP/Survival.lua
-- loads: addon/Tauracle/Features/Survival/Dangers.lua

local ns = __addon_ns
local api = ns.ClientApi
api.Now = function() return 1 end
api.InCombat = function() return false end
local level, map, faction = 10, 1429, "Alliance"
api.PlayerLevel = function() return level end
api.PlayerMapId = function() return map end
api.PlayerFaction = function() return faction end

local drawn = {}
ns.MapPins.renderer = {
  Clear = function(_, layer) drawn[layer] = {} end,
  Draw = function(_, layer, pin) drawn[layer][#drawn[layer] + 1] = pin end,
}

-- Rows in the vendored shape: the level filter keeps a normal mob whose top level is at least the player's less 1,
-- and an elite, rare or boss whose top level is at least the player's less 3 (RestedXP Tips.lua:399, 456).
ns.RXPEmergency = { items = {}, spells = {} }
ns.RXPDangers = {
  Alliance = { [1429] = {
    { name = "Low Murloc", min = 7, max = 8, class = "Normal", x = 0.1, y = 0.1 },
    { name = "Even Murloc", min = 9, max = 9, class = "Normal", move = "Slow Patrol", x = 0.2, y = 0.2, patrol = true },
    { name = "Old Ogre", min = 6, max = 6, class = "Elite", x = 0.3, y = 0.3 },
    { name = "Ogre", min = 7, max = 7, class = "Elite", move = "Idle", notes = "Charge / Stun", x = 0.4, y = 0.4 },
    { name = "Ogre Mate", min = 12, max = 12, class = "Rare Elite", x = 0.403, y = 0.402 },
  } },
  Horde = { [1429] = { { name = "Horde Only", min = 20, max = 20, class = "Elite", x = 0.5, y = 0.5 } } },
}

TauracleJournal = nil
ns.Journal:Init()
ns.Settings:Use(ns.SettingsAdapters.Memory.New())
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.RestedXPSurvival)
registry:Load()
ns.Sources = registry

local function names(pins)
  local out = {}
  for i, pin in ipairs(pins) do out[i] = pin.title end
  return out
end

describe("Dangerous mobs on the map", function()
  it("keep only the mobs that threaten the player's level", function()
    local pins = ns.DangerPins:PinsFor(1429, 10, "Alliance")
    expect(names(pins)).to_equal({ "Even Murloc", "Ogre", "Ogre Mate" })
    expect(ns.DangerPins.Threat({ class = "Boss", max = 30 }, 33)).to_equal(true)
    expect(ns.DangerPins.Threat({ class = "Boss", max = 30 }, 34)).to_equal(false)
  end)

  it("show the player's faction's mobs only", function()
    expect(names(ns.DangerPins:PinsFor(1429, 10, "Horde"))).to_equal({ "Horde Only" })
  end)

  it("draw one pin per place, merging the mobs within the merge radius, each marked unverified", function()
    ns.DangerPins:Refresh()
    local pins = drawn.dangers
    expect(names(pins)).to_equal({ "Even Murloc", "Ogre" })
    expect(#pins[2].members).to_equal(1)
    expect(pins[2].members[1].title).to_equal("Ogre Mate")
    expect({ pins[1].unverified, pins[2].unverified }).to_equal({ true, true })
    expect(pins[2].lines).to_equal({ { "Ogre (7)" }, { "Elite - Idle", 1, 1, 1 }, { "Charge / Stun", 1, 0.82, 0 } })
    expect(pins[2].label).to_equal("7")
    expect(ns.DangerPins:PinsFor(1429, 10, "Alliance")[3].label).to_equal("12")
    expect(ns.DangerPins.count).to_equal(3)
  end)

  it("show on the world map only", function()
    for _, pin in ipairs(drawn.dangers) do expect(pin.minimap).to_be_nil() end
  end)

  it("follow the level the level-up event gives before the game's level catches up", function()
    ns.Events:Dispatch("PLAYER_LEVEL_UP", 12)
    expect(names(drawn.dangers)).to_equal({ "Ogre Mate" })
  end)

  it("clear with the switch off and come back with it on", function()
    ns.Settings:Set("dangerPins", false)
    expect(#drawn.dangers).to_equal(0)
    ns.Settings:Set("dangerPins", true)
    expect(names(drawn.dangers)).to_equal({ "Even Murloc", "Ogre" })
  end)

  it("journal the number of mobs marked when the map or the number changes", function()
    local counts = {}
    for _, e in ipairs(TauracleJournal.entries) do if e.kind == "danger-pins" then counts[#counts + 1] = e.data.count end end
    expect(counts).to_equal({ 3, 1, 0, 3 })
  end)
end)

-- 1000 yards across map 1429 in these tests.
local function yards(a, b)
  if a.uiMapId ~= b.uiMapId then return nil end
  return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) * 1000
end

local function rows() return ns.RXPDangers.Alliance[1429] end
local function at(x, y) return { uiMapId = 1429, x = x, y = y } end

describe("Dangerous mob near the step", function()
  it("names a marked mob by its kind and level: elites, rares and patrols, never a plain mob", function()
    local r = rows()
    expect({ ns.DangerPins.Warning(r[4]), ns.DangerPins.Warning(r[2]), ns.DangerPins.Warning(r[5]) }).to_equal({
      "Ogre (elite, lvl 7) near", "Even Murloc (patrol, lvl 9) near", "Ogre Mate (rare elite, lvl 12) near" })
    expect({ ns.DangerPins.Marked(r[1]), ns.DangerPins.Marked(r[2]), ns.DangerPins.Marked(r[3]) }).to_equal({ false, true, true })
  end)

  it("finds the nearest threatening marked mob within 100 yards of the player or of the step's aim", function()
    local nearest = function(level, places) local row = ns.DangerPins.Nearest(rows(), 1429, level, places, yards) return row and row.name end
    expect(nearest(10, { at(0.41, 0.41) })).to_equal("Ogre Mate")
    expect(nearest(10, { at(0.2, 0.25) })).to_equal("Even Murloc")
    -- Low Murloc is a plain mob and Even Murloc 141 yards off.
    expect(nearest(10, { at(0.1, 0.1) })).to_be_nil()
    expect(nearest(10, { at(0.1, 0.1), at(0.39, 0.36) })).to_equal("Ogre")
    -- Old Ogre (level 6) is no threat at 10.
    expect(nearest(10, { at(0.3, 0.32) })).to_be_nil()
  end)

  it("puts the nearest one on the step frame, and the sound once per mob per five minutes only with its switch on", function()
    local shown, sounds, clock = "none", 0, 1000
    ns.RouteLine = { SetDanger = function(_, d) shown = d and d.text or false end }
    api.YardsBetween = yards
    api.AlertSound = function() sounds = sounds + 1 end
    api.Now = function() return clock end
    ns.Events:Dispatch("PLAYER_LEVEL_UP", 10)
    api.PlayerMapPosition = function() return 1429, 0.41, 0.41 end
    ns.DangerPins:Check()
    expect({ shown, sounds }).to_equal({ "Ogre Mate (rare elite, lvl 12) near", 0 })
    ns.Settings:Set("dangerWarningSound", true)
    ns.DangerPins:Check()
    clock = 1100
    ns.DangerPins:Check()
    expect(sounds).to_equal(1)
    clock = 1301
    ns.DangerPins:Check()
    expect(sounds).to_equal(2)
    api.PlayerMapPosition = function() return 1429, 0.1, 0.1 end
    ns.DangerPins:Check()
    expect(shown).to_equal(false)
    ns.Settings:Set("dangerWarningSound", false)
  end)

  it("reads the aim from the route arrow", function()
    local shown
    ns.RouteLine = { SetDanger = function(_, d) shown = d and d.text or false end }
    ns.Arrow = { target = at(0.2, 0.22) }
    ns.DangerPins:Check()
    expect(shown).to_equal("Even Murloc (patrol, lvl 9) near")
    ns.Arrow = nil
  end)

  it("clears the warning with Warn me near dangerous mobs off", function()
    local shown
    ns.RouteLine = { SetDanger = function(_, d) shown = d and d.text or false end }
    api.PlayerMapPosition = function() return 1429, 0.41, 0.41 end
    ns.Settings:Set("dangerWarning", false)
    ns.DangerPins:Check()
    expect(shown).to_equal(false)
    ns.Settings:Set("dangerWarning", true)
    ns.DangerPins:Check()
    expect(shown).to_equal("Ogre Mate (rare elite, lvl 12) near")
  end)
end)
