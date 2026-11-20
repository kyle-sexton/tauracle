-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Features/Window/Models.lua

local ns = __addon_ns
local M = ns.WindowModels
local function clock(t) return "t" .. t end

local function titles(sections)
  local out = {}
  for i, s in ipairs(sections) do out[i] = s.title end
  return out
end

describe("Now tab", function()
  it("lists a command's report, the alerts newest first, the route step with its warnings, the next steps and a later phase's sections", function()
    local sections = M.Now({
      report = { title = "Route preview at level 30", lines = { "1. a" } },
      notices = { { time = 9, text = "Tauracle: take reward 2, [Leather]" }, { time = 5, text = "Tauracle: next talent point: Ferocity 2 (Feral Combat)" } },
      clock = clock,
      current = { text = "Accept - Raptor Hunt", where = "The Barrens 52.0, 30.1", careful = { "Razormane Hunter (level 15) nearby" } },
      upcoming = { { text = "Kill raptors" }, { text = "Turn in - Raptor Hunt", where = "Crossroads 51.5, 30.3" } },
      extra = { { title = "Notes", lines = { "a note" } } },
    })
    expect(titles(sections)).to_equal({ "Route preview at level 30", "Alerts", "Route step", "Next steps", "Notes" })
    expect(sections[2].lines).to_equal({ "t9  Tauracle: take reward 2, [Leather]", "t5  Tauracle: next talent point: Ferocity 2 (Feral Combat)" })
    expect(sections[3].lines).to_equal({ "Careful: Razormane Hunter (level 15) nearby", "Accept - Raptor Hunt (The Barrens 52.0, 30.1)" })
    expect(sections[4].lines).to_equal({ "1. Kill raptors", "2. Turn in - Raptor Hunt (Crossroads 51.5, 30.3)" })
  end)

  it("lists each next step with its warnings and the player's note under it, numbered by step", function()
    local sections = M.Now({ notices = {}, clock = clock, current = { text = "Accept - Raptor Hunt" },
      upcoming = { { text = "Kill raptors", careful = { "Sunscale Scytheclaw (level 18) nearby", "Raptors flee" }, note = "Go round the hill" },
        { text = "Turn in - Raptor Hunt" } } })
    expect(sections[2]).to_equal({ title = "Next steps", lines = { "1. Kill raptors",
      "    Careful: Sunscale Scytheclaw (level 18) nearby; Raptors flee", "    Your note: Go round the hill", "2. Turn in - Raptor Hunt" } })
  end)

  it("says the route is loading, or that there is no step, and has no Alerts section without notices", function()
    expect(M.Now({ notices = {}, clock = clock, loading = true })).to_equal({ { title = "Route step", lines = { "The route is loading." } } })
    expect(M.Now({ notices = {}, clock = clock })[1].lines).to_equal({ "No route step for this character now." })
  end)
end)

describe("Training tab", function()
  it("shows the training sections, then the talent plan", function()
    local training = { { title = "Due now", lines = { "Tauracle: train Moonfire (level 4, 1s)" } } }
    expect(titles(M.Training(training, { "> Ferocity 2" }))).to_equal({ "Due now", "Talent plan" })
    expect(#M.Training(training, {})).to_equal(1)
  end)
end)

describe("Gear tab", function()
  local last = { time = 7, counts = { equipped = 2, bags = 2, merchant = 1, auction = 0 }, items = 5, compared = 3, agree = 2, disagree = 1,
    upgrades = { { link = "[Boots]", line = "upgrade +12.0% vs Sandals (Feral)" } },
    disagreements = { { link = "[Boots]", tauracle = true, pawn = false } } }

  it("shows the last check's counts, its upgrades and where Pawn disagrees, with the Check gear button", function()
    local sections = M.Gear(last, false, clock)
    expect(titles(sections)).to_equal({ "Gear check at t7", "Upgrades", "Pawn disagrees" })
    expect(sections[1].lines).to_equal({ "5 items: 2 worn, 2 in bags, 1 at the merchant, 0 at the auction house.", "Pawn compared 3: agrees on 2, disagrees on 1." })
    expect(sections[2].lines).to_equal({ "[Boots]: upgrade +12.0% vs Sandals (Feral)" })
    expect(sections[3].lines).to_equal({ "[Boots]: Tauracle says upgrade, Pawn says no upgrade" })
    expect(sections[3].actions).to_equal({ { label = "Check gear", command = "check", args = { "gear" } } })
  end)

  it("says a check is running, or that none ran yet", function()
    expect(M.Gear(last, true, clock)[1].lines).to_equal({ "Checking every item in reach..." })
    expect(M.Gear(nil, false, clock)[1].title).to_equal("Gear check")
  end)
end)

describe("Quests tab", function()
  it("splits the log into quests on the route and off it, with their level and experience", function()
    local sections = M.Quests(nil, { { id = 871, name = "Disrupt the Attacks", level = 12, xp = 875, onRoute = true },
      { id = 5041, name = "Supplies for the Crossroads", xp = 0, onRoute = false },
      { id = 844, name = "Plainstrider Menace", level = 13, xp = 0, onRoute = true, complete = true } })
    expect(sections[1]).to_equal({ title = "On the route", lines = { "[12] Disrupt the Attacks (871), 875 xp", "[13] Plainstrider Menace (844), ready to turn in" } })
    expect(sections[2].lines).to_equal({ "Supplies for the Crossroads (5041)" })
    expect(sections[3].actions[1].input.label).to_equal("Quest id")
  end)

  it("puts a /taur why answer first and says when the log is empty", function()
    local sections = M.Quests({ title = "Why quest 5", lines = { "x" } }, {})
    expect(titles(sections)).to_equal({ "Why quest 5", "Quest log", "Why is a quest not shown?" })
  end)
end)

describe("Gathering tab", function()
  it("shows each skill, and node counts only for trained professions, plus chests", function()
    local sections = M.Gathering({ mining = 75, herbalism = 0, fishing = 0 }, { ore = 12, herb = 30, container = 3 }, "The Barrens")
    expect(sections[1].lines).to_equal({ "Mining 75", "Herbalism: not trained", "Fishing: not trained" })
    expect(sections[2]).to_equal({ title = "On The Barrens", lines = { "Mining nodes: 12", "Chests: 3" } })
  end)
end)

describe("Log tab", function()
  local entries = {
    { time = 1, kind = "load", subject = "Turok", data = { level = 12, class = "DRUID" } },
    { time = 2, kind = "trainer", subject = "level:12", data = { count = 2, spells = "99,5232" } },
    { time = 3, kind = "load", subject = "Turok", data = { rows = { 1, 2, 3 } } },
  }

  it("lists the entries newest first as readable lines, under a choice of every kind", function()
    local s = M.Log(entries, "all", clock)[1]
    expect(s.lines).to_equal({ "t3 load Turok  rows={3}", "t2 trainer level:12  count=2, spells=99,5232", "t1 load Turok  class=DRUID, level=12" })
    expect(s.choice.choices).to_equal({ { value = "all", label = "All kinds" }, { value = "load", label = "load" }, { value = "trainer", label = "trainer" } })
  end)

  it("shows one kind when chosen, and cuts a long value", function()
    expect(M.Log(entries, "trainer", clock)[1].lines).to_equal({ "t2 trainer level:12  count=2, spells=99,5232" })
    local long = string.rep("a", 50)
    expect(M.LogLine({ time = 1, kind = "k", subject = "s", data = { v = long } }, clock)).to_equal("t1 k s  v=" .. string.rep("a", 37) .. "...")
  end)
end)

describe("Tools tab", function()
  it("has a button for every slash command, an input for those that take one, and each source's state", function()
    local sections = M.Tools(nil, { { id = "RestedXP", status = "up" } })
    local commands = {}
    for _, a in ipairs(sections[1].actions) do commands[#commands + 1] = a.command .. (a.input and ("<" .. a.input.label .. ">") or "") end
    expect(commands).to_equal({ "check", "dump", "dump", "orphans", "setup", "combat", "route<Level>", "why<Quest id>" })
    expect(sections[2]).to_equal({ title = "Sources", lines = { "RestedXP: up" } })
  end)
end)
