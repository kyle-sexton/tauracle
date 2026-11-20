-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Automation.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Kernel/Journal.lua

local ns = __addon_ns
ns.ClientApi.Now = function() return 1000 end

describe("Journal", function()
  it("creates a versioned store when the save file has none", function()
    TauracleJournal = nil
    ns.Journal:Init()
    expect(TauracleJournal.version).to_equal(1)
    expect(#TauracleJournal.entries).to_equal(0)
  end)

  it("keeps an existing store across loads", function()
    TauracleJournal = { version = 1, entries = { { kind = "load" } } }
    ns.Journal:Init()
    expect(#TauracleJournal.entries).to_equal(1)
  end)

  it("appends an entry with its time, kind, subject and data", function()
    TauracleJournal = nil
    ns.Journal:Init()
    ns.Journal:Append("quest-pins", "map:1429", { count = 3 })
    expect(TauracleJournal.entries[1]).to_equal({ time = 1000, kind = "quest-pins", subject = "map:1429", data = { count = 3 } })
  end)

  it("drops the oldest entries past the cap", function()
    TauracleJournal = nil
    ns.Journal:Init()
    for i = 1, ns.Journal.cap + 2 do ns.Journal:Append("tick", tostring(i), {}) end
    expect(#TauracleJournal.entries).to_equal(ns.Journal.cap)
    expect(TauracleJournal.entries[1].subject).to_equal("3")
  end)

  it("closes each session at logout or /reload with the Lua errors counted since the load", function()
    TauracleJournal = nil
    ns.Journal:Init()
    local errors = 3
    ns.ClientApi.ErrorCount = function() return errors end
    ns.Events:Dispatch("PLAYER_LOGOUT")
    expect(TauracleJournal.entries[#TauracleJournal.entries]).to_equal({ time = 1000, kind = "session", subject = "logout",
      data = { errors = 3 } })
  end)
end)
