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
