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
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Quests/Options.lua
-- loads: addon/Tauracle/Features/Gear/Options.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Automation/Options.lua
-- loads: addon/Tauracle/Sources/RestedXP/Adapter.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Service.lua
-- loads: addon/Tauracle/Features/Automation/Service.lua
-- loads: addon/Tauracle/Features/Automation/Route.lua
-- loads: addon/Tauracle/Features/Automation/Helpers.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi

local function s(t)
  t.elements, t.guards, t.warnings = t.elements or {}, t.guards or {}, t.warnings or {}
  return t
end
ns.GeneratedRoute = {
  rxp = { version = "spec", hash = "0" },
  guides = { { name = "1-10 Mulgore", faction = "Horde", variant = "standard", defaultfor = "Tauren", steps = {
    s({ point = { uiMapId = 1412, instance = 1, x = 1, y = 1, zx = 0.5, zy = 0.5, space = "world" },
      elements = { { kind = "accept", questId = 100 } } }),
    s({ completewith = "next", elements = { { kind = "fly", location = "Crossroads", text = "Fly to The Crossroads" },
      { kind = "target", name = "Bragok" } } }),
    s({ elements = { { kind = "home", areaId = 380, text = "Set your Hearthstone to Crossroads" },
      { kind = "target", name = "Innkeeper Boorand Plainswind" }, { kind = "target", name = "Orc Only", filter = "Orc" } } }),
    s({ elements = { { kind = "accept", questId = 101 }, { kind = "gossip", options = { 95406 } }, { kind = "target", name = "Grull Hawkwind" } } }),
    s({ elements = { { kind = "use", itemId = 5185 }, { kind = "hs", text = "Hearth" } } }),
    s({ elements = { { kind = "accept", questId = 102 } } }),
    s({ elements = { { kind = "accept", questId = 103 } } }),
    s({ elements = { { kind = "turnin", questId = 101, reward = 2 }, { kind = "turnin", questId = 102, reward = 3, filter = "Orc" } } }),
  } } },
}

local did, game
local function reset()
  did = {}
  game = { ctrl = false, combat = false, questId = 0, nodes = {}, options = {}, items = {}, macros = {}, free = 1 }
  ns.Facade.Automation.latched = false
end
reset()
api.Now = function() return 1 end
api.InCombat = function() return game.combat end
api.After = function() end
api.PlayerClass = function() return "DRUID" end
api.PlayerRaceFile = function() return "Tauren" end
api.PlayerFaction = function() return "Horde" end
api.PlayerGender = function() return "MALE" end
api.Locale = function() return "enUS" end
api.PlayerLevel = function() return 5 end
api.PlayerXP = function() return 0, 1000 end
api.PlayerMapPosition = function() return 1412, 0.5, 0.5 end
api.MapPosFromWorld = function() return nil end
api.IsQuestCompleted = function(q) return q == 100 end
api.IsQuestInLog = function() return false end
api.IsQuestComplete = function() return false end
api.QuestObjectiveDone = function() return false end
api.BoundAt = function() return false end
api.ModifierHeld = function() return game.ctrl end
api.QuestId = function() return game.questId end
api.TalkingNpcId = function() return game.npcId, false end
api.QuestWindowsOpen = function() return false end
api.AcceptQuest = function() did[#did + 1] = "accept:" .. game.questId end
api.GossipQuests = function() return {}, {} end
api.GossipOptions = function() return game.options end
api.PickGossipOption = function(o) did[#did + 1] = "option:" .. tostring(o.id) return true end
api.TaxiNodes = function() return game.nodes end
api.FlyToNode = function(i) did[#did + 1] = "fly:" .. i return true end
api.ConfirmHearth = function() did[#did + 1] = "bind" return true end
local place = { zone = "", subzone = "" }
api.ZoneText = function() return place.zone end
api.SubZoneText = function() return place.subzone end
api.BindLocation = function() return place.bound end
api.HearthReady = function() return place.ready end
api.MapName = function(id) return ({ [1420] = "Tirisfal Glades", [1441] = "Thousand Needles" })[id] end
api.ItemCount = function(id) return game.items[id] or 0 end
api.ItemIcon = function() return 1 end
api.BagItems = function()
  local out = {}
  for id, n in pairs(game.items) do if n > 0 then out[#out + 1] = { id = id, spell = "Use" } end end
  return out
end
api.QuestLogEntries = function() return {} end
api.QuestLogSpecialItems = function() return {} end
api.Macros = function() return { list = game.macros, free = game.free } end
api.CreateMacro = function(name, body)
  if game.combat then return false end
  game.macros[#game.macros + 1] = { name = name, body = body }
  did[#did + 1] = "create:" .. name
  return true
end
api.EditMacro = function(name, body)
  if game.combat then return false end
  for _, m in ipairs(game.macros) do if m.name == name then m.body = body end end
  did[#did + 1] = "edit:" .. name
  return true
end
api.CreateFrame = function()
  local f = { attributes = {}, shown = false }
  local mt = { __index = function() return function() end end }
  f.SetAttribute = function(self, k, v) self.attributes[k] = v end
  f.Show = function(self) self.shown = true end
  f.Hide = function(self) self.shown = false end
  f.IsShown = function(self) return self.shown end
  f.IsUserPlaced = function() return false end
  f.CreateTexture = function() return setmetatable({}, mt) end
  return setmetatable(f, mt)
end

TauracleCharacter, TauracleJournal = { mode = "fast" }, nil
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.RestedXP)
registry:Load()
ns.Sources = registry
local E = ns.Events
local Helpers = ns.Facade.Helpers
local function current() return ns.GeneratedRoute.guides[1].steps[4] end

local function autos()
  local out = {}
  for _, e in ipairs(TauracleJournal.entries) do
    if e.kind == "auto" then out[#out + 1] = e.data.action .. ":" .. e.subject end
  end
  return out
end

describe("Route-scoped auto-accept in Level fast", function()
  it("accepts the quests of the current and the next route step only, and journals each", function()
    reset()
    local before = #autos()
    for _, id in ipairs({ 101, 102, 103, 999 }) do
      game.questId = id
      E:Dispatch("QUEST_DETAIL")
    end
    expect(did).to_equal({ "accept:101", "accept:102" })
    local journal = autos()
    expect({ journal[before + 1], journal[before + 2], journal[before + 3] }).to_equal({ "accept:101", "accept:102", nil })
  end)

  it("accepts every quest in Complete everything", function()
    reset()
    TauracleCharacter.mode = "complete"
    game.questId = 999
    E:Dispatch("QUEST_DETAIL")
    TauracleCharacter.mode = "fast"
    expect(did).to_equal({ "accept:999" })
  end)
end)

describe("Flight automation", function()
  it("flies to the reachable node the route step names, once, skipping the node the player stands at", function()
    reset()
    game.nodes = { { index = 1, name = "Crossroads, The Barrens", kind = "CURRENT" }, { index = 2, name = "Thunder Bluff, Mulgore", kind = "REACHABLE" },
      { index = 3, name = "The Crossroads, The Barrens", kind = "REACHABLE" } }
    E:Dispatch("TAXIMAP_OPENED")
    E:Dispatch("TAXIMAP_OPENED")
    expect(did).to_equal({ "fly:3" })
    expect(autos()[#autos()]).to_equal("fly:The Crossroads, The Barrens")
  end)
end)

describe("Flight automation on a training stop put ahead of the guide", function()
  local Route = ns.Facade.Route
  local prioritize = Route.Prioritize
  local function stop(fly, id)
    Route.Prioritize = function(_, current)
      current.guided, current.inserted = current.value, true
      current.value = { id = id or "tauracle:train:3034", variant = "inserted", label = "Train", elements = {}, guards = {}, warnings = {},
        text = "Train at Sheal Runetotem", fly = fly }
      return current
    end
  end
  local notes
  local note = Route.FlightNote
  Route.FlightNote = function(_, text) notes[#notes + 1] = text end
  local nodes = { { index = 1, name = "Camp Taurajo, The Barrens", kind = "CURRENT" }, { index = 2, name = "Crossroads, The Barrens", kind = "REACHABLE" },
    { index = 3, name = "Thunder Bluff, Mulgore", kind = "REACHABLE" } }

  -- Owner, 2026-12-03 ("this auto flight path shit is annoying"): a stop Tauracle put ahead of the guide is never flown
  -- to, with or without its own flight master, nor is the guide's flight behind it or a planned travel leg.
  it("takes no flight for the stop or the guide's flight behind it, opens no flight map for it, and journals why", function()
    reset()
    notes = {}
    -- The guide's step wants Crossroads; the stop in front of it wants Thunder Bluff.
    table.insert(current().elements, { kind = "fly", location = "Crossroads" })
    stop({ to = "Thunder Bluff, Mulgore", town = "Thunder Bluff" })
    game.options = { { id = 9, order = 0, name = "Show me where I can fly.", kind = "taxi" } }
    E:Dispatch("GOSSIP_SHOW")
    game.nodes = nodes
    E:Dispatch("TAXIMAP_OPENED")
    expect(did).to_equal({})
    expect(notes).to_equal({})
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect({ last.kind, last.data.why }).to_equal({ "route-fly", "inserted" })
    Route.Prioritize = prioritize
  end)

  it("takes no flight when the stop has no flight master of its own either, and says nothing", function()
    reset()
    notes = {}
    stop({ town = "Thunder Bluff" }, "tauracle:train:3036")
    game.nodes = nodes
    E:Dispatch("TAXIMAP_OPENED")
    expect({ did, notes }).to_equal({ {}, {} })
    Route.Prioritize = prioritize
  end)

  it("never flies the planned flight leg of a stop, as a turn-in far off", function()
    reset()
    notes = {}
    Route.Prioritize = function(_, current)
      current.inserted, current.value = true, { id = "tauracle:turnin:6629", elements = {} }
      return current
    end
    local draw = Route.Draw
    Route.Draw = function(self) self.plan = { kind = "flight", to = "Sun Rock Retreat, Stonetalon Mountains" } end
    Route.plan = { kind = "flight", to = "Sun Rock Retreat, Stonetalon Mountains" }
    game.nodes = { { index = 1, name = "Thunder Bluff, Mulgore", kind = "CURRENT" }, { index = 4, name = "Sun Rock Retreat, Stonetalon Mountains", kind = "REACHABLE" } }
    E:Dispatch("TAXIMAP_OPENED")
    Route.Draw = draw
    expect(did).to_equal({})
    Route.Prioritize = prioritize
  end)

  it("takes no stop flight with Ctrl held or let go", function()
    reset()
    notes = {}
    Route.Prioritize = function(_, current)
      current.inserted, current.value = true, { id = "tauracle:train:5", elements = {}, fly = { to = "Thunder Bluff, Mulgore", town = "Thunder Bluff" } }
      return current
    end
    game.nodes, game.ctrl = nodes, true
    E:Dispatch("TAXIMAP_OPENED")
    game.ctrl = false
    expect({ did, notes }).to_equal({ {}, {} })
    E:Dispatch("TAXIMAP_OPENED")
    expect(did).to_equal({})
    Route.Prioritize, Route.FlightNote = prioritize, note
  end)
end)

describe("Gossip and hearth automation", function()
  it("picks the option the route step names, and does it once", function()
    reset()
    game.options = { { id = 1, order = 0, name = "Tell me about this place" }, { id = 95406, order = 1, name = "Start the escort" } }
    E:Dispatch("GOSSIP_SHOW")
    E:Dispatch("GOSSIP_SHOW")
    expect(did).to_equal({ "option:95406" })
  end)

  it("picks the innkeeper's bind option on a hearth step and confirms the bind, journalling the area", function()
    reset()
    game.options = { { id = 7, order = 0, name = "Make this inn your home.", kind = "binder" } }
    E:Dispatch("GOSSIP_SHOW")
    E:Dispatch("CONFIRM_BINDER")
    E:Dispatch("CONFIRM_BINDER")
    expect(did).to_equal({ "option:7", "bind" })
    expect(autos()[#autos()]).to_equal("bind:380")
  end)
end)

describe("Binding the hearth only at the inn the step names", function()
  local step
  local function visit(text, uiMapId, zone, subzone, offered)
    reset()
    step = current()
    local point = step.point
    step.point = uiMapId and { uiMapId = uiMapId } or nil
    table.insert(step.elements, { kind = "home", areaId = 1, text = text })
    place.zone, place.subzone = zone, subzone
    game.options = { { id = 9, order = 0, name = "Make this inn your home.", kind = "binder" } }
    E:Dispatch("GOSSIP_SHOW")
    E:Dispatch("CONFIRM_BINDER", offered)
    table.remove(step.elements)
    step.point, place.zone, place.subzone = point, "", ""
    return did
  end

  it("leaves another town's inn alone, then binds at the named one", function()
    local text = "Set your Hearthstone to Freewind Post"
    expect(visit(text, 1441, "Thunder Bluff", "The Cat and the Shaman", "Thunder Bluff")).to_equal({})
    expect(visit(text, 1441, "Thousand Needles", "Freewind Post", "Freewind Post")).to_equal({ "option:9", "bind" })
  end)

  it("takes the Crossroads for The Crossroads, and not Ratchet's inn for it", function()
    local text = "Set your Hearthstone to Crossroads"
    expect(visit(text, nil, "The Barrens", "The Crossroads")).to_equal({ "option:9", "bind" })
    expect(visit(text, nil, "The Barrens", "Ratchet", "Ratchet")).to_equal({})
  end)

  it("binds in an inn with a name of its own when the game offers the named town", function()
    expect(visit("Set your Hearthstone to Brill", 1420, "Tirisfal Glades", "Gallows' End Tavern", "Brill")).to_equal({ "option:9", "bind" })
  end)

  it("takes Stormwind for Stormwind City", function()
    expect(visit("Set your Hearthstone to Stormwind", nil, "Stormwind City", "Old Town", "Stormwind City")).to_equal({ "option:9", "bind" })
    expect(visit("Set your hearthstone in Stormwind", 1453, "Stormwind City", "Old Town", "Stormwind City")).to_equal({ "option:9", "bind" })
    expect(visit("Set your hearthstone in Stormwind", 1453, "Ironforge", "The Commons", "Ironforge")).to_equal({})
  end)

  it("binds as before when the game names no place", function()
    expect(visit("Set your Hearthstone to Freewind Post", 1441, "", "")).to_equal({ "option:9", "bind" })
  end)
end)

describe("Ctrl and the switches on the route automations", function()
  it("skip the flight while Ctrl is held or routeFlight is off", function()
    reset()
    local errors = api.ErrorCount()
    table.insert(ns.GeneratedRoute.guides[1].steps[3].elements, { kind = "fly", location = "Thunder Bluff" })
    game.nodes = { { index = 2, name = "Thunder Bluff, Mulgore", kind = "REACHABLE" } }
    game.ctrl = true
    E:Dispatch("TAXIMAP_OPENED")
    game.ctrl = false
    ns.Features:Set("routeFlight", false)
    E:Dispatch("TAXIMAP_OPENED")
    expect(did).to_equal({})
    ns.Features:Set("routeFlight", true)
    E:Dispatch("TAXIMAP_OPENED")
    expect(did).to_equal({ "fly:2" })
    expect(api.ErrorCount()).to_equal(errors)
  end)

  it("skip the named gossip option while Ctrl is held or routeGossip is off", function()
    reset()
    local errors = api.ErrorCount()
    table.insert(current().elements, { kind = "gossip", options = { 777 } })
    game.options = { { id = 777, order = 0, name = "Tell me more" } }
    game.ctrl = true
    E:Dispatch("GOSSIP_SHOW")
    game.ctrl = false
    ns.Features:Set("routeGossip", false)
    E:Dispatch("GOSSIP_SHOW")
    expect(did).to_equal({})
    ns.Features:Set("routeGossip", true)
    E:Dispatch("GOSSIP_SHOW")
    expect(did).to_equal({ "option:777" })
    expect(api.ErrorCount()).to_equal(errors)
  end)

  it("skip the bind option and its confirm while Ctrl is held or routeHearth is off", function()
    reset()
    local errors = api.ErrorCount()
    table.insert(current().elements, { kind = "home", areaId = 17, text = "Set your Hearthstone to Camp Taurajo" })
    game.options = { { id = 8, order = 0, name = "Make this inn your home.", kind = "binder" } }
    game.ctrl = true
    E:Dispatch("GOSSIP_SHOW")
    E:Dispatch("CONFIRM_BINDER")
    game.ctrl = false
    ns.Features:Set("routeHearth", false)
    E:Dispatch("GOSSIP_SHOW")
    E:Dispatch("CONFIRM_BINDER")
    expect(did).to_equal({})
    ns.Features:Set("routeHearth", true)
    E:Dispatch("GOSSIP_SHOW")
    E:Dispatch("CONFIRM_BINDER")
    expect(did).to_equal({ "option:8", "bind" })
    expect(autos()[#autos()]).to_equal("bind:17")
    expect(api.ErrorCount()).to_equal(errors)
  end)
end)

describe("Skipping gossip chat lines", function()
  it("picks a lone option of a gossip with no quests, and leaves a gossip with two options to the player", function()
    reset()
    table.insert(current().elements, { kind = "skipgossip" })
    game.options = { { id = 50, order = 0 } }
    E:Dispatch("GOSSIP_SHOW")
    game.options = { { id = 50, order = 0 }, { id = 51, order = 1 } }
    E:Dispatch("GOSSIP_SHOW")
    expect(did).to_equal({ "option:50" })
    expect(autos()[#autos()]).to_equal("skipgossip:50")
  end)

  it("at the NPC a choice list names, picks its options in turn and starts over when the gossip closes", function()
    reset()
    table.insert(current().elements, { kind = "skipgossip", choices = { 3544, 1, 2 } })
    game.options = { { id = 60, order = 0 }, { id = 61, order = 1 }, { id = 62, order = 2 } }
    game.npcId = 99
    E:Dispatch("GOSSIP_SHOW")
    expect(did).to_equal({})
    game.npcId = 3544
    E:Dispatch("GOSSIP_SHOW")
    E:Dispatch("GOSSIP_SHOW")
    E:Dispatch("GOSSIP_SHOW")
    E:Dispatch("GOSSIP_CLOSED")
    E:Dispatch("GOSSIP_SHOW")
    expect(did).to_equal({ "option:60", "option:61", "option:60", "option:60" })
  end)
end)

describe("Route helpers", function()
  it("show the step's quest item on the secure button and write TAUR_Target with its targets, first name last", function()
    reset()
    game.items = { [5185] = 1 }
    Helpers:Refresh()
    expect(Helpers.buttons == nil or Helpers.buttons[1] == nil or Helpers.buttons[1].shown == false).to_equal(true)
    expect(game.macros[1].name).to_equal("TAUR_Target")
    expect(game.macros[1].body).to_equal("/targetexact Grull Hawkwind\n/targetexact Innkeeper Boorand Plainswind\n/targetexact Bragok")
  end)

  it("change nothing in combat and apply the change once combat ends", function()
    reset()
    game.macros = { { name = "TAUR_Target", body = "/targetexact Someone" } }
    table.insert(ns.GeneratedRoute.guides[1].steps[4].elements, { kind = "use", itemId = 2894 })
    game.items = { [2894] = 2 }
    game.combat = true
    Helpers.body = nil
    Helpers:Refresh()
    expect(did).to_equal({})
    expect(Helpers.buttons == nil or Helpers.buttons[1] == nil or Helpers.buttons[1].shown == false).to_equal(true)
    game.combat = false
    E:Dispatch("PLAYER_REGEN_ENABLED")
    expect(did).to_equal({ "edit:TAUR_Target" })
    expect(Helpers.buttons[1].shown).to_equal(true)
    expect(Helpers.buttons[1].attributes).to_equal({ type1 = "item", item = "item:2894" })
  end)

  it("keep TAUR_Target's last body when the step names nobody to target, instead of blanking it", function()
    reset()
    game.macros = { { name = "TAUR_Target", body = "/targetexact Bragok" } }
    local body = Helpers.MacroBody
    Helpers.MacroBody = function() return "" end
    Helpers.body = nil
    Helpers:Refresh()
    Helpers.MacroBody = body
    expect(did).to_equal({})
    expect(game.macros[1].body).to_equal("/targetexact Bragok")
  end)

  it("hide the hearthstone on arriving in the bound place and show it again on leaving, within one zone", function()
    reset()
    local after, elements = api.After, current().elements
    api.After = function(_, run) run() end
    Helpers.scheduled = false
    table.insert(elements, { kind = "hs", text = "Hearth to Splintertree Post" })
    game.items = { [6948] = 1 }
    place.bound, place.ready, place.zone = "Splintertree Post", true, "Ashenvale"
    local shown = {}
    for i, visit in ipairs({ { "ZONE_CHANGED", "Satyrnaar" }, { "ZONE_CHANGED", "Splintertree Post" },
      { "ZONE_CHANGED", "Satyrnaar" }, { "ZONE_CHANGED_INDOORS", "Splintertree Post" } }) do
      place.subzone = visit[2]
      E:Dispatch(visit[1])
      shown[i] = Helpers.buttons[1].shown
    end
    table.remove(elements)
    api.After, place.zone, place.subzone = after, "", ""
    expect(shown).to_equal({ true, false, true, false })
  end)

  it("stay off when their switches are off", function()
    reset()
    ns.Features:Set("questItemButton", false)
    ns.Features:Set("targetMacro", false)
    Helpers.body = nil
    Helpers:Refresh()
    expect(did).to_equal({})
    expect(Helpers.buttons[1].shown).to_equal(false)
    ns.Features:Set("questItemButton", true)
    ns.Features:Set("targetMacro", true)
  end)
end)

describe("The guide's reward pick", function()
  it("is the reward the route's turn-in line names for this character, and none for a line filtered out", function()
    expect(ns.Facade.Route:GuideReward(101)).to_equal(2)
    expect(ns.Facade.Route:GuideReward(102)).to_be_nil()
    expect(ns.Facade.Route:GuideReward(103)).to_be_nil()
  end)
end)

describe("The item and target helpers as pure functions", function()
  local ctx = { class = "DRUID", race = "Tauren", faction = "Horde", level = 5, game = "FOREVER" }
  it("fall back to the hearthstone on a hearth step, and leave the button empty without one in the bags", function()
    local window = { { part = 1, step = { elements = { { kind = "hs", text = "Hearth to Thunder Bluff" }, { kind = "use", itemId = 5185 } } } } }
    place.bound, place.ready = "Thunder Bluff", true
    expect(Helpers.ButtonItem(window, ctx, function(id) return id == 6948 and 1 or 0 end)).to_equal(6948)
    expect(Helpers.ButtonItem(window, ctx, function(id) return id == 5185 and 1 or 0 end)).to_equal(5185)
    expect(Helpers.ButtonItem(window, ctx, function() return 0 end)).to_be_nil()
  end)

  it("offer the hearthstone only when it is ready and bound to the place the step names, away from that place", function()
    local CASES = {
      { "Hearth to Thunder Bluff", "Splintertree Post", true, "Thousand Needles", "Freewind Post", nil },
      { "Hearth to Thunder Bluff", "Thunder Bluff", false, "Thousand Needles", "Freewind Post", nil },
      { "Hearth to Thunder Bluff", "Thunder Bluff", nil, "Thousand Needles", "Freewind Post", nil },
      { "Hearth to Thunder Bluff", "Thunder Bluff", true, "Thunder Bluff", "Lower Rise", nil },
      { "Hearth to Thunder Bluff", nil, true, "Thousand Needles", "", nil },
      { "Hearth to Thunder Bluff", "Thunder Bluff", true, "Thousand Needles", "Freewind Post", 6948 },
      { "Hearth to Crossroads", "The Crossroads", true, "Ashenvale", "Splintertree Post", 6948 },
      { "Hearth to The Crossroads", "The Crossroads", true, "The Barrens", "The Crossroads", nil },
      { "Hearth to Splintertree Post", "Splintertree Post", true, "Ashenvale", "Splintertree Post", nil },
    }
    for _, c in ipairs(CASES) do
      place.bound, place.ready, place.zone, place.subzone = c[2], c[3], c[4], c[5]
      local window = { { part = 1, step = { elements = { { kind = "hs", text = c[1] } } } } }
      expect({ c[1], c[2], c[4], (Helpers.ButtonItem(window, ctx, function() return 1 end)) }).to_equal({ c[1], c[2], c[4], c[6] })
    end
    place.zone, place.subzone = "", ""
  end)

  it("target first the one of several named NPCs the arrow leads to", function()
    local elements = { { kind = "target", name = "Elu" }, { kind = "target", name = "Hagar Lightninghoof" } }
    local window = { { part = 1, step = { elements = elements } } }
    local function aim(name, mode) return function() return { mode = mode or "spawn", name = name } end end
    expect(Helpers.MacroBody(window, ctx, aim("Hagar Lightninghoof"))).to_equal("/targetexact Elu\n/targetexact Hagar Lightninghoof")
    expect(Helpers.MacroBody(window, ctx, aim("Elu"))).to_equal("/targetexact Hagar Lightninghoof\n/targetexact Elu")
    expect(Helpers.MacroBody(window, ctx, aim("Someone Else"))).to_equal("/targetexact Hagar Lightninghoof\n/targetexact Elu")
  end)

  it("target the mob or NPC the arrow aims at when the step names no .target, and nobody for a guide waypoint", function()
    local window = { { part = 1, step = { elements = { { kind = "complete", questId = 5 } } } }, { part = 2, step = { elements = {} } } }
    local asked = 0
    local function aim(mode) return function() asked = asked + 1 return { mode = mode, name = "Kodo Matriarch" } end end
    expect(Helpers.MacroBody(window, ctx, aim("spawn"))).to_equal("/targetexact Kodo Matriarch")
    expect(asked).to_equal(1)
    expect(Helpers.MacroBody(window, ctx, aim("loop"))).to_equal("")
    local named = { { part = 1, step = { elements = { { kind = "target", name = "Bragok" } } } } }
    expect(Helpers.MacroBody(named, ctx, aim("spawn"))).to_equal("/targetexact Bragok")
    expect(asked).to_equal(2)
  end)

  it("cut the macro by whole lines at 255 characters, keeping the first names", function()
    local elements = {}
    for i = 1, 20 do elements[i] = { kind = "target", name = string.format("Target Number %02d", i) } end
    local body = Helpers.MacroBody({ { part = 1, step = { elements = elements } } }, ctx)
    local lines = {}
    for line in string.gmatch(body, "[^\n]+") do lines[#lines + 1] = line end
    expect({ #lines, lines[1], lines[8], #body }).to_equal({ 8, "/targetexact Target Number 08", "/targetexact Target Number 01", 239 })
  end)
end)
