-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Automation.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Quests/Options.lua
-- loads: addon/Tauracle/Features/Gear/Options.lua
-- loads: addon/Tauracle/Features/Training/Options.lua
-- loads: addon/Tauracle/Features/Talents/Options.lua
-- loads: addon/Tauracle/Features/Gathering/Options.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Automation/Options.lua
-- loads: addon/Tauracle/Features/Settings/Options.lua
-- loads: addon/Tauracle/Features/CombatSetup/Options.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Display/MapPins.lua
-- loads: addon/Tauracle/Sources/GatherLite/Adapter.lua
-- loads: addon/Tauracle/Features/Gathering/Service.lua
-- loads: addon/Tauracle/Features/Gathering/Pins.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
api.Now = function() return 1 end
api.InCombat = function() return false end
api.PlayerMapId = function() return 1413 end
local professions = { mining = 60 }
api.GatheringSkill = function(skill) return professions[skill] or 0 end

local drawn = {}
ns.MapPins.renderer = {
  Clear = function(_, layer) drawn[layer] = {} end,
  Draw = function(_, layer, pin) drawn[layer][#drawn[layer] + 1] = pin end,
}

ns.GatherObjects = {
  [1731] = { kind = "ore", name = "copper_vein", minSkill = 1, icon = "Ore\\copper" },
  [2055] = { kind = "ore", name = "copper_vein", minSkill = 1, icon = "Ore\\copper" },
  [1732] = { kind = "ore", name = "tin_vein", minSkill = 65, icon = "Ore\\tin" },
  [1617] = { kind = "herb", name = "silverleaf", minSkill = 1, icon = "Herb\\silverleaf" },
  [2843] = { kind = "container", name = "battered_chest", icon = "Open\\Chest" },
}
ns.GatherNodes = {
  [1731] = { [1413] = { 0.5, 0.25, 0.51, 0.26 }, [1411] = { 0.1, 0.1 } },
  [2055] = { [1413] = { 0.5001, 0.2501 } },
  [1617] = { [1413] = { 0.3, 0.3 } },
  [2843] = { [1413] = { 0.7, 0.7 } },
  [1732] = { [1413] = { 0.9, 0.9 } },
}

TauracleJournal = nil
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.GatherLite)
registry:Load()
ns.Sources = registry

describe("Gathering", function()
  it("lists the nodes on a map with their kind and point", function()
    local nodes = Tauracle.Gathering:NodesOn(1413)
    local kinds = {}
    for _, n in ipairs(nodes) do kinds[n.kind] = (kinds[n.kind] or 0) + 1 end
    expect(kinds.ore).to_equal(3)
    expect(kinds.container).to_equal(1)
    expect(kinds.herb).to_be_nil()
  end)

  it("draws two objects at one spot as one pin, with the node's icon", function()
    ns.GatheringPins:Refresh()
    local pins = drawn.gathering
    expect(#pins).to_equal(3)
    expect(pins[1].icon).to_equal("Ore\\copper")
    expect(pins[1].minimap).to_equal(true)
  end)

  it("shows herbs once the character has trained Herbalism", function()
    professions.herbalism = 1
    ns.GatheringPins:Refresh()
    expect(#drawn.gathering).to_equal(4)
    professions.herbalism = nil
  end)

  it("hides nodes above the character's skill and shows them once it is reached", function()
    for _, n in ipairs(Tauracle.Gathering:NodesOn(1413)) do expect(n.name == "tin_vein").to_equal(false) end
    professions.mining = 65
    local tin = 0
    for _, n in ipairs(Tauracle.Gathering:NodesOn(1413)) do if n.name == "tin_vein" then tin = tin + 1 end end
    expect(tin).to_equal(1)
    professions.mining = 60
  end)

  it("records the pin count for the map", function()
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.kind).to_equal("gather-pins")
    expect(last.data.uiMapId).to_equal(1413)
  end)
end)
