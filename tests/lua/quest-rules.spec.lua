-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Features/Quests/Rules.lua

local ns = __addon_ns
local Rules = ns.QuestRules
ns.ClientApi.HasBit = function(mask, bitValue) return math.floor(mask / bitValue) % 2 == 1 end

local done, log, skills = {}, {}, {}
local who = {
  level = 12,
  raceBit = 32,
  classBit = 1024,
  faction = "Horde",
  blacklist = { [700] = true, [701] = "map" },
  done = function(id) return done[id] == true end,
  inLog = function(id) return log[id] == true end,
  skill = function(id) return skills[id] end,
  knows = function(id) return id == 133 end,
}
local function quest(fields)
  local q = { id = 1, name = "Q", level = 12, requiredLevel = 10 }
  for k, v in pairs(fields or {}) do
    q[k] = v
  end
  return q
end
local function why(q, r)
  local rules = {}
  for i, w in ipairs(Rules.Why(q, r or {}, who)) do
    rules[i] = w[1]
  end
  return rules
end

describe("Quest rules", function()
  it("lets a plain quest at the player's level through", function()
    expect(why(quest())).to_equal({})
    expect(Rules.Doable(quest(), {}, who)).to_equal(true)
  end)

  it("treats a quest without a rules record as one without rules", function()
    expect(Rules.Why(quest(), nil, who)).to_equal({})
    expect(Rules.Doable(quest(), nil, who)).to_equal(true)
    expect(Rules.Shown(quest(), nil, who, {})).to_equal(true)
  end)

  it(
    "blacklist: a quest Questie lists as not in Forever is never doable; HIDE_ON_MAP is doable but never shown",
    function()
      expect(why(quest({ id = 700 }))).to_equal({ "blacklist" })
      expect(why(quest({ id = 701 }))).to_equal({})
      expect(Rules.Shown(quest({ id = 701 }), {}, who, {})).to_equal(false)
      expect(Rules.Shown(quest({ id = 702 }), {}, who, {})).to_equal(true)
    end
  )

  it("race and class: the masks must hold the player's bit, and 0 or none allows all", function()
    expect(why(quest({ races = 1 }))).to_equal({ "race" })
    expect(why(quest({ races = 32 + 2 }))).to_equal({})
    expect(why(quest({ races = 0 }))).to_equal({})
    expect(why(quest({ classes = 1 }))).to_equal({ "class" })
    expect(why(quest({ classes = 1024 }))).to_equal({})
  end)

  it(
    "faction: a quest whose every giver serves only the other faction is shut; one hostile to both is not, as in Questie",
    function()
      expect(why(quest(), { starterFactions = { "A" } })).to_equal({ "faction" })
      expect(why(quest(), { starterFactions = { "A", "A" } })).to_equal({ "faction" })
      expect(why(quest(), { starterFactions = { false } })).to_equal({})
      expect(why(quest(), { starterFactions = { "A", "AH" } })).to_equal({})
      expect(why(quest(), { starterFactions = { "H" } })).to_equal({})
    end
  )

  it("level: the required level (the quest level when it is 0) and the maximum level", function()
    expect(why(quest({ requiredLevel = 13 }))).to_equal({ "level" })
    expect(why(quest({ requiredLevel = 0, level = 13 }))).to_equal({ "level" })
    expect(why(quest({ requiredLevel = 12 }))).to_equal({})
    expect(why(quest(), { maxLevel = 11 })).to_equal({ "level" })
    expect(why(quest(), { maxLevel = 12 })).to_equal({})
  end)

  it("profession: the skill line must be trained to the required value", function()
    expect(why(quest(), { skill = { 186, 50 } })).to_equal({ "profession" })
    skills[186] = 49
    expect(Rules.Why(quest(), { skill = { 186, 50 } }, who)[1][2]).to_equal(
      "needs skill 50 in skill line 186 (you have 49)"
    )
    skills[186] = 50
    expect(why(quest(), { skill = { 186, 50 } })).to_equal({})
    skills[186] = nil
  end)

  it(
    "prerequisite chain: every group quest done, one of the single ones, the parent in the log, the chain not moved past",
    function()
      done[20] = true
      expect(why(quest({ preQuestGroup = { 20, 21 } }))).to_equal({ "prerequisite" })
      expect(why(quest({ preQuestGroup = { 20 } }))).to_equal({})
      expect(why(quest({ preQuestSingle = { 21, 22 } }))).to_equal({ "prerequisite" })
      expect(why(quest({ preQuestSingle = { 21, 20 } }))).to_equal({})
      expect(why(quest(), { parent = 30 })).to_equal({ "parent" })
      log[30] = true
      expect(why(quest(), { parent = 30 })).to_equal({})
      expect(why(quest(), { nextInChain = 30 })).to_equal({ "chain" })
      expect(why(quest(), { nextInChain = 31 })).to_equal({})
      done[20], log[30] = nil, nil
    end
  )

  it(
    "exclusiveTo: a quest taken or done from its exclusive group shuts it, and so does its breadcrumb target",
    function()
      expect(why(quest(), { exclusiveTo = { 40, 41 } })).to_equal({})
      log[41] = true
      expect(why(quest(), { exclusiveTo = { 40, 41 } })).to_equal({ "exclusive" })
      expect(Rules.Why(quest(), { exclusiveTo = { 40, 41 } }, who)[1][2]).to_equal("you took quest 41 instead")
      expect(why(quest(), { breadcrumbFor = 41 })).to_equal({ "breadcrumb" })
      log[41] = nil
    end
  )

  it(
    "spell and disabled: a required spell known (or, negative, not known); a disabling quest not held; an end quest not done",
    function()
      expect(why(quest(), { spell = 133 })).to_equal({})
      expect(why(quest(), { spell = 134 })).to_equal({ "spell" })
      expect(why(quest(), { spell = -133 })).to_equal({ "spell" })
      expect(why(quest(), { spell = -134 })).to_equal({})
      log[60] = true
      expect(why(quest(), { disabledBy = 60 })).to_equal({ "disabled" })
      log[60], done[61] = nil, true
      expect(why(quest(), { disabledBy = 60 })).to_equal({})
      expect(why(quest(), { untilDone = 61 })).to_equal({ "disabled" })
      done[61] = nil
    end
  )

  it("done and in-log quests are not available, with every failing rule listed in order", function()
    done[1] = true
    expect(why(quest({ races = 1 }))).to_equal({ "done", "race" })
    done[1] = nil
  end)
end)

describe("Quest display filters", function()
  it("hides a gray quest below the trivial range unless asked, and keeps one at its edge", function()
    expect(Rules.Shown(quest({ level = 6 }), {}, who, { greenRange = 5 })).to_equal(false)
    expect(Rules.Shown(quest({ level = 7 }), {}, who, { greenRange = 5 })).to_equal(true)
    expect(Rules.Shown(quest({ level = 6 }), {}, who, { greenRange = 5, trivial = true })).to_equal(true)
  end)

  it("hides repeatable and group quests unless their filter is on", function()
    expect(Rules.Shown(quest(), { special = 1 }, who, {})).to_equal(false)
    expect(Rules.Shown(quest(), { flags = 4096 }, who, {})).to_equal(false)
    expect(Rules.Shown(quest(), { special = 1 }, who, { repeatable = true })).to_equal(true)
    expect(Rules.Shown(quest(), {}, who, {}, 81)).to_equal(false)
    expect(Rules.Shown(quest(), { flags = 64 }, who, {})).to_equal(false)
    expect(Rules.Shown(quest(), {}, who, { group = true }, 1)).to_equal(true)
  end)

  it(
    "tags titles as Questie does: + elite, D dungeon, R raid, nothing for a plain quest",
    function()
      expect({
        Rules.LevelTag(12, 1),
        Rules.LevelTag(24, 81),
        Rules.LevelTag(60, 89),
        Rules.LevelTag(5, nil),
        Rules.LevelTag(5, 41),
      }).to_equal({ "[12+] ", "[24D] ", "[60R] ", "[5] ", "[5] " })
    end
  )
end)

describe("Quest XP", function()
  local measured = {
    { "12/3 18:24:11", "6441 Satyr Horns", 26, 26, 2100, 2100 },
    { "12/3 21:08:13", "30 Trial of the Sea Lion", 16, 26, 880, 440 },
    { "12/3 21:23:34", "31 Aquatic Form", 16, 26, 1150, 575 },
    { "12/3 21:32:51", "5881 Calling in the Reserves", 28, 26, 1150, 1150 },
    { "12/3 21:42:39", "4542 Message to Freewind Post", 25, 26, 510, 500 },
    { "12/3 22:02:37", "1149 Test of Faith", 26, 26, 1050, 1050 },
    { "12/3 22:04:41", "4841 Pacify the Centaur", 25, 26, 2000, 2000 },
    { "12/3 22:57:50", "6503 Ashenvale Outrunners", 24, 26, 1950, 1950 },
    { "12/3 23:32:11", "6562 Trouble in the Deeps", 22, 27, 435, 440 },
    { "12/3 23:36:05", "25 Stonetalon Standstill", 25, 27, 2000, 2000 },
    { "12/4 01:03:14", "6564 Allegiance to the Old Gods", 22, 27, 1300, 1300 },
  }
  for _, row in ipairs(measured) do
    it(
      string.format("pays what Forever paid for %s (q%d at %d, %s): %d", row[2], row[3], row[4], row[1], row[6]),
      function() expect(Rules.Xp(row[5], row[3], row[4])).to_equal(row[6]) end
    )
  end

  it(
    "gives a dungeon quest its row's XP until more turn-ins confirm a dungeon multiplier",
    function() expect({ Rules.Xp(2750, 27, 27), Rules.Xp(3050, 30, 27) }).to_equal({ 2750, 3050 }) end
  )

  it(
    "steps down to 80% and 60% and never below 50% as the quest falls behind the player",
    function()
      expect({
        Rules.Xp(1000, 20, 25),
        Rules.Xp(1000, 20, 26),
        Rules.Xp(1000, 20, 27),
        Rules.Xp(1000, 20, 28),
        Rules.Xp(1000, 5, 40),
      }).to_equal({ 1000, 800, 600, 500, 500 })
    end
  )

  it("gives nothing at the level cap or without a base", function()
    expect({ Rules.Xp(875, 12, 60), Rules.Xp(nil, 12, 10), Rules.Xp(875, 12, 59, 59) }).to_equal({ 0, 0, 0 })
    expect(Rules.Xp(1430, 30, 30)).to_equal(1450)
  end)
end)

describe("Where a collect objective's item comes from", function()
  local rows = {
    [1] = { id = 1, name = "Prospector Khazgorm", rank = 0, points = { { uiMapId = 1413, x = 0.47, y = 0.86 } } },
    [2] = { id = 2, name = "Plainstrider", rank = 0, points = {} },
    [3] = { id = 3, name = "Fleeting Plainstrider", rank = 0, points = {} },
  }
  local function npc(id) return rows[id] end
  local function rate(id) return id == 1 and 92.5 or nil end
  local crate = { id = 9, name = "Dusty Crate", points = {} }
  local function item(npcs, objects)
    return { kind = "item", id = 5006, name = "Khazgorm's Journal", npcs = npcs, objects = objects }
  end

  it(
    "an object when only objects hold it",
    function()
      expect(Rules.ItemSource(item({}, { crate }), npc, rate)).to_equal({
        kind = "object",
        npcs = {},
        objects = { crate },
      })
    end
  )

  it("a named NPC when one NPC drops it, with QuestieDB's drop chance", function()
    local src = Rules.ItemSource(item({ 1 }), npc, rate)
    expect({ src.kind, src.npcs[1].name, src.npcs[1].rate, src.npcs[1].points }).to_equal({
      "npc",
      "Prospector Khazgorm",
      92.5,
      rows[1].points,
    })
  end)

  it("a random drop when several NPCs drop it, or NPCs and objects both hold it", function()
    expect(Rules.ItemSource(item({ 2, 3 }), npc, rate).kind).to_equal("drop")
    expect(Rules.ItemSource(item({ 1 }, { crate }), npc, rate).kind).to_equal("drop")
  end)

  it("nothing for another kind of objective, an item nothing holds, or droppers no source knows", function()
    expect(Rules.ItemSource({ kind = "creature", npcs = { 1 } }, npc, rate)).to_be_nil()
    expect(Rules.ItemSource(item({}), npc, rate)).to_be_nil()
    expect(Rules.ItemSource(item({ 77 }), npc, rate)).to_be_nil()
  end)
end)

describe("Quest log triage", function()
  local turok = { level = 24, greenRange = 7, needed = 18000 }
  local function q(fields)
    local out = { id = 1, name = "Q", level = 22, xp = 1500, onRoute = false, followers = {}, reward = { value = 0 } }
    for k, v in pairs(fields) do
      out[k] = v
    end
    return out
  end
  local function triage(fields, without, player)
    local t = q(fields)
    if without then t[without] = nil end
    return { Rules.Triage(t, player or turok) }
  end

  it("puts a quest ready to turn in under Turn in, on the way when its finisher is a short detour", function()
    expect(triage({ name = "Raptor Horns", level = 18, complete = true, onTheWay = true, yards = 120 })).to_equal({
      "turnin",
      "on the way (about 120 yd off the route)",
    })
    expect(triage({ name = "Chen's Empty Keg", level = 15, complete = true, where = "The Barrens", here = true })).to_equal({
      "turnin",
      "ready: turn in at The Barrens",
    })
    expect(triage({ level = 20, complete = true, onRoute = true, onTheWay = true })).to_equal({
      "turnin",
      "the route turns it in",
    })
  end)

  it(
    "puts a quest ready to turn in far from the route and outside your zone under Ready to turn in elsewhere",
    function()
      expect(triage({ name = "A Missing Hand", level = 9, complete = true, where = "Durotar" })).to_equal({
        "elsewhere",
        "ready: turn in at Durotar",
      })
      expect(triage({ name = "Resting in Pieces", level = 17, complete = true, where = "Silverpine Forest" })).to_equal({
        "elsewhere",
        "ready: turn in at Silverpine Forest",
      })
      expect(triage({ level = 20, complete = true })).to_equal({
        "elsewhere",
        "ready to turn in, its finisher not known",
      })
    end
  )

  it("never abandons a quest ready to turn in, however gray", function()
    expect(triage({ level = 9, xp = 10, complete = true })[1]).to_equal("elsewhere")
    expect(triage({ level = 9, xp = 10, complete = true, here = true, where = "The Barrens" })[1]).to_equal("turnin")
  end)

  it("abandons a gray quest off the route with no chain worth taking, and says why", function()
    expect(triage({ name = "A Missing Hand", level = 9, xp = 10 })).to_equal({ "abandon", "grey, 10 xp, off the route" })
    expect(triage({ name = "Traditions of the Bluff", level = 10, xp = 0 })).to_equal({
      "abandon",
      "grey, off the route",
    })
  end)

  it(
    "abandons a near-gray quest (low experience at your level) only when its objectives are far from the route",
    function()
      expect(triage({ level = 18, xp = 400 })).to_equal({
        "abandon",
        "low xp (400), off the route, its objectives far from it",
      })
      expect(triage({ level = 18, xp = 400, near = true })).to_equal({ "keep", "its objectives are on your way" })
    end
  )

  it(
    "calls a low-xp quest on the way not worth the time, never far",
    function()
      expect(triage({ level = 18, xp = 400, near = true, worth = false })).to_equal({
        "abandon",
        "low xp (400), off the route, too little for the time",
      })
    end
  )

  local splintertree = { level = 28, greenRange = 8, needed = 30000 }
  local ON_THE_WAY = {
    {
      "gray, objectives on the route (Naga at the Zoram Strand, Ashenvale, Horde)",
      { name = "Naga at the Zoram Strand", level = 19, xp = 725, near = true },
      splintertree,
      { "keep", "its objectives are on your way" },
    },
    {
      "gray, partial progress, objectives on the route (9/20 Wrathtail Head)",
      { name = "Naga at the Zoram Strand", level = 19, xp = 725, near = true, progress = { done = 9, of = 20 } },
      splintertree,
      { "keep", "9/20 done, its objectives are on your way" },
    },
    {
      "gray, partial progress, turn-in on the route (Zoram'gar Outpost)",
      { name = "Naga at the Zoram Strand", level = 19, xp = 725, endNear = true, progress = { done = 9, of = 20 } },
      splintertree,
      { "keep", "9/20 done, its turn-in is on your way" },
    },
    {
      "gray, objectives and turn-in on the route",
      { level = 19, xp = 725, near = true, endNear = true },
      splintertree,
      { "keep", "its objectives and turn-in are on your way" },
    },
    {
      "gray far away (A Missing Hand, Durotar, Horde)",
      { name = "A Missing Hand", level = 9, xp = 10 },
      nil,
      { "abandon", "grey, 10 xp, off the route" },
    },
    {
      "gray far away with partial progress says what is lost",
      { level = 9, xp = 10, progress = { done = 3, of = 8 } },
      nil,
      { "abandon", "grey, 10 xp, off the route, 3/8 done" },
    },
    {
      "low xp, objectives on the route (Elwynn Forest, Alliance)",
      { name = "Princess Must Die!", level = 18, xp = 400, near = true },
      nil,
      { "keep", "its objectives are on your way" },
    },
    {
      "low xp, turn-in on the route (Westfall, Alliance)",
      { name = "The Defias Brotherhood", level = 18, xp = 400, endNear = true },
      nil,
      { "keep", "its turn-in is on your way" },
    },
    {
      "low xp far away",
      { level = 18, xp = 400 },
      nil,
      { "abandon", "low xp (400), off the route, its objectives far from it" },
    },
    {
      "no objective done yet: no progress in the reason",
      { level = 9, xp = 10, near = true, progress = { done = 0, of = 8 } },
      nil,
      { "keep", "its objectives are on your way" },
    },
    {
      "class quest far away",
      { name = "Gathering the Cure", level = 14, xp = 80, class = true },
      nil,
      { "keep", "class quest" },
    },
    {
      "class quest on the way stays a class quest",
      { level = 14, xp = 80, class = true, near = true },
      nil,
      { "keep", "class quest" },
    },
    {
      "item-started quest far away",
      { level = 9, xp = 10, startItem = true },
      nil,
      { "keep", "an item started it: abandoning loses it" },
    },
    {
      "on the way but no route to compare with",
      { level = 9, xp = 10, near = true },
      nil,
      { "keep", "no route to compare with" },
      "onRoute",
    },
    { "the player chose to keep it", { level = 9, xp = 10, kept = true }, nil, { "keep", "you chose to keep it" } },
    {
      "kept and ready to turn in still turns in",
      { level = 9, xp = 10, kept = true, complete = true, here = true },
      nil,
      { "turnin", "ready to turn in" },
    },
  }
  for _, case in ipairs(ON_THE_WAY) do
    it("on the way: " .. case[1], function() expect(triage(case[2], case[5], case[3])).to_equal(case[4]) end)
  end

  local WORTH = {
    {
      "gray on the way, not worth the trip (Goblin Invaders, Stonetalon)",
      { name = "Goblin Invaders", level = 19, xp = 725, near = true, worth = false },
      { "abandon", "grey, 725 xp, off the route" },
    },
    {
      "not gray, full experience, but a flight away for less than the route makes (Egg Hunt, The Barrens)",
      { name = "Egg Hunt", level = 22, xp = 1750, near = true, worth = false },
      { "keep", "worth 1750 xp, not on your way now" },
    },
    {
      "the same quest worth the trip",
      { name = "Egg Hunt", level = 22, xp = 1750, worth = true },
      { "keep", "worth 1750 xp" },
    },
    {
      "the same quest with no weighing (no position or route step)",
      { name = "Egg Hunt", level = 22, xp = 1750 },
      { "keep", "worth 1750 xp" },
    },
    {
      "not worth the trip but the route ahead uses it",
      { level = 19, xp = 725, worth = false, onRoute = true },
      { "keep", "on the route" },
    },
    {
      "not worth the trip but a class quest",
      { level = 19, xp = 725, worth = false, class = true },
      { "keep", "class quest" },
    },
    {
      "not worth the trip but an item started it",
      { level = 19, xp = 725, worth = false, startItem = true },
      { "keep", "an item started it: abandoning loses it" },
    },
    {
      "not worth the trip but its reward is an upgrade",
      { level = 19, xp = 725, worth = false, reward = { value = 0, upgrade = "Belt" } },
      { "keep", "reward Belt is an upgrade" },
    },
    {
      "not worth the trip but ready to turn in here",
      { level = 19, xp = 725, worth = false, complete = true, here = true },
      { "turnin", "ready to turn in" },
    },
  }
  for _, case in ipairs(WORTH) do
    it("worth the trip: " .. case[1], function() expect(triage(case[2], nil, splintertree)).to_equal(case[3]) end)
  end

  it(
    "keeps a quest worth its experience, one on the route, and every quest when there is no route to compare with",
    function()
      expect(triage({ level = 22, xp = 1500 })).to_equal({ "keep", "worth 1500 xp" })
      expect(triage({ level = 9, xp = 10, onRoute = true })).to_equal({ "keep", "on the route" })
      expect(triage({ level = 9, xp = 10 }, "onRoute")).to_equal({ "keep", "no route to compare with" })
    end
  )

  it("keeps class quests, profession unlocks (Camping 101), special quest lines and quests an item started", function()
    expect(triage({ name = "Gathering the Cure", level = 14, xp = 80, class = true })).to_equal({
      "keep",
      "class quest",
    })
    expect(triage({ name = "Camping 101: Cooking", level = 6, xp = 0, profession = true })).to_equal({
      "keep",
      "profession unlock",
    })
    expect(triage({ level = 9, xp = 10, special = true })).to_equal({ "keep", "special quest line" })
    expect(triage({ level = 9, xp = 10, startItem = true })).to_equal({
      "keep",
      "an item started it: abandoning loses it",
    })
  end)

  it("keeps a quest whose reward is an upgrade, rare, or sells high, and one whose reward is not known yet", function()
    expect(triage({ level = 9, xp = 10, reward = { upgrade = "Tough Cloak", value = 0 } })).to_equal({
      "keep",
      "reward Tough Cloak is an upgrade",
    })
    expect(triage({ level = 9, xp = 10, reward = { rare = "Blue Ring", value = 0 } })).to_equal({
      "keep",
      "reward Blue Ring is rare or better",
    })
    expect(triage({ level = 9, xp = 10, reward = { value = 4800 } })).to_equal({ "keep", "reward worth 48s" })
    expect(triage({ level = 9, xp = 10, reward = { value = 4799 } })[1]).to_equal("abandon")
    expect(triage({ level = 9, xp = 10, reward = { unknown = true, value = 0 } })).to_equal({
      "keep",
      "reward not known yet",
    })
    expect(triage({ level = 9, xp = 10 }, "reward")).to_equal({ "keep", "reward not known yet" })
  end)

  it(
    "keeps a quest whose chain leads to a quest on the route or to a higher one not gray, not to another gray one",
    function()
      local onRoute = { { id = 2, name = "The Next One", level = 10, onRoute = true } }
      expect(triage({ level = 9, xp = 10, followers = onRoute })).to_equal({
        "keep",
        "leads to The Next One, on the route",
      })
      local higher = { { id = 3, name = "Big Finish", level = 20 } }
      expect(triage({ level = 9, xp = 10, followers = higher })).to_equal({ "keep", "leads to Big Finish (level 20)" })
      local gray = { { id = 4, name = "Still Gray", level = 12 } }
      expect(triage({ level = 9, xp = 10, followers = gray })[1]).to_equal("abandon")
    end
  )

  it(
    "keeps a quest whose level is unknown",
    function() expect(triage({ xp = 0 }, "level")).to_equal({ "keep", "its level is not known" }) end
  )
end)
