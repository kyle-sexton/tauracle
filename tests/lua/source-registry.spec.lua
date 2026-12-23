-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Automation.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua

local ns = __addon_ns
ns.ClientApi.Now = function() return 1 end
TauracleJournal = nil
ns.Journal:Init()

local function source(id, trust, value, probe)
  return {
    id = id,
    trust = trust,
    probe = probe or function() return true, "ok" end,
    provides = { QuestSource = { QuestName = function(_, questId) return value end } },
  }
end

describe("Provenance", function()
  it("rejects a trust value other than verified or unverified", function()
    expect(pcall(ns.Provenance.New, "x", "maybe", "name")).to_equal(false)
  end)
end)

describe("SourceRegistry", function()
  it("marks a source down when its probe fails, and logs both results", function()
    local registry = ns.SourceRegistry.New()
    registry:Register(source("Good", "verified", "A"))
    registry:Register(source("Bad", "verified", "B", function() error("no data") end))
    registry:Load()
    expect(registry:Status("Good")).to_equal("up")
    expect(registry:Status("Bad")).to_equal("down")
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.kind).to_equal("source-status")
    expect(last.subject).to_equal("Bad")
  end)

  it("answers a field from the first up source in the plan's priority, with provenance", function()
    local registry = ns.SourceRegistry.New()
    registry:Register(source("First", "verified", nil))
    registry:Register(source("Second", "unverified", "From second"))
    registry:Load()
    local answer = registry:Ask("QuestSource", "QuestName", 2)
    expect(answer.value).to_equal("From second")
    expect(answer.provenance).to_equal({ sourceId = "Second", trust = "unverified", field = "QuestName" })
  end)

  it("follows Plan.sourcePriority when the plan names an order for the field", function()
    ns.Plan:Use({ sourcePriority = { QuestSource = { QuestName = { "Second", "First" } } } })
    local registry = ns.SourceRegistry.New()
    registry:Register(source("First", "verified", "From first"))
    registry:Register(source("Second", "verified", "From second"))
    registry:Load()
    expect(registry:Ask("QuestSource", "QuestName", 2).value).to_equal("From second")
    ns.Plan:Use(nil)
  end)

  it("keeps the plan's order in every play mode, though a mode changes the plan's macros", function()
    ns.Plan:Use({ sourcePriority = { QuestSource = { QuestName = { "Second", "First" } } },
      macros = { { name = "A", body = "/cast [group] Heal; Wrath", modes = { tank = { body = "/cast Growl" } } } } })
    local mode, saved = nil, ns.Settings
    ns.Settings = { Option = function(_, key) return key == "playMode" end, Get = function() return mode end }
    local orders = {}
    for i, m in ipairs({ "auto", "solo", "group", "tank" }) do
      mode = m
      orders[i] = ns.Plan:SourceOrder("QuestSource", "QuestName")
    end
    ns.Settings = saved
    ns.Plan:Use(nil)
    local order = { "Second", "First" }
    expect(orders).to_equal({ order, order, order, order })
  end)

  it("collects the answer of every up source that has one, in order, with provenance", function()
    local registry = ns.SourceRegistry.New()
    registry:Register(source("First", "verified", "From first"))
    registry:Register(source("Empty", "verified", nil))
    registry:Register(source("Second", "unverified", "From second"))
    registry:Load()
    expect(registry:Answers("QuestSource", "QuestName", 2)).to_equal({
      { value = "From first", provenance = { sourceId = "First", trust = "verified", field = "QuestName" } },
      { value = "From second", provenance = { sourceId = "Second", trust = "unverified", field = "QuestName" } },
    })
  end)

  it("skips a source that is down", function()
    local registry = ns.SourceRegistry.New()
    registry:Register(source("Down", "verified", "From down", function() return false, "empty" end))
    registry:Register(source("Up", "verified", "From up"))
    registry:Load()
    expect(registry:Ask("QuestSource", "QuestName", 2).value).to_equal("From up")
  end)

  it("returns nil when no up source has the field", function()
    local registry = ns.SourceRegistry.New()
    registry:Load()
    expect(registry:Ask("QuestSource", "QuestName", 2)).to_be_nil()
  end)
end)
