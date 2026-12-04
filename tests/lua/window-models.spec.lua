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

  it("heads the talent plan with the unspent points, or says with none that the marked step was passed over", function()
    local plan = { "  12 Ferocity 3 (Feral Combat)", "> 13 Furor 1 (Feral Combat)" }
    expect(M.Training({}, plan, 2)[1].lines).to_equal({ "2 unspent talent points.", plan[1], plan[2] })
    expect(M.Training({}, plan, 1)[1].lines[1]).to_equal("1 unspent talent point.")
    expect(M.Training({}, plan, 0)[1].lines).to_equal({ "No unspent talent points; > is the first plan step your talents lack.", plan[1], plan[2] })
    expect(M.Training({}, { "  13 Furor 1 (Feral Combat)" }, 0)[1].lines).to_equal({ "  13 Furor 1 (Feral Combat)" })
  end)
end)

describe("Training tab spell list", function()
  local list = { level = 10, filter = "", total = "2 skills, 5s 40c at Thunder Bluff (6s without the reputation discount) \194\183 your gold 10g", groups = {
    { id = "now", title = "Available Now", rows = {
      { spellId = 768, name = "Cat Form", subtext = "Shapeshift", icon = 1, level = 10, notes = { "key for your plan", "quest Heeding the Call" },
        quest = true, where = "Moonglade", uiMapId = 1450 },
      { spellId = 5232, name = "Mark of the Wild", subtext = "Rank 2", icon = 2, level = 10, cost = 300, price = "3s", notes = { "not on RestedXP's list" } },
    } },
    { id = "later", title = "Not Yet Available", rows = { { spellId = 6807, name = "Maul", level = 10, cost = 300, price = "3s", notes = { "needs Bear Form" } } } },
  } }

  it("puts a search box first, then each group with its count, its rows and the total under Available Now, then the rest", function()
    local sections = M.Training({ { title = "Weapon skills", lines = { "Tauracle: Staves" } } }, { "> Ferocity 2" }, 1, nil, list)
    expect(titles(sections)).to_equal({ "What can I train?", "Available Now (2)", "Not Yet Available (1)", "Weapon skills", "Talent plan" })
    expect(sections[1].search).to_equal({ value = "" })
    expect({ sections[2].tone, sections[3].tone }).to_equal({ "now", "later" })
    expect(sections[2].lines).to_equal({ "2 skills, 5s 40c at Thunder Bluff (6s without the reputation discount) \194\183 your gold 10g" })
    expect(sections[3].lines).to_equal({})
  end)

  it("draws a row as WhatsTraining does: ! for a quest spell, the rank or form, its level and cost, the notes and where the quest starts; a trainer spell marked so", function()
    local spells = M.Training({}, {}, 0, nil, list)[2].spells
    expect(spells[1]).to_equal({ spellId = 768, icon = 1, text = "! Cat Form (Shapeshift)", right = "10", note = "key for your plan, quest Heeding the Call",
      tooltip = { "Starts in Moonglade", "key for your plan", "quest Heeding the Call" }, uiMapId = 1450 })
    expect(spells[2]).to_equal({ spellId = 5232, icon = 2, text = "Mark of the Wild (Rank 2)", right = "3s   10", note = "not on RestedXP's list",
      tooltip = { "Costs 3s", "not on RestedXP's list" }, trainer = true })
  end)

  it("leads a click to the trainer only from Available Now; a later trainer spell says when it opens instead", function()
    local soon = { level = 24, filter = "", groups = {
      { id = "soon", title = "Coming Soon", rows = { { spellId = 2893, name = "Abolish Poison", level = 26, cost = 2000, price = "20s" } } },
      { id = "later", title = "Not Yet Available", rows = { { spellId = 6807, name = "Maul", level = 10, notes = { "needs Bear Form" } } } },
    } }
    local sections = M.Training({}, {}, 0, nil, soon)
    local abolish, maul = sections[2].spells[1], sections[3].spells[1]
    expect({ abolish.trainer, abolish.wait }).to_equal({ nil, "Tauracle: Abolish Poison opens at level 26 (you are 24); nothing to train yet." })
    expect({ maul.trainer, maul.wait }).to_equal({ nil, "Tauracle: Maul is not trainable yet: needs Bear Form." })
  end)

  it("says when nothing is left to train, or nothing matches the search", function()
    expect(M.Training({}, {}, 0, nil, { groups = {} })[1].lines).to_equal({ "Nothing left to train." })
    expect(M.Training({}, {}, 0, nil, { filter = "zz", groups = {} })[1]).to_equal({ title = "What can I train?",
      search = { value = "zz" }, lines = { 'No spell matches "zz".' } })
  end)
end)

describe("Gear tab", function()
  local last = { time = 7, source = "merchant", counts = { equipped = 13, bags = 20, merchant = 0, auction = 0, loot = 0, reward = 0 },
    items = 12, notGear = 21, unloaded = 0, capped = 0, compared = 2, agree = 2, disagree = 0,
    skipped = { ["pawn-silent-equipped"] = 10 },
    upgrades = { { link = "[Boots]", source = "bags", line = "upgrade +12.0% vs Sandals (Feral)" } },
    disagreements = { { link = "[Boots]", tauracle = true, pawn = false } } }

  it("says it checks by itself, then what was in reach, what was checked and what was skipped and why, in numbers that add up", function()
    local sections = M.Gear(last, false, clock, true)
    expect(titles(sections)).to_equal({ "Gear check at t7, merchant opened", "Upgrades", "Pawn disagrees" })
    expect(sections[1].lines).to_equal({
      "Checked automatically when a merchant, loot, a quest reward or the auction house opens, and when your bags change.",
      "Checked 33 items in reach (13 worn, 20 in bags): 12 gear, 21 not gear.",
      "Pawn compared 2 of the 12 gear items: agrees on 2, disagrees on 0. Not compared: 10 worn (Pawn does not score an item you wear).",
    })
    expect(sections[2].lines).to_equal({ "[Boots] in your bags: upgrade +12.0% vs Sandals (Feral)" })
    expect(sections[3].lines).to_equal({ "[Boots]: Tauracle says upgrade, Pawn says no upgrade" })
  end)

  it("has no Check gear button (it is on the Tools tab), and says so when automatic checks are off", function()
    for _, s in ipairs(M.Gear(last, false, clock, true)) do expect(s.actions).to_be_nil() end
    expect(M.Gear(last, false, clock, false)[1].lines[1]).to_equal("Automatic checks are off (Check gear automatically, in the Gear options). Check gear on the Tools tab runs one.")
  end)

  it("says a first check is running, or that none ran yet", function()
    expect(M.Gear(nil, true, clock, true)[1].lines[2]).to_equal("Checking every item in reach...")
    expect(M.Gear(nil, false, clock, true)[1]).to_equal({ title = "Gear check", lines = {
      "Checked automatically when a merchant, loot, a quest reward or the auction house opens, and when your bags change.",
      "No gear check yet this session." } })
  end)
end)

describe("Quests tab", function()
  it("lists the log sorted into Turn in, Not worth finishing and Keep, each quest with its level and why", function()
    local sections = M.Quests(nil, {
      turnin = { { id = 865, name = "Raptor Horns", level = 18, reason = "on the way (about 120 yd off the route)" } },
      keep = { { id = 871, name = "Disrupt the Attacks", level = 22, reason = "worth 1500 xp" }, { id = 5041, name = "Supplies", reason = "its level is not known" } },
      abandon = { { id = 99048, name = "A Missing Hand", level = 9, reason = "grey, 10 xp, off the route" } } })
    expect(sections[1]).to_equal({ title = "Turn in on the way (1)", lines = { "[18] Raptor Horns (865): on the way (about 120 yd off the route)" } })
    expect(sections[2]).to_equal({ title = "Not worth finishing (1)", lines = { "[9] A Missing Hand (99048): grey, 10 xp, off the route" } })
    expect(sections[3].lines).to_equal({ "[22] Disrupt the Attacks (871): worth 1500 xp", "Supplies (5041): its level is not known" })
    expect(sections[4].actions[1].input.label).to_equal("Quest id")
  end)

  it("lists quests ready to turn in far away under Ready to turn in elsewhere, after Turn in on the way, the zone named", function()
    local sections = M.Quests(nil, {
      turnin = { { id = 819, name = "Chen's Empty Keg", level = 15, reason = "ready: turn in at The Barrens" } },
      elsewhere = { { id = 99048, name = "A Missing Hand", level = 9, reason = "ready: turn in at Durotar" } },
      keep = {}, abandon = {} })
    expect(titles(sections)).to_equal({ "Turn in on the way (1)", "Ready to turn in elsewhere (1)", "Why is a quest not shown?" })
    expect(sections[2].lines).to_equal({ "[9] A Missing Hand (99048): ready: turn in at Durotar" })
  end)

  it("puts the one-click Abandon button on the Not worth finishing part only", function()
    local button = { label = "Abandon these 1", run = function() end }
    local sections = M.Quests(nil, { turnin = {}, keep = { { id = 2, name = "K", reason = "on the route" } },
      abandon = { { id = 1, name = "A", reason = "grey, off the route" } } }, button)
    expect(sections[1].actions).to_equal({ button })
    expect(sections[2].actions).to_be_nil()
  end)

  it("puts each quest's Keep button after the Abandon button, and a Stop keeping button under Keep", function()
    local button = { label = "Abandon these 1", run = function() end }
    local keepA = { label = "Keep A", run = function() end }
    local stopK = { label = "Stop keeping K", run = function() end }
    local sections = M.Quests(nil, { turnin = {}, keep = { { id = 2, name = "K", reason = "you chose to keep it", kept = true } },
      abandon = { { id = 1, name = "A", reason = "grey, off the route" } } }, button, { abandon = { keepA }, keep = { stopK } })
    expect(sections[1].actions).to_equal({ button, keepA })
    expect(sections[2].actions).to_equal({ stopK })
  end)

  it("puts a /taur why answer first and says when the log is empty", function()
    local sections = M.Quests({ title = "Why quest 5", lines = { "x" } }, { turnin = {}, keep = {}, abandon = {} })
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
    expect(commands).to_equal({ "check", "dump", "dump", "orphans", "setup", "combat", "combat", "combat", "combat", "route<Level>", "why<Quest id>" })
    expect(sections[2]).to_equal({ title = "Sources", lines = { "RestedXP: up" } })
  end)
end)
