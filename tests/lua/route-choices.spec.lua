-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Settings/Options.lua
-- loads: addon/Tauracle/Kernel/Notices.lua
-- loads: addon/Tauracle/Features/Quests/Spots.lua
-- loads: addon/Tauracle/Features/Quests/Share.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua
-- loads: addon/Tauracle/Features/Route/Choices.lua
-- loads: addon/Tauracle/Features/Window/Models.lua
-- loads: addon/Tauracle/Features/Window/Service.lua
-- defer: addon/Tauracle/Core/Bootstrap.lua

local ns = __addon_ns
local api = ns.ClientApi
local slash = {}
api.Now = function() return 100 end
api.Clock = function(t) return "t" .. t end
api.InCombat = function() return false end
api.RegisterSlash = function(command, handler) slash[command] = handler end
api.NameWindowBinding = function() end
api.PlayerMapId = function() return nil end
api.QuestLogIds = function() return {} end
api.MapName = function(id) return ({ [1412] = "Mulgore", [1413] = "The Barrens" })[id] end
api.CreateFrame = function()
  return { RegisterEvent = function() end, SetScript = function() end }
end
TauracleJournal = nil
TauracleCharacter = {}
ns.Journal:Init()
ns.Settings:Use(ns.SettingsAdapters.Memory.New())
ns.Sources = ns.SourceRegistry.New()
ns.Sources:Register({
  id = "Seed",
  trust = "unverified",
  probe = function() return true end,
  provides = {
    QuestSource = { Quest = function(_, q) return { name = "Quest " .. q } end },
    SpotSource = {
      Hints = function(_, q)
        if q == 747 then return { "The boars are behind the hut" } end
      end,
    },
  },
})
ns.Sources:Load()

local step = {
  id = "1-12 Mulgore#3",
  elements = { { kind = "accept", questId = 747 } },
  point = { uiMapId = 1412, x = 0.4, y = 0.7 },
}
local refreshed = 0
ns.Facade:Register("Route", {
  Current = function() return step and { value = step } or nil end,
  Redraw = function() refreshed = refreshed + 1 end,
  Ahead = function() return {} end,
  Loading = function() return false end,
  Orphans = function() return {} end,
  OnStep = function() end,
})
__deferred["addon/Tauracle/Core/Bootstrap.lua"]("Tauracle", ns)
ns.Events:Dispatch("PLAYER_LOGIN")

local drawn
ns.WindowView = {
  Show = function(_, tab, sections) drawn = { tab = tab, sections = sections } end,
  Hide = function() drawn = nil end,
}
local W, C = ns.Facade.Window, ns.RouteChoices

local function section(title)
  for _, s in ipairs(drawn.sections) do
    if s.title == title then return s end
  end
  return nil
end
local function action(s, label)
  for _, a in ipairs(s.actions or {}) do
    if a.label == label then return a end
  end
  return nil
end

describe("The Now tab's step section", function()
  it("shows the step's shipped hint and the note box, the skip button and the leave-out button for its zone", function()
    W:Open("now")
    local s = section("This step")
    expect(s.lines).to_equal({ "Hint: The boars are behind the hut" })
    expect(action(s, "Save note").input).to_equal({ label = "Note", value = "", text = true })
    expect(action(s, "Skip this step").args).to_equal({ "skip" })
    expect(action(s, "Leave out Mulgore").args).to_equal({ "exclude" })
    expect(section("Set aside on the route")).to_be_nil()
  end)

  it("saves every word of a note typed in the box, without UI escape codes, for the account", function()
    W:Run(action(section("This step"), "Save note"), "Kill |cffff0000the|r boars at dusk")
    expect(C:Note(step)).to_equal("Kill the boars at dusk")
    expect(ns.Settings:Remembered("routeNotes")).to_equal({ ["747:a"] = "Kill the boars at dusk" })
    expect(section("This step").lines[2]).to_equal("Your note: Kill the boars at dusk")
    expect(action(section("This step"), "Save note").input.value).to_equal("Kill the boars at dusk")
  end)

  it("removes the note when the box is saved empty", function()
    W:Run(action(section("This step"), "Save note"), "")
    expect(C:Note(step)).to_be_nil()
  end)

  it("is not redrawn under the player while a box has focus, and is once it has none", function()
    W:Open("now")
    local typing = true
    ns.WindowView.Typing = function() return typing end
    drawn = nil
    W:Refresh()
    expect(drawn).to_be_nil()
    typing = false
    W:Refresh()
    expect(drawn.tab).to_equal("now")
    ns.WindowView.Typing = nil
  end)

  it("cuts a note to 200 characters", function() expect(#C.Clean(string.rep("x", 300))).to_equal(200) end)
end)

describe("Skipping and leaving out", function()
  it("skips the current step for this character and offers to take it back", function()
    local before = refreshed
    W:Run(action(section("This step"), "Skip this step"))
    expect(TauracleCharacter.route.skipped).to_equal({ ["747:a"] = true })
    expect(refreshed).to_equal(before + 1)
    local s = section("Set aside on the route")
    expect(s.lines).to_equal({ "1 step skipped: Quest 747." })
    W:Run(action(s, "Unskip all"))
    expect(TauracleCharacter.route.skipped).to_equal({})
    expect(section("Set aside on the route")).to_be_nil()
  end)

  it("leaves the step's zone out and includes it again from the same tab", function()
    W:Run(action(section("This step"), "Leave out Mulgore"))
    expect(TauracleCharacter.route.excluded).to_equal({ [1412] = "Mulgore" })
    local s = section("Set aside on the route")
    expect(s.lines).to_equal({ "Left out: Mulgore" })
    W:Run(action(s, "Include Mulgore"))
    expect(TauracleCharacter.route.excluded).to_equal({})
  end)
end)

describe("The key a note or skip is kept under", function()
  local function key(elements) return ns.RoutePort.Key({ id = "g#9", elements = elements }) end

  it("is the step's first quest element: accept, objective n, the whole quest, or turn-in", function()
    expect(
      key({ { kind = "fly", location = "X" }, { kind = "accept", questId = 747 }, { kind = "turnin", questId = 750 } })
    ).to_equal("747:a")
    expect(key({ { kind = "complete", questId = 747, objective = 2 } })).to_equal("747:o2")
    expect(key({ { kind = "complete", questId = 747 } })).to_equal("747:o")
    expect(key({ { kind = "turnin", questId = 747, reward = 2 } })).to_equal("747:t")
  end)

  it(
    "is the step's guide#index for a step without a quest",
    function() expect(key({ { kind = "text", text = "Train" }, { kind = "xp", level = 4 } })).to_equal("g#9") end
  )
end)

describe("Moving the old guide#index keys", function()
  it("moves each note and skip a step of the routes resolves to the step's key, and keeps the rest", function()
    TauracleCharacter.route.skipped = { ["g#2"] = true, ["g#4"] = true, ["Alliance 1-10#7"] = true }
    local t = ns.Settings:Remembered("routeNotes")
    for k in pairs(t) do
      t[k] = nil
    end
    t["g#2"], t["g#3"], t["g#4"], t["Alliance 1-10#7"] =
      "old turn-in note", "objective note", "fly note", "other faction"
    t["30:o1"] = "newer note"
    local routes = {
      {
        { id = "g#2", elements = { { kind = "turnin", questId = 20 } } },
        { id = "g#3", elements = { { kind = "complete", questId = 30, objective = 1 } } },
        { id = "g#4", elements = { { kind = "fly", location = "Crossroads" } } },
      },
    }
    expect(C:Migrate(routes)).to_equal(3)
    expect(TauracleCharacter.route.skipped).to_equal({ ["20:t"] = true, ["g#4"] = true, ["Alliance 1-10#7"] = true })
    expect(t).to_equal({
      ["20:t"] = "old turn-in note",
      ["30:o1"] = "newer note",
      ["g#4"] = "fly note",
      ["Alliance 1-10#7"] = "other faction",
    })
    expect(C:Migrate(routes)).to_equal(0)
  end)

  it("finds the note of a step under its new key once moved, after the route is generated again", function()
    local regenerated = { id = "g#12", elements = { { kind = "turnin", questId = 20 } } }
    expect(C:Note(regenerated)).to_equal("old turn-in note")
  end)
end)

describe("The route with steps set aside", function()
  local ctx = { level = 1 }
  local st =
    { Done = function() return false end, InLog = function() return false end, Level = function() return 1 end }
  local route = {
    { id = "g#1", elements = { { kind = "accept", questId = 1 } }, point = { uiMapId = 1412 } },
    { id = "g#2", elements = { { kind = "accept", questId = 2 } }, point = { uiMapId = 1413 } },
    { id = "g#3", elements = { { kind = "accept", questId = 3 } }, point = { uiMapId = 1412 } },
  }
  local function ids(c)
    local out = {}
    for _, item in ipairs(ns.RoutePort.Upcoming(route, c, st, 3)) do
      out[#out + 1] = item.step.id
    end
    return out
  end

  it("leaves out a skipped step and every step in a left-out zone, and takes them back when undone", function()
    expect(ids(ctx)).to_equal({ "g#1", "g#2", "g#3" })
    expect(ids({ level = 1, skipped = { ["1:a"] = true } })).to_equal({ "g#2", "g#3" })
    expect(ids({ level = 1, skipped = { ["g#1"] = true } })).to_equal({ "g#2", "g#3" })
    expect(ids({ level = 1, excluded = { [1412] = "Mulgore" } })).to_equal({ "g#2" })
    for _, s in ipairs(route) do
      s.variant = "aggregate"
    end
    expect(ids({ level = 1, skipped = { ["g#2"] = true } })).to_equal({ "g#1", "g#3" })
  end)
end)
