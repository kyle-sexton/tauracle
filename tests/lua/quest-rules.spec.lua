-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Features/Quests/Rules.lua

local ns = __addon_ns
local Rules = ns.QuestRules
ns.ClientApi.HasBit = function(mask, bitValue) return math.floor(mask / bitValue) % 2 == 1 end

local done, log, skills = {}, {}, {}
local who = {
  level = 12, raceBit = 32, classBit = 1024, faction = "Horde", blacklist = { [700] = true, [701] = "map" },
  done = function(id) return done[id] == true end, inLog = function(id) return log[id] == true end,
  skill = function(id) return skills[id] end, knows = function(id) return id == 133 end,
}
local function quest(fields)
  local q = { id = 1, name = "Q", level = 12, requiredLevel = 10 }
  for k, v in pairs(fields or {}) do q[k] = v end
  return q
end
local function why(q, r)
  local rules = {}
  for i, w in ipairs(Rules.Why(q, r or {}, who)) do rules[i] = w[1] end
  return rules
end

describe("Quest rules", function()
  it("lets a plain quest at the player's level through", function()
    expect(why(quest())).to_equal({})
    expect(Rules.Doable(quest(), {}, who)).to_equal(true)
  end)

  it("blacklist: a quest Questie lists as not in Forever is never doable; HIDE_ON_MAP is doable but never shown", function()
    expect(why(quest({ id = 700 }))).to_equal({ "blacklist" })
    expect(why(quest({ id = 701 }))).to_equal({})
    expect(Rules.Shown(quest({ id = 701 }), {}, who, {})).to_equal(false)
    expect(Rules.Shown(quest({ id = 702 }), {}, who, {})).to_equal(true)
  end)

  it("race and class: the masks must hold the player's bit, and 0 or none allows all", function()
    expect(why(quest({ races = 1 }))).to_equal({ "race" })
    expect(why(quest({ races = 32 + 2 }))).to_equal({})
    expect(why(quest({ races = 0 }))).to_equal({})
    expect(why(quest({ classes = 1 }))).to_equal({ "class" })
    expect(why(quest({ classes = 1024 }))).to_equal({})
  end)

  it("faction: a quest whose every giver serves only the other faction is shut; one hostile to both is not, as in Questie", function()
    expect(why(quest(), { starterFactions = { "A" } })).to_equal({ "faction" })
    expect(why(quest(), { starterFactions = { "A", "A" } })).to_equal({ "faction" })
    expect(why(quest(), { starterFactions = { false } })).to_equal({})
    expect(why(quest(), { starterFactions = { "A", "AH" } })).to_equal({})
    expect(why(quest(), { starterFactions = { "H" } })).to_equal({})
  end)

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
    expect(Rules.Why(quest(), { skill = { 186, 50 } }, who)[1][2]).to_equal("needs skill 50 in skill line 186 (you have 49)")
    skills[186] = 50
    expect(why(quest(), { skill = { 186, 50 } })).to_equal({})
    skills[186] = nil
  end)

  it("prerequisite chain: every group quest done, one of the single ones, the parent in the log, the chain not moved past", function()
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
  end)

  it("exclusiveTo: a quest taken or done from its exclusive group shuts it, and so does its breadcrumb target", function()
    expect(why(quest(), { exclusiveTo = { 40, 41 } })).to_equal({})
    log[41] = true
    expect(why(quest(), { exclusiveTo = { 40, 41 } })).to_equal({ "exclusive" })
    expect(Rules.Why(quest(), { exclusiveTo = { 40, 41 } }, who)[1][2]).to_equal("you took quest 41 instead")
    expect(why(quest(), { breadcrumbFor = 41 })).to_equal({ "breadcrumb" })
    log[41] = nil
  end)

  it("spell and disabled: a required spell known (or, negative, not known); a disabling quest not held; an end quest not done", function()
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
  end)

  it("done and in-log quests are not available, with every failing rule listed in order", function()
    done[1] = true
    expect(why(quest({ races = 1 }))).to_equal({ "done", "race" })
    done[1] = nil
  end)
end)

describe("Quest display filters", function()
  it("hides a grey quest below the trivial range unless asked, and keeps one at its edge", function()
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

  it("tags titles as Questie does: + elite, D dungeon, R raid, nothing for a plain quest", function()
    expect({ Rules.LevelTag(12, 1), Rules.LevelTag(24, 81), Rules.LevelTag(60, 89), Rules.LevelTag(5, nil), Rules.LevelTag(5, 41) })
      .to_equal({ "[12+] ", "[24D] ", "[60R] ", "[5] ", "[5] " })
  end)
end)

describe("Quest XP", function()
  it("scales a quest's base XP by the level penalty and rounds as the server does", function()
    -- 875 base at quest level 12: levels 10 and 17 keep 10/10; 18 gives 8/10 = 700; 21 gives 2/10 = 175 -> 180;
    -- 25 hits the floor of 1/10 = 87.5 -> 85; level 60 gives nothing.
    expect({ Rules.Xp(875, 12, 10), Rules.Xp(875, 12, 17), Rules.Xp(875, 12, 18), Rules.Xp(875, 12, 21), Rules.Xp(875, 12, 25), Rules.Xp(875, 12, 60) })
      .to_equal({ 875, 875, 700, 180, 85, 0 })
    -- 1430 base above 1000 rounds to 50: 1450.
    expect(Rules.Xp(1430, 30, 30)).to_equal(1450)
    expect(Rules.Xp(nil, 12, 10)).to_equal(0)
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
  local function item(npcs, objects) return { kind = "item", id = 5006, name = "Khazgorm's Journal", npcs = npcs, objects = objects } end

  it("an object when only objects hold it", function()
    expect(Rules.ItemSource(item({}, { crate }), npc, rate)).to_equal({ kind = "object", npcs = {}, objects = { crate } })
  end)

  it("a named NPC when one NPC drops it, with QuestieDB's drop chance", function()
    local src = Rules.ItemSource(item({ 1 }), npc, rate)
    expect({ src.kind, src.npcs[1].name, src.npcs[1].rate, src.npcs[1].points }).to_equal({ "npc", "Prospector Khazgorm", 92.5, rows[1].points })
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
