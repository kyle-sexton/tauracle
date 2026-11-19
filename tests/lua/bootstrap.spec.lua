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
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- defer: addon/Tauracle/Core/Bootstrap.lua

local ns = __addon_ns
local api = ns.ClientApi
local printed, slash = {}, {}
api.Now = function() return 5 end
api.PlayerName = function() return "Turok" end
api.PlayerClass = function() return "DRUID" end
api.PlayerLevel = function() return 12 end
api.PlayerMapId = function() return 1438 end
api.Print = function(text) printed[#printed + 1] = text end
api.RegisterSlash = function(key, command, handler) slash[command] = handler end
errors = 0
api.ErrorCount = function() return errors end
local registered = {}
api.CreateFrame = function()
  return { RegisterEvent = function(_, e) registered[e] = true end, SetScript = function() end }
end
ns.SourceAdapters = { Fake = { id = "Fake", trust = "verified", probe = function() return true, "ok" end,
  provides = { QuestSource = { QuestsOn = function() return { { id = 2 } } end } } } }

local chunk = __deferred["addon/Tauracle/Core/Bootstrap.lua"]

describe("Bootstrap", function()
  it("registers the game events and the /taur command", function()
    chunk("Tauracle", ns)
    expect(registered.ADDON_LOADED).to_equal(true)
    expect(registered.PLAYER_ENTERING_WORLD).to_equal(true)
    expect(type(slash["/taur"])).to_equal("function")
  end)

  it("opens the Journal and probes sources for this addon only, before any slice's login handler", function()
    TauracleJournal = nil
    ns.Events:Dispatch("ADDON_LOADED", "SomeOtherAddon")
    expect(TauracleJournal).to_be_nil()
    ns.Events:Dispatch("ADDON_LOADED", "Tauracle")
    expect(TauracleJournal.version).to_equal(1)
    expect(ns.Sources:Status("Fake")).to_equal("up")
  end)

  it("records the load with the Lua error count once the player is in the world", function()
    errors = 2
    ns.Events:Dispatch("PLAYER_ENTERING_WORLD", true, false)
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.kind).to_equal("load")
    expect(last.data).to_equal({ class = "DRUID", level = 12, sources = 1, errors = 2, wizardDone = false, mode = "fast", safe = false })
    ns.Events:Dispatch("PLAYER_ENTERING_WORLD", false, true)
    expect(TauracleJournal.entries[#TauracleJournal.entries]).to_equal(last)
  end)

  it("records when the plan was refreshed in the load entry as plan=", function()
    ns.GeneratedPlan = { plans = {}, defaults = {}, refreshedAt = "2026-11-19T12:00:00.000Z" }
    ns.Events:Dispatch("PLAYER_ENTERING_WORLD", false, true)
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.kind).to_equal("load")
    expect(last.data.plan).to_equal("2026-11-19T12:00:00.000Z")
    ns.GeneratedPlan = nil
  end)

  it("opens the options panel on a bare /taur and keeps the source report under /taur status", function()
    local opened = 0
    ns.Facade.Options = { Open = function() opened = opened + 1 end }
    printed = {}
    slash["/taur"]("")
    expect(opened).to_equal(1)
    expect(#printed).to_equal(0)
    slash["/taur"]("options")
    expect(opened).to_equal(2)
    slash["/taur"]("status")
    expect(printed[1]).to_equal("Tauracle: Fake up")
  end)

  it("saves the quest rows for a map with /taur dump quests", function()
    slash["/taur"]("dump quests 1438")
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.kind).to_equal("dump-quests")
    expect(last.data.rows).to_equal({ { id = 2 } })
  end)

  it("starts the all-maps dump with /taur dump quests all", function()
    local started = 0
    ns.QuestDump = { Start = function() started = started + 1 end }
    slash["/taur"]("dump quests all")
    expect(started).to_equal(1)
  end)

  it("previews the route at a level with /taur route preview <level>", function()
    local asked
    local step = { id = "10-17 The Barrens#1", variant = "aggregate" }
    ns.Facade.Route = {
      Preview = function(_, level) asked = level return { { step = step, position = 1 } } end,
      View = function() return { text = "Accept - Raptor Hunt" } end,
    }
    ns.RouteLine = { Text = function(view) return "Route: " .. view.text end }
    printed = {}
    slash["/taur"]("route preview 30")
    expect(asked).to_equal(30)
    expect(printed[1]).to_equal("Tauracle: 1. 10-17 The Barrens#1 (aggregate)")
    expect(printed[2]).to_equal("Route: Accept - Raptor Hunt")
  end)
end)
