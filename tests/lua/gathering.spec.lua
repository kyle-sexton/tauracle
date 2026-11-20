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
-- loads: addon/Tauracle/Sources/Gathered/Adapter.lua
-- loads: addon/Tauracle/Features/Gathering/Learn.lua
-- loads: addon/Tauracle/Features/Gathering/Tracking.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
api.Now = function() return 1 end
api.InCombat = function() return false end
api.PlayerMapId = function() return 1413 end
api.PlayerMapPosition = function() return nil end
local professions = { mining = 60 }
api.GatheringSkill = function(skill) return professions[skill] or 0 end

local drawn = {}
ns.MapPins.renderer = {
  Clear = function(_, layer) drawn[layer] = {} end,
  Draw = function(_, layer, pin) drawn[layer][#drawn[layer] + 1] = pin end,
}

local copper = { kind = "ore", name = "copper_vein", label = "Copper Vein", aliases = { "Weak Copper Vein" }, minSkill = 1,
  levels = { 1, 25, 50, 100 }, icon = "Ore\\copper" }
ns.GatherObjects = {
  [1731] = copper,
  [2055] = copper,
  [1732] = { kind = "ore", name = "tin_vein", label = "Tin Vein", minSkill = 65, levels = { 65, 90, 115, 165 }, icon = "Ore\\tin" },
  [180582] = { kind = "fishing", name = "oily_blackmouth_school", label = "Oily Blackmouth School", icon = "Fish\\hook" },
  [1617] = { kind = "herb", name = "silverleaf", minSkill = 1, icon = "Herb\\silverleaf" },
  [2843] = { kind = "container", name = "battered_chest", icon = "Open\\Chest" },
}
ns.GatherNodes = {
  [1731] = { [1413] = { 0.5, 0.25, 0.51, 0.26 }, [1411] = { 0.1, 0.1 } },
  [2055] = { [1413] = { 0.5001, 0.2501 } },
  [1617] = { [1413] = { 0.3, 0.3 } },
  [2843] = { [1413] = { 0.7, 0.7 } },
  [1732] = { [1413] = { 0.9, 0.9 } },
  [180582] = { [1413] = { 0.2, 0.8 } },
}

TauracleJournal = nil
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.GatherLite)
registry:Register(ns.SourceAdapters.Gathered)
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

local function kinds()
  local out = {}
  for _, n in ipairs(Tauracle.Gathering:NodesOn(1413)) do out[n.kind] = (out[n.kind] or 0) + 1 end
  return out
end

describe("Gathering switches", function()
  it("hides one kind with its switch and shows fishing pools only with Fishing trained", function()
    expect(kinds()).to_equal({ ore = 3, container = 1 })
    professions.fishing = 1
    expect(kinds()).to_equal({ ore = 3, container = 1, fishing = 1 })
    ns.Features:Set("gatherFishing", false)
    ns.Features:Set("gatherContainer", false)
    expect(kinds()).to_equal({ ore = 3 })
    ns.Features:Set("gatherFishing", true)
    ns.Features:Set("gatherContainer", true)
    professions.fishing = nil
  end)

  it("never marks a resource on the ignore list", function()
    ns.Settings:Set("gathering.ignored", { copper_vein = true })
    expect(kinds()).to_equal({ container = 1 })
    ns.Settings:Set("gathering.ignored", {})
  end)

  it("offers every shipped resource by its English name for the ignore list", function()
    expect(ns.Settings:Option("gathering.ignored").choices().copper_vein).to_equal("Copper Vein")
  end)

  it("keeps gathering pins off the minimap and the zone map when their display switches are off", function()
    ns.Features:Set("gatheringMinimap", false)
    ns.Features:Set("gatheringWorldMap", false)
    ns.GatheringPins:Refresh()
    expect({ drawn.gathering[1].minimap, drawn.gathering[1].world }).to_equal({ false, false })
    ns.Features:Set("gatheringMinimap", true)
    ns.Features:Set("gatheringWorldMap", true)
    ns.GatheringPins:Refresh()
    expect({ drawn.gathering[1].minimap, drawn.gathering[1].world }).to_equal({ true, true })
  end)
end)

describe("Gathering skill-up colour", function()
  it("colours a node by GatherLite's tiers: red below, then orange, yellow, green and grey at each tier's skill", function()
    local tier = Tauracle.Gathering.Tier
    local levels = { 1, 25, 50, 100 }
    expect({ tier(levels, 0), tier(levels, 1), tier(levels, 24), tier(levels, 25), tier(levels, 50), tier(levels, 99), tier(levels, 100) })
      .to_equal({ "red", "orange", "orange", "yellow", "green", "green", "grey" })
    expect(tier(nil, 10)).to_be_nil()
  end)

  it("names the profession and skill in the pin tooltip, in the tier colour for the character's skill", function()
    professions.mining = 60
    local text, colour, t = Tauracle.Gathering:Requirement(copper)
    expect({ text, colour, t }).to_equal({ "Requires Mining (1)", { 0.12, 1, 0 }, "green" })
    expect(Tauracle.Gathering:Requirement(ns.GatherObjects[2843])).to_be_nil()
    ns.GatheringPins:Refresh()
    local pin
    for _, p in ipairs(drawn.gathering) do if p.title == "Copper Vein" then pin = p end end
    expect(pin.lines()).to_equal({ { "Copper Vein" }, { "Requires Mining (1)", 0.12, 1, 0 } })
  end)

  it("puts the same line on the tooltip of a tracking dot or node named after a resource", function()
    local text, colour = ns.GatherTracking.Line("Weak Copper Vein")
    expect({ text, colour }).to_equal({ "Requires Mining (1)", { 0.12, 1, 0 } })
    expect(ns.GatherTracking.Line("Peacebloom")).to_be_nil()
  end)
end)

describe("Gathering minimap count", function()
  it("journals the minimap count as the player walks, at most once a minute, so tools/journal.mjs can read it", function()
    local yards, clock = 150, 100
    api.Now = function() return clock end
    ns.MapPins:UpdateMinimap(function() return yards end)
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect({ last.kind, last.data.uiMapId, last.data.minimap }).to_equal({ "gather-pins", 1413, 3 })
    local entries = #TauracleJournal.entries
    yards, clock = 2000, 130
    ns.MapPins:UpdateMinimap(function() return yards end)
    expect(#TauracleJournal.entries).to_equal(entries)
    yards, clock = 150, 170
    ns.MapPins:UpdateMinimap(function() return yards end)
    yards, clock = 2000, 240
    ns.MapPins:UpdateMinimap(function() return yards end)
    last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.data.minimap).to_equal(0)
    api.Now = function() return 1 end
  end)
end)

describe("Gathering pins for the viewed map", function()
  it("draws the zone the world map shows, world map only, and clears it on the player's own map or a continent", function()
    api.MapType = function(id) return id == 1414 and 2 or 3 end
    ns.GatheringPins:View(1411)
    expect(#drawn["gathering:view"]).to_equal(1)
    expect(drawn["gathering:view"][1].minimap).to_equal(false)
    ns.GatheringPins:View(1414)
    expect(#drawn["gathering:view"]).to_equal(0)
    ns.GatheringPins:View(1411)
    ns.GatheringPins:View(1413)
    expect(#drawn["gathering:view"]).to_equal(0)
  end)
end)

describe("Gathering learned nodes", function()
  local Learn = ns.GatherLearn
  api.InInstance = function() return false end
  api.PlayerMapPosition = function() return 1413, 0.4, 0.4 end

  it("matches a cast's target to a resource by its English name or alias, the lowest object id first", function()
    expect({ Learn.ObjectFor("Copper Vein"), Learn.ObjectFor("weak copper vein"), Learn.ObjectFor("Mageroyal") }).to_equal({ 1731, 1731 })
  end)

  it("saves a gathered node no source knows, after the cast succeeds, and serves it beside the shipped ones", function()
    TauracleCharacter = {}
    ns.Events:Dispatch("UNIT_SPELLCAST_SENT", "player", "Copper Vein", "cast-1", 2575)
    ns.Events:Dispatch("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-1", 2575)
    expect(TauracleCharacter.gathered).to_equal({ { objectId = 1731, uiMapId = 1413, x = 0.4, y = 0.4, date = 1 } })
    local learned = 0
    for _, n in ipairs(Tauracle.Gathering:NodesOn(1413)) do if n.learned then learned = learned + 1 end end
    expect(learned).to_equal(1)
  end)

  it("does not save a node near a known one, after a failed cast, for another unit, or in an instance", function()
    api.PlayerMapPosition = function() return 1413, 0.5003, 0.2503 end
    ns.Events:Dispatch("UNIT_SPELLCAST_SENT", "player", "Copper Vein", "cast-2", 2575)
    ns.Events:Dispatch("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-2", 2575)
    api.PlayerMapPosition = function() return 1413, 0.6, 0.6 end
    ns.Events:Dispatch("UNIT_SPELLCAST_SENT", "player", "Copper Vein", "cast-3", 2575)
    ns.Events:Dispatch("UNIT_SPELLCAST_FAILED", "player", "cast-3", 2575)
    ns.Events:Dispatch("UNIT_SPELLCAST_SENT", "party1", "Copper Vein", "cast-4", 2575)
    ns.Events:Dispatch("UNIT_SPELLCAST_SUCCEEDED", "party1", "cast-4", 2575)
    api.InInstance = function() return true end
    ns.Events:Dispatch("UNIT_SPELLCAST_SENT", "player", "Copper Vein", "cast-5", 2575)
    ns.Events:Dispatch("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-5", 2575)
    api.InInstance = function() return false end
    expect(#TauracleCharacter.gathered).to_equal(1)
    ns.Events:Dispatch("UNIT_SPELLCAST_SENT", "player", "Copper Vein", "cast-6", 2575)
    ns.Events:Dispatch("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-6", 2575)
    expect(#TauracleCharacter.gathered).to_equal(2)
  end)

  it("learns from a higher rank of a gathering spell by its name, and ignores another spell", function()
    api.SpellName = function(id) return (id == 2575 or id == 2576) and "Mining" or (id == 133 and "Fireball") or nil end
    expect({ Learn.KindOf(2576), Learn.KindOf(133), Learn.KindOf(2366) }).to_equal({ "ore", nil, "herb" })
    api.PlayerMapPosition = function() return 1413, 0.8, 0.1 end
    ns.Events:Dispatch("UNIT_SPELLCAST_SENT", "player", "Copper Vein", "cast-7", 2576)
    ns.Events:Dispatch("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-7", 2576)
    expect(#TauracleCharacter.gathered).to_equal(3)
  end)
end)

describe("Gathering tracking notice", function()
  it("says which trained gathering tracker to turn on when no tracking is on, and nothing otherwise", function()
    local notice = ns.GatherTracking.Notice
    local state = { active = false, kinds = { mining = "Find Minerals", herbalism = "Find Herbs" } }
    expect(notice(state, { mining = 60 })).to_equal("Tauracle: no minimap tracking is on. Find Minerals shows nodes as minimap dots (minimap tracking menu).")
    expect(notice(state, { mining = 60, herbalism = 5 })).to_equal("Tauracle: no minimap tracking is on. Find Minerals or Find Herbs shows nodes as minimap dots (minimap tracking menu).")
    expect(notice({ active = true, kinds = state.kinds }, { mining = 60 })).to_be_nil()
    expect(notice(state, {})).to_be_nil()
    expect(notice(nil, { mining = 60 })).to_be_nil()
  end)

  it("prints the notice once a session", function()
    local printed = {}
    api.Print = function(text) printed[#printed + 1] = text end
    ns.Notices = { Say = function(_, text) api.Print(text) end }
    api.GatheringTracking = function() return { active = false, kinds = { mining = "Find Minerals" } } end
    ns.GatherTracking:Check()
    ns.GatherTracking:Check()
    expect(#printed).to_equal(1)
  end)
end)

-- 1000 yards across map 1413 in these tests, so the 300-yard window is 0.3 of the map.
local function yards(a, b)
  if a.uiMapId ~= b.uiMapId then return nil end
  return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) * 1000
end

local function worldTitles()
  ns.GatheringPins:Refresh()
  local out = {}
  for _, p in ipairs(drawn.gathering) do
    if p.world then out[#out + 1] = p.title end
    expect(p.minimap).to_equal(true)
  end
  table.sort(out)
  return out
end

describe("Gathering pins near the route", function()
  local stepA = { id = "a", mp = { uiMapId = 1413, x = 0.5, y = 0.3 } }
  local stepB = { id = "b", mp = { uiMapId = 1413, x = 0.95, y = 0.95 } }
  local route = {
    current = { value = stepA },
    Window = function() return { { step = stepA }, { step = stepB } } end,
    Point = function(_, step) return step.mp end,
  }

  it("shows on the world map only the nodes within 300 yards of the current and next steps' points, on the minimap every one as before", function()
    api.YardsBetween, api.PlayerMapPosition = yards, function() return 1413, 0.1, 0.1 end
    ns.Facade.Route, TauracleCharacter = route, {}
    professions.mining, professions.fishing = 65, 1
    -- Both copper spots by step A, tin by step B; the pool and the chest are far from both and from the player.
    expect(worldTitles()).to_equal({ "Copper Vein", "Copper Vein", "Tin Vein" })
  end)

  it("marks a node near the player too, but a chest only near the route", function()
    api.PlayerMapPosition = function() return 1413, 0.3, 0.75 end
    -- The pool (0.2, 0.8) is by the player; the chest (0.7, 0.7) is not by the route.
    expect(worldTitles()).to_equal({ "Copper Vein", "Copper Vein", "Oily Blackmouth School", "Tin Vein" })
    api.PlayerMapPosition = function() return 1413, 0.65, 0.65 end
    expect(worldTitles()).to_equal({ "Copper Vein", "Copper Vein", "Tin Vein" })
  end)

  it("falls back to near the player, chests included, with no route step", function()
    ns.Facade.Route = nil
    api.PlayerMapPosition = function() return 1413, 0.65, 0.65 end
    expect(worldTitles()).to_equal({ "Battered chest" })
  end)

  it("shows the whole zone with Only near my route off", function()
    ns.Facade.Route = route
    ns.Features:Set("gatheringNearRoute", false)
    expect(#worldTitles()).to_equal(5)
    ns.Features:Set("gatheringNearRoute", true)
  end)

  it("hides a node that gives no skill-up, unless Hide nodes that give no skill-up is off", function()
    ns.Features:Set("gatheringNearRoute", false)
    professions.mining = 100
    local copper = 0
    for _, n in ipairs(Tauracle.Gathering:NodesOn(1413)) do if n.name == "copper_vein" then copper = copper + 1 end end
    expect(copper).to_equal(0)
    ns.Features:Set("gatheringHideGrey", false)
    for _, n in ipairs(Tauracle.Gathering:NodesOn(1413)) do if n.name == "copper_vein" then copper = copper + 1 end end
    expect(copper > 0).to_equal(true)
    ns.Features:Set("gatheringHideGrey", true)
    ns.Features:Set("gatheringNearRoute", true)
    professions.mining, professions.fishing = 60, nil
  end)

  it("draws the window again round where the player stands when the world map opens on the player's map", function()
    ns.Facade.Route = nil
    api.PlayerMapPosition = function() return 1413, 0.65, 0.65 end
    ns.GatheringPins:Refresh()
    api.PlayerMapPosition = function() return 1413, 0.5, 0.25 end
    ns.GatheringPins:View(1413)
    local titles = {}
    for _, p in ipairs(drawn.gathering) do if p.world then titles[#titles + 1] = p.title end end
    expect(titles).to_equal({ "Copper Vein", "Copper Vein" })
    ns.Facade.Route = route
    api.PlayerMapPosition = function() return 1413, 0.65, 0.65 end
  end)

  it("journals how many pins the world map shows", function()
    worldTitles()
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect({ last.kind, last.data.world }).to_equal({ "gather-pins", 2 })
    ns.Facade.Route, api.YardsBetween = nil, nil
  end)
end)
