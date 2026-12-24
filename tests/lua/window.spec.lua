-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Settings/Options.lua
-- loads: addon/Tauracle/Kernel/Notices.lua
-- loads: addon/Tauracle/Features/Quests/LogView.lua
-- loads: addon/Tauracle/Features/Window/Models.lua
-- loads: addon/Tauracle/Features/Window/Service.lua
-- defer: addon/Tauracle/Core/Bootstrap.lua

local ns = __addon_ns
local api = ns.ClientApi
local printed, slash = {}, {}
api.Print = function(text) printed[#printed + 1] = text end
api.Now = function() return 100 end
api.Clock = function(t) return "t" .. t end
api.InCombat = function() return false end
api.RegisterSlash = function(command, handler) slash[command] = handler end
api.NameWindowBinding = function() end
api.PlayerMapId = function() return nil end
api.QuestLogIds = function() return {} end
api.CreateFrame = function()
  return { RegisterEvent = function() end, SetScript = function() end }
end
TauracleJournal = nil
ns.Journal:Init()
ns.Settings:Use(ns.SettingsAdapters.Memory.New())
ns.Sources = ns.SourceRegistry.New()
__deferred["addon/Tauracle/Core/Bootstrap.lua"]("Tauracle", ns)

local drawn
ns.WindowView = {
  Show = function(_, tab, sections) drawn = { tab = tab, sections = sections } end,
  Hide = function() drawn = nil end,
}
local W = ns.Facade.Window

local function section(sections, title)
  for _, s in ipairs(sections) do
    if s.title == title then return s end
  end
  return nil
end

describe("A notice with chat notices off", function()
  it("prints no chat line, lights the minimap button and is listed in the Now tab, which reads it", function()
    ns.Notices:Say("Tauracle: next talent point: Ferocity 2 (Feral Combat)")
    expect(#printed).to_equal(0)
    expect(ns.Notices:Unread()).to_equal(1)
    expect(drawn).to_be_nil()
    W:Toggle()
    expect(drawn.tab).to_equal("now")
    expect(section(drawn.sections, "Alerts").lines).to_equal({
      "t100  Tauracle: next talent point: Ferocity 2 (Feral Combat)",
    })
    expect(ns.Notices:Unread()).to_equal(0)
  end)

  it("redraws the open window when it arrives, and closes on the next toggle", function()
    W:Open("now")
    ns.Notices:Say("Tauracle: take reward 2, [Leather]")
    expect(section(drawn.sections, "Alerts").lines[1]).to_equal("t100  Tauracle: take reward 2, [Leather]")
    expect(ns.Notices:Unread()).to_equal(0)
    W:Toggle()
    expect(drawn).to_be_nil()
  end)
end)

describe("Slash commands", function()
  it("open the tab that holds their answer: /taur why reports in the Quests tab", function()
    ns.Facade.Quests = {
      Why = function() return { name = "Raptor Hunt" }, { { "level", "needs level 15" } } end,
      InLog = function() return {} end,
      Triage = function() return { turnin = {}, keep = {}, abandon = {} } end,
    }
    ns.Facade.Route = { Orphans = function() return {} end }
    slash["/taur"]("why 865")
    expect(drawn.tab).to_equal("quests")
    expect(drawn.sections[1]).to_equal({
      title = "Why quest 865",
      lines = { "Raptor Hunt (865) level: needs level 15." },
    })
  end)

  it("run from a Tools button, with the value typed beside it as the last word", function()
    local asked
    ns.Facade.Route = {
      Preview = function(_, level)
        asked = level
        return {}
      end,
      Orphans = function() return {} end,
      Ahead = function() return {} end,
      Loading = function() return false end,
    }
    W:Run({ label = "Route preview", command = "route", args = { "preview" } }, "30")
    expect(asked).to_equal(30)
    expect(drawn.tab).to_equal("now")
    expect(drawn.sections[1]).to_equal({ title = "Route preview at level 30", lines = { "No route step at level 30." } })
  end)

  it("open the Tools tab for /taur status, listing each source's state", function()
    ns.Sources:Register({ id = "Fake", trust = "verified", probe = function() return true, "ok" end, provides = {} })
    ns.Sources:Load()
    slash["/taur"]("status")
    expect(drawn.tab).to_equal("tools")
    expect(section(drawn.sections, "Sources").lines).to_equal({ "Fake: up" })
  end)
end)

describe("Window extension point", function()
  it("draws a later phase's sections after the Now tab's own, and takes none on another tab", function()
    W:Extend("now", function() return { { title = "Notes", lines = { "Kill the raptors at dusk" } } } end)
    W:Open("now")
    expect(drawn.sections[#drawn.sections]).to_equal({ title = "Notes", lines = { "Kill the raptors at dusk" } })
    expect(pcall(W.Extend, W, "gear", function() end)).to_equal(false)
  end)
end)

describe("The Quests tab", function()
  it("sorts the log again once the reward items it waits on load, and not while none is awaited", function()
    local sorts, waiting = 0, true
    ns.Facade.Quests = {
      Triage = function()
        sorts = sorts + 1
        return { turnin = {}, keep = {}, abandon = {}, waiting = waiting }
      end,
    }
    api.After = function(_, fn) fn() end
    W:Open("quests")
    expect(sorts).to_equal(1)
    ns.Events:Dispatch("GET_ITEM_INFO_RECEIVED", 2589)
    expect(sorts).to_equal(2)
    waiting = false
    ns.Events:Dispatch("GET_ITEM_INFO_RECEIVED", 2589)
    expect(sorts).to_equal(3)
    ns.Events:Dispatch("GET_ITEM_INFO_RECEIVED", 2589)
    expect(sorts).to_equal(3)
    W:Hide()
    ns.Facade.Quests = nil
  end)
end)

describe("The Training tab", function()
  it("lists the trainer's spells under the search text typed, then the other training sections", function()
    local asked
    local was = ns.Facade.Training
    ns.Facade.Training = {
      List = function(_, level, filter)
        asked = { level, filter }
        return { filter = filter, groups = {} }
      end,
      Extras = function() return { { title = "Weapon skills", lines = { "Tauracle: Staves" } } } end,
    }
    W:Open("training")
    expect(drawn.sections[1].search).to_equal({ value = "" })
    W:SetTrainingFilter("cat")
    expect(asked).to_equal({ nil, "cat" })
    expect(drawn.sections[1].search).to_equal({ value = "cat" })
    expect(section(drawn.sections, "Weapon skills").lines).to_equal({ "Tauracle: Staves" })
    W:SetTrainingFilter("")
    ns.Facade.Training = was
  end)
end)
