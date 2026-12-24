-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: tests/lua/support/Journal.lua

-- D43: route steps, route mark moves and level-ups outlive the shared cap, each up to its own count, so the route audit
-- can be repeated from the Journal.
local ns = __addon_ns
ns.ClientApi.Now = function() return 1 end

local function count(kind) return #ns.TestJournal.Entries(kind) end

describe("Journal kept kinds", function()
  it("keeps a route step past the cap while other kinds fill it, and drops only the oldest others", function()
    TauracleJournal = nil
    ns.Journal:Init()
    ns.Journal:Append("route-step", "first", {})
    ns.Journal:Append("level-up", "level:2", {})
    for i = 1, ns.Journal.cap + 10 do
      ns.Journal:Append("tick", tostring(i), {})
    end
    expect(count("route-step")).to_equal(1)
    expect(count("level-up")).to_equal(1)
    expect(count("tick")).to_equal(ns.Journal.cap)
    expect(TauracleJournal.entries[3].subject).to_equal("11")
  end)

  it("keeps the bar, layout preview and macro branch entries the bar replay reads", function()
    TauracleJournal = nil
    ns.Journal:Init()
    for _, kind in ipairs({ "bars", "bar-layout-preview", "macro-branch" }) do
      ns.Journal:Append(kind, "x", {})
    end
    for i = 1, ns.Journal.cap + 10 do
      ns.Journal:Append("tick", tostring(i), {})
    end
    expect({ count("bars"), count("bar-layout-preview"), count("macro-branch") }).to_equal({ 1, 1, 1 })
  end)

  it("caps a kept kind at its own count, dropping its oldest", function()
    TauracleJournal = nil
    ns.Journal:Init()
    local own = ns.Journal.kept["level-up"]
    for i = 1, own + 3 do
      ns.Journal:Append("level-up", "level:" .. i, {})
    end
    for i = 1, ns.Journal.cap do
      ns.Journal:Append("tick", tostring(i), {})
    end
    expect(count("level-up")).to_equal(own)
    expect(TauracleJournal.entries[1].subject).to_equal("level:4")
  end)
end)
