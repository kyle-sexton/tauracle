-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi.lua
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
    expect(registered.PLAYER_LOGIN).to_equal(true)
    expect(type(slash["/taur"])).to_equal("function")
  end)

  it("opens the Journal for this addon only", function()
    TauracleJournal = nil
    ns.Events:Dispatch("ADDON_LOADED", "SomeOtherAddon")
    expect(TauracleJournal).to_be_nil()
    ns.Events:Dispatch("ADDON_LOADED", "Tauracle")
    expect(TauracleJournal.version).to_equal(1)
  end)

  it("probes sources at login and records the load", function()
    ns.Events:Dispatch("PLAYER_LOGIN")
    expect(ns.Sources:Status("Fake")).to_equal("up")
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.kind).to_equal("load")
    expect(last.data).to_equal({ class = "DRUID", level = 12, sources = 1 })
  end)

  it("saves the quest rows for a map with /taur dump quests", function()
    slash["/taur"]("dump quests 1438")
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.kind).to_equal("dump-quests")
    expect(last.data.rows).to_equal({ { id = 2 } })
  end)
end)
