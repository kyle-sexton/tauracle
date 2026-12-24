-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Spellbook.lua
-- loads: addon/Tauracle/Core/ClientApi/Trainer.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Automation.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Quests/Options.lua
-- loads: addon/Tauracle/Features/Gear/Options.lua
-- loads: addon/Tauracle/Features/Training/Options.lua
-- loads: addon/Tauracle/Features/Talents/Options.lua
-- loads: addon/Tauracle/Features/Gathering/Options.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Automation/Options.lua
-- loads: addon/Tauracle/Features/Settings/Options.lua
-- loads: addon/Tauracle/Features/CombatSetup/Options.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: tests/lua/support/WhatsTrainingSource.lua
-- loads: addon/Tauracle/Sources/RestedXP/Trainer.lua
-- loads: addon/Tauracle/Features/Training/Service.lua
-- loads: addon/Tauracle/Features/Training/Overlay.lua
-- loads: addon/Tauracle/Sources/TauracleData/Adapter.lua
-- loads: tests/lua/support/Globals.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
api.Now = function() return 1 end
api.InCombat = function() return false end
local class, race, level, money = "DRUID", 6, 10, 100000
api.PlayerClass = function() return class end
api.PlayerFaction = function() return "Horde" end
api.PlayerRaceId = function() return race end
api.PlayerLevel = function() return level end
api.Money = function() return money end
local known = { [1126] = true, [8921] = true, [774] = true, [5487] = true }
local book = {}
api.KnownSpell = function(id) return known[id] == true end
api.SpellInBook = function(id) return book[id] == true end
api.PetSpellInBook = function() return false end
local function spellName(id) return "spell" .. id end
api.SpellName = spellName
api.ItemName = function() return nil end
api.MapName = function(uiMapId) return "map" .. uiMapId end
local done = {}
api.IsQuestCompleted = function(id) return done[id] == true end
local standing = {}
api.FactionStanding = function(id) return standing[id], "faction" .. id end
local skills = {}
api.SkillRank = function(line) return skills[line] end
local yardsTo = {}
api.WorldVector = function(uiMapId) return 0, yardsTo[uiMapId] end
local printed = {}
api.Print = function(text) printed[#printed + 1] = text end
ns.Notices = { Say = function(_, text) api.Print(text) end }

ns.TrainerSpells = {
  DRUID = {
    [1] = { { id = 1126, cost = 10 } },
    [4] = { { id = 8921, cost = 100 }, { id = 774, cost = 100 } },
    [10] = {
      { id = 99, cost = 300, requiredIds = { 5487 } },
      { id = 5232, cost = 300, requiredIds = { 1126 } },
      { id = 6807, cost = 300, requiredIds = { 768 } },
      { id = 9001, cost = 300, faction = "Alliance" },
    },
    [12] = { { id = 5229, cost = 800 } },
    [24] = { { id = 3029, cost = 4500, requiredIds = { 16942 }, requiredTalentId = 16942 } },
  },
  PALADIN = {
    [4] = { { id = 19740, cost = 100 }, { id = 20271, cost = 100 } },
    [10] = { { id = 20287, cost = 300, requiredIds = { 20154 } } },
  },
  HUNTER = {
    [10] = { { id = 4187, cost = 10 }, { id = 1130, cost = 300 } },
  },
  PRIEST = {
    [18] = {
      { id = 527, cost = 1500 },
      { id = 19236, cost = 1500, race = 3 },
      { id = 9035, cost = 1500, races = { 2, 5 } },
    },
  },
}
local baseData = {
  overridden = { PALADIN = { { 20154, 21084 } } },
  petAbilities = { [4187] = true },
  questSpells = {},
  factions = {
    factions = { [81] = { side = 2, city = true }, [609] = { side = 0 } },
    roles = { DRUID = { Horde = { 81, 609 } } },
  },
  weapons = {},
  ranks = {},
}
ns.TrainerData = baseData
TauracleData = { zones = { [1638] = { 1456 } } }
local curatedDruid = {
  [1126] = true,
  [8921] = true,
  [774] = true,
  [99] = true,
  [5232] = true,
  [6807] = true,
  [3029] = true,
  [8924] = true,
}
ns.RXPTrainerSpells = { DRUID = curatedDruid }

TauracleJournal = nil
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.WhatsTraining)
registry:Register(ns.SourceAdapters.RestedXPTrainer)
registry:Load()
ns.Sources = registry

local T = Tauracle.Training

local function ids(list)
  local out = {}
  for i, s in ipairs(list) do
    out[i] = s.spellId
  end
  table.sort(out)
  return out
end

local function lastEntry(kind)
  for i = #TauracleJournal.entries, 1, -1 do
    local e = TauracleJournal.entries[i]
    if e.kind == kind then return e end
  end
end

local function questRow(atLevel, questId)
  return { { races = { 6 }, level = atLevel, area = 1638, quests = { questId } } }
end

local function nameCatForm()
  api.SpellName = function(id) return id == 768 and "Cat Form" or spellName(id) end
end

local function reset()
  api.SpellName = spellName
  class, race, level, money, printed, T.lastTold = "DRUID", 6, 10, 100000, {}, nil
  book, done, standing, skills, yardsTo = {}, {}, {}, {}, {}
  ns.TrainerData = baseData
  curatedDruid[5232] = true
  ns.Settings:Reset("training.ignored", "character")
end

describe("Training service", function()
  it("lists a level 10 Druid's trainable spells from the snapshot, skipping known ones", function()
    reset()
    expect(ids(T:Due())).to_equal({ 99, 5232 })
  end)

  it("skips a spell whose required spell is not known", function()
    reset()
    for _, s in ipairs(T:Due()) do
      expect(s.spellId == 6807).to_equal(false)
    end
  end)

  it("skips the other faction's spells and spells above the player's level", function()
    reset()
    local due = ids(T:Due())
    for _, id in ipairs(due) do
      expect(id == 9001 or id == 5229).to_equal(false)
    end
  end)

  it("skips a talent-granted rank until the talent is learned", function()
    reset()
    level, known[16942] = 24, nil
    for _, s in ipairs(T:Due()) do
      expect(s.spellId == 3029).to_equal(false)
    end
    known[16942] = true
    local found = false
    for _, s in ipairs(T:Due()) do
      if s.spellId == 3029 then found = true end
    end
    expect(found).to_equal(true)
    known[16942] = nil
  end)

  local function claws(run)
    local names, ranks, learned = api.SpellName, api.SpellSubtext, api.BookSpells
    local titles = { [1082] = "Claw", [3029] = "Claw", [5201] = "Claw", [16942] = "Sharpened Claws" }
    local numbers = { [1082] = "Rank 1", [3029] = "Rank 2", [5201] = "Rank 3" }
    api.SpellName = function(id) return titles[id] or names(id) end
    api.SpellSubtext = function(id) return numbers[id] end
    api.BookSpells = function() return { { id = 3029, name = "Claw" } } end
    local data, saved = ns.TrainerData, ns.TrainerSpells.DRUID
    ns.TrainerData = setmetatable({ overridden = { DRUID = { { 16942, 3029, 5201 } } } }, { __index = baseData })
    ns.TrainerSpells.DRUID = {
      [20] = { { id = 1082, cost = 2000 } },
      [28] = { { id = 3029, cost = 4500 } },
      [38] = { { id = 5201, cost = 8100 } },
    }
    level, known[3029] = 28, true
    run(numbers)
    api.SpellName, api.SpellSubtext, api.BookSpells = names, ranks, learned
    ns.TrainerData, ns.TrainerSpells.DRUID, known[3029] = data, saved, nil
  end

  it("never offers a lower rank than the spellbook holds, whatever the rank groups say", function()
    reset()
    claws(function(numbers)
      expect(ids(T:Due())).to_equal({})
      numbers[1082], numbers[3029] = nil, nil
      expect(ids(T:Due())).to_equal({})
      level, numbers[1082], numbers[3029], numbers[5201] = 38, "Rank 1", "Rank 2", "Rank 3"
      expect(ids(T:Due())).to_equal({ 5201 })
    end)
  end)

  it("takes the trainer's word: what the trainer does not offer at this level is no longer due", function()
    reset()
    TauracleCharacter = {}
    expect(ids(T:Due())).to_equal({ 99, 5232 })
    T:Heard({
      { spellId = 99, name = "spell99", kind = "unavailable" },
      { spellId = 5232, name = "spell5232", kind = "available" },
    })
    expect(ids(T:Due())).to_equal({ 5232 })
    level = 11
    expect(ids(T:Due())).to_equal({ 99, 5232 })
    level = 10
    TauracleCharacter = {}
    T:Heard({ { spellId = 7, name = "Cooking", kind = "available" } })
    expect(ids(T:Due())).to_equal({ 99, 5232 })
    claws(function()
      api.BookSpells, known[3029] = function() return {} end, nil
      TauracleCharacter = {}
      expect(ids(T:Due())).to_equal({ 1082, 3029 })
      T:Heard({ { spellId = 5201, name = "Claw", rank = "Rank 3", kind = "unavailable" } })
      expect(ids(T:Due())).to_equal({})
    end)
    TauracleCharacter = nil
  end)

  it("waits for the whole trainer list, and takes back a refusal once the trainer offers the spell", function()
    reset()
    claws(function()
      api.BookSpells, known[3029] = function() return {} end, nil
      TauracleCharacter = {}
      T:Heard({
        { name = "Claw", rank = "Rank 2", kind = "available" },
        { spellId = 5201, name = "Claw", rank = "Rank 3", kind = "unavailable" },
      })
      expect(ids(T:Due())).to_equal({ 1082, 3029 })
      T:Heard({ { spellId = 5201, name = "Claw", rank = "Rank 3", kind = "unavailable" } })
      expect(ids(T:Due())).to_equal({})
      T:Heard({
        { spellId = 3029, name = "Claw", rank = "Rank 2", kind = "available" },
        { spellId = 5201, name = "Claw", rank = "Rank 3", kind = "unavailable" },
      })
      expect(ids(T:Due())).to_equal({ 3029 })
    end)
    TauracleCharacter = nil
  end)

  it("advises nothing while the game has not read the spellbook, and advises once it has", function()
    reset()
    local slots = {}
    local savedBook, savedEnum, data = C_SpellBook, Enum, ns.TrainerData
    ns.TestGlobals.Enum = { SpellBookSpellBank = { Player = 0 }, SpellBookItemType = { Spell = 1 } }
    ns.TestGlobals.C_SpellBook = {
      GetNumSpellBookSkillLines = function() return 1 end,
      GetSpellBookSkillLineInfo = function() return { itemIndexOffset = 0, numSpellBookItems = #slots } end,
      GetSpellBookItemType = function(slot) return 1, slots[slot], slots[slot] end,
      GetSpellBookItemName = function(slot) return "spell" .. slots[slot] end,
      IsSpellBookItemPassive = function() return false end,
    }
    ns.TrainerData = setmetatable({ weapons = { [227] = { classes = { DRUID = true } } } }, { __index = baseData })
    known, skills = {}, { [356] = 100 }
    T:Notify()
    local priorities = T:Priorities()
    expect({
      #T:Due(),
      #T:Upcoming(),
      #T:QuestTaught(),
      #T:RankUps(),
      #T:WeaponSkills(),
      #priorities.key,
      #priorities.minor,
      #printed,
    }).to_equal({ 0, 0, 0, 0, 0, 0, 0, 0 })
    slots = { 1126 }
    known = { [1126] = true, [8921] = true, [774] = true, [5487] = true }
    T:Notify()
    expect({ ids(T:Due()), #printed }).to_equal({ { 99, 5232 }, 1 })
    ns.TestGlobals.C_SpellBook, ns.TestGlobals.Enum, ns.TrainerData = savedBook, savedEnum, data
  end)

  it("counts a spell in the spellbook as known, as well as a known one", function()
    reset()
    book[5232] = true
    expect(ids(T:Due())).to_equal({ 99 })
  end)

  it("still shows Seal of Righteousness rank 2 at 10 once Judgement replaced rank 1 (overriddenGroups)", function()
    reset()
    class = "PALADIN"
    known[19740], known[20271], known[21084] = true, true, true
    expect(ids(T:Due())).to_equal({ 20287 })
    known[21084] = nil
    expect(ids(T:Due())).to_equal({})
    known[19740], known[20271] = nil, nil
  end)

  it("leaves Hunter pet abilities to the pet trainer", function()
    reset()
    class = "HUNTER"
    expect(ids(T:Due())).to_equal({ 1130 })
  end)

  it("keeps a race-tagged row for its own races only", function()
    reset()
    class, level, race = "PRIEST", 18, 6
    expect(ids(T:Due())).to_equal({ 527 })
    race = 3
    expect(ids(T:Due())).to_equal({ 527, 19236 })
    race = 5
    expect(ids(T:Due())).to_equal({ 527, 9035 })
  end)

  it("gives each spell's cost, the total, and whether the player can pay it", function()
    reset()
    local due, total, affordable = T:Due()
    expect(due[1].cost).to_equal(300)
    expect(total).to_equal(600)
    expect(affordable).to_equal(true)
    money = 599
    expect(select(3, T:Due())).to_equal(false)
  end)

  it(
    "prices the spells at the cheapest trainer: 10% off from Honored, rounded as WhatsTraining's Pricing.lua",
    function()
      reset()
      expect(T:Price(T:Due())).to_equal(600)
      standing[81] = 6
      local price, at, base = T:Price(T:Due())
      expect(price).to_equal(540)
      expect(at.name).to_equal("faction81")
      expect(base).to_equal(600)
      money = 550
      expect(select(3, T:Due())).to_equal(true)
    end
  )

  it("lists the spells of the next two levels with their total", function()
    reset()
    local upcoming, total = T:Upcoming(2)
    expect(ids(upcoming)).to_equal({ 5229 })
    expect(total).to_equal(800)
    level = 9
    expect(ids((T:Upcoming(2)))).to_equal({ 99, 5232 })
  end)

  it("lists the class spells a quest teaches the player's race, with the quest, until the quest is done", function()
    reset()
    known[5487] = nil
    ns.TrainerData = {
      questSpells = {
        DRUID = {
          [5487] = {
            { races = { 4 }, level = 10, area = 1657, quests = { 6001 } },
            { races = { 6 }, level = 10, area = 1638, quests = { 6002 } },
          },
        },
      },
    }
    local taught = T:QuestTaught()
    expect(#taught).to_equal(1)
    expect(taught[1].spellId).to_equal(5487)
    expect(taught[1].quests).to_equal({ 6002 })
    expect(taught[1].uiMapIds).to_equal({ 1456 })
    expect(ids(taught[1].gates)).to_equal({ 99 })
    expect(T:TeachingQuests()).to_equal({ [6002] = 5487 })
    level = 9
    expect(#T:QuestTaught()).to_equal(0)
    level, done[6002] = 10, true
    expect(#T:QuestTaught()).to_equal(0)
    known[5487] = true
  end)

  it(
    "calls a due spell key when another rank of it is in the plan's macros, how long it has waited and its price",
    function()
      reset()
      ns.TrainerData = { overridden = { DRUID = { { 5232, 6756 } } } }
      ns.Plan:Use({ sourcePriority = {}, macros = { { body = "#showtooltip\n/cast [form:{form:768}] {6756}" } } })
      level = 12
      local p = T:Priorities()
      expect(ids(p.key)).to_equal({ 5232 })
      expect(p.keyNames).to_equal({ "spell5232" })
      expect(ids(p.minor)).to_equal({ 99, 5229 })
      expect(p.waited).to_equal(2)
      expect({ p.affordable, p.priceText, p.needText }).to_equal({ true, "3s", nil })
      money = 100
      p = T:Priorities()
      expect({ p.affordable, p.needText }).to_equal({ false, "2s" })
      ns.Plan:Use(nil)
    end
  )

  it("calls a plan spell key under its Forever id though RestedXP's list has only the Classic rank", function()
    reset()
    ns.TrainerSpells.DRUID[32] = { { id = 1328618, cost = 2000 } }
    curatedDruid[22568] = true
    ns.TrainerData = { overridden = { DRUID = { { 1328618, 22568, 22827 } } } }
    ns.Plan:Use({ sourcePriority = {}, macros = { { body = "/cast {1328618|1079}" } } })
    level = 32
    local p = T:Priorities()
    local key = ids(p.key)
    expect(key[#key]).to_equal(1328618)
    for _, s in ipairs(p.minor) do
      expect(s.spellId == 1328618).to_equal(false)
    end
    ns.Plan:Use(nil)
    ns.TrainerSpells.DRUID[32], curatedDruid[22568] = nil, nil
  end)

  it("calls a quest-taught form key, and with no plan every other spell minor", function()
    reset()
    known[5487] = nil
    ns.TrainerData =
      { questSpells = { DRUID = {
        [768] = questRow(10, 98362),
        [5487] = questRow(10, 6002),
      } } }
    nameCatForm()
    local p = T:Priorities()
    local byId = {}
    for _, q in ipairs(p.quests) do
      byId[q.spellId] = q
    end
    expect({ byId[768].key, byId[768].name, byId[768].waited }).to_equal({ true, "Cat Form", 0 })
    expect(byId[5487].key).to_equal(false)
    expect(#p.key).to_equal(0)
    known[5487] = true
  end)

  it("drops the ignored spells, by name for every rank, and offers the due and coming spells to ignore", function()
    reset()
    T:SetIgnored("spell5232", true)
    expect(ids(T:Due())).to_equal({ 99 })
    expect(ns.Settings.adapter:Read("training.ignored", "character")).to_equal({ spell5232 = true })
    expect(T:IgnoreChoices()).to_equal({ spell99 = "spell99", spell5232 = "spell5232", spell5229 = "spell5229" })
    T:SetIgnored("spell5232", false)
    expect(ids(T:Due())).to_equal({ 99, 5232 })
  end)

  it("offers the next profession rank once the skill reaches it, not a rank already trained", function()
    reset()
    ns.TrainerData = {
      ranks = {
        [186] = {
          { spell = 2576, skill = 50, rank = "Journeyman", source = "trainer", cost = 500 },
          { spell = 3564, skill = 125, rank = "Expert", source = "trainer", cost = 5000 },
        },
      },
    }
    skills[186] = 49
    expect(#T:RankUps()).to_equal(0)
    skills[186] = 50
    local ranks = T:RankUps()
    expect(#ranks).to_equal(1)
    expect(ranks[1].rank).to_equal("Journeyman")
    book[2576], skills[186] = true, 130
    expect(T:RankUps()[1].rank).to_equal("Expert")
    book[3564] = true
    expect(#T:RankUps()).to_equal(0)
  end)

  it("lists an unknown weapon skill for the class with its nearest weapon master", function()
    reset()
    ns.TrainerData = {
      weapons = {
        [227] = {
          classes = { DRUID = true },
          trainers = {
            Horde = {
              { name = "Sayoc", uiMapId = 1454, x = 81.7, y = 19.6 },
              { name = "Ansekhwa", uiMapId = 1456, x = 40.8, y = 62.6 },
            },
          },
        },
        [200] = { classes = { DRUID = false }, trainers = {} },
      },
    }
    yardsTo[1454], yardsTo[1456] = 900, 300
    local weapons = T:WeaponSkills()
    expect(#weapons).to_equal(1)
    expect(weapons[1].master.name).to_equal("Ansekhwa")
    expect(weapons[1].cost).to_equal(1000)
    local shown
    for _, sec in ipairs(T:Sections()) do
      if sec.title == "Weapon skills" then shown = sec.lines end
    end
    expect(shown).to_equal({ "Tauracle: spell227: Ansekhwa, map1456 40.8, 62.6, 10s" })
    known[227] = true
    expect(#T:WeaponSkills()).to_equal(0)
    known[227] = nil
    local rank = api.SkillRank
    api.SkillRank = function(line) return line == 136 and 89 or nil end
    expect(#T:WeaponSkills()).to_equal(0)
    api.SkillRank = rank
  end)

  it("lists a Warlock's demon tomes for the demons it can summon", function()
    reset()
    class = "WARLOCK"
    ns.TrainerData = {
      tomes = {
        byLevel = {
          [8] = { { itemId = 16302, cost = 100, family = "Imp" } },
          [10] = { { itemId = 16351, cost = 1200, family = "Voidwalker" } },
        },
        taught = { [16302] = 3110 },
      },
    }
    known[688] = true
    expect(#T:Tomes()).to_equal(1)
    expect(T:Tomes()[1].itemId).to_equal(16302)
    api.PetSpellInBook = function(id) return id == 3110 end
    expect(#T:Tomes()).to_equal(0)
    api.PetSpellInBook = function() return false end
    known[688] = nil
  end)
end)

describe("Trainer notice", function()
  it("tells the player once what to train, the cost and the next two levels, and records it", function()
    reset()
    T:Notify()
    T:Notify()
    expect(#printed).to_equal(1)
    expect(printed[1]).to_equal("Tauracle: train 2 skills, 6s: spell99, spell5232. Next two levels: 1 skill, 8s.")
    local last = lastEntry("trainer")
    expect(last.subject).to_equal("level:10")
    expect(last.data.count).to_equal(2)
    expect(last.data.total).to_equal(600)
    expect(last.data.upcoming).to_equal(1)
    expect(last.data.affordable).to_equal(true)
  end)

  it("tells it again after a reload, but journals it only when the list changed", function()
    reset()
    T:Notify()
    local count = #TauracleJournal.entries
    T.lastTold = nil
    ns.Journal:Init()
    T:Notify()
    expect(#printed).to_equal(2)
    expect(#TauracleJournal.entries).to_equal(count)
    known[99] = true
    T:Notify()
    expect(#TauracleJournal.entries).to_equal(count + 1)
    expect(lastEntry("trainer").data.spells).to_equal("5232")
    known[99] = nil
  end)

  it("says what the player is short of, and the discount where a trainer gives one", function()
    reset()
    money, standing[81] = 500, 6
    T:Notify()
    expect(printed[1]).to_equal(
      "Tauracle: train 2 skills, 5s 40c at faction81 (6s without the reputation discount), you have 5s: spell99, spell5232."
        .. " Next two levels: 1 skill, 7s 20c at faction81."
    )
  end)

  it("uses the level PLAYER_LEVEL_UP passes, while UnitLevel still reads the old one", function()
    reset()
    level = 9
    T:Notify(10)
    expect(printed[1]).to_equal("Tauracle: train 2 skills, 6s: spell99, spell5232. Next two levels: 1 skill, 8s.")
    expect(lastEntry("trainer").subject).to_equal("level:10")
  end)

  it("names the quest that teaches a spell, and a profession rank-up", function()
    reset()
    known[5487] = nil
    ns.TrainerData = {
      questSpells = { DRUID = { [5487] = questRow(10, 6002) } },
      ranks = { [182] = { { spell = 2368, skill = 50, rank = "Journeyman", source = "trainer", cost = 500 } } },
    }
    skills[182] = 60
    T:Notify()
    expect(printed[2]).to_equal("Tauracle: quest #6002 in map1456 teaches spell5487, which opens spell99.")
    expect(printed[3]).to_equal("Tauracle: train Journeyman spell2368 (skill 50), 5s.")
    known[5487] = true
  end)

  it("names in /taur train, not in the chat notice, the due spells RestedXP's curated list leaves out", function()
    reset()
    curatedDruid[5232] = nil
    T:Notify()
    expect(printed[1]).to_equal("Tauracle: train 2 skills, 6s: spell99, spell5232. Next two levels: 1 skill, 8s.")
    expect(T:Report()[2]).to_equal("Tauracle: train spell5232 (level 10, 3s), not on RestedXP's list")
  end)

  it("says nothing when nothing is trainable", function()
    reset()
    known[99], known[5232] = true, true
    T:Notify()
    expect(#printed).to_equal(0)
    known[99], known[5232] = nil, nil
  end)

  it("groups the Training tab by due now, the next two levels and how each spell is learned", function()
    reset()
    local sections = T:Sections()
    expect(sections[1].title).to_equal("Due now")
    expect(sections[1].lines[3]).to_equal("Tauracle: total 2 skills, 6s.")
    expect(sections[2]).to_equal({ title = "Next two levels", lines = { "Tauracle: Level 12, 1 skill, 8s: spell5229" } })
  end)

  it("answers /taur train with every spell, its cost and the total, and records it each time", function()
    reset()
    local lines = T:Report()
    expect(lines[1]).to_equal("Tauracle: train spell99 (level 10, 3s)")
    expect(lines[3]).to_equal("Tauracle: total 2 skills, 6s.")
    expect(lines[4]).to_equal("Tauracle: Level 12, 1 skill, 8s: spell5229")
    expect(#printed).to_equal(0)
    local count = #TauracleJournal.entries
    T:Report()
    expect(#TauracleJournal.entries).to_equal(count + 1)
    expect(lastEntry("trainer").data.upcomingTotal).to_equal(800)
  end)
end)

describe("Trainer window summary", function()
  local services = {
    { name = "Rejuvenation", rank = "Rank 3", kind = "available", cost = 300, spellId = 1430 },
    { name = "Moonfire", rank = "Rank 2", kind = "available", cost = 300, spellId = 8924 },
    { name = "Wrath", rank = "Rank 1", kind = "used", cost = 0, spellId = 5176 },
    { name = "Maul", rank = "Rank 2", kind = "unavailable", cost = 600, spellId = 6808 },
  }

  it("counts what is left to train there and its cost, and names the ignored spells", function()
    reset()
    expect(ns.TrainerOverlay.Text(services, T, 100000)).to_equal(
      "Tauracle: 2 to train here, 6s. RestedXP skips: Rejuvenation (Rank 3)"
    )
    T:SetIgnored("Moonfire", true)
    expect(ns.TrainerOverlay.Text(services, T, 200)).to_equal(
      "Tauracle: 1 to train here, 3s (you have 2s). RestedXP skips: Rejuvenation (Rank 3). Ignored: Moonfire (Rank 2)"
    )
  end)

  it(
    "does not call a spell the plan casts skipped, by its Forever id or another rank, here or in /taur train",
    function()
      reset()
      ns.TrainerSpells.DRUID[10][#ns.TrainerSpells.DRUID[10] + 1] = { id = 1328618, cost = 300 }
      ns.TrainerData = { overridden = { DRUID = { { 22827, 1328618 } } } }
      ns.Plan:Use({ sourcePriority = {}, macros = { { body = "/cast {22827}" } } })
      local bite =
        { { name = "Ferocious Bite", rank = "Rank 1", kind = "available", cost = 300, spellId = 1328618 }, services[1] }
      expect(ns.TrainerOverlay.Text(bite, T, 100000)).to_equal(
        "Tauracle: 2 to train here, 6s. RestedXP skips: Rejuvenation (Rank 3)"
      )
      local found
      for _, line in ipairs(T:Report()) do
        if string.find(line, "spell1328618", 1, true) then found = line end
      end
      expect(found).to_equal("Tauracle: train spell1328618 (level 10, 3s)")
      ns.Plan:Use(nil)
      table.remove(ns.TrainerSpells.DRUID[10])
    end
  )

  it("has nothing to say when nothing there is available", function()
    reset()
    expect(ns.TrainerOverlay.Text({ services[3], services[4] }, T, 100000)).to_equal(nil)
  end)
end)

describe("Training tab spell list", function()
  api.SpellIcon = function(id) return 100000 + id end
  api.SpellSubtext = function(id) return ({ [5232] = "Rank 2", [768] = "Shapeshift" })[id] end

  local function listIds(group)
    local out = {}
    for i, r in ipairs(group.rows) do
      out[i] = r.spellId
    end
    return out
  end

  local function group(list, id)
    for _, g in ipairs(list.groups) do
      if g.id == id then return g end
    end
  end

  it(
    "sorts every trainer spell not known into Available Now, Coming Soon (two levels) and Not Yet Available",
    function()
      reset()
      ns.TrainerSpells.DRUID[20] = { { id = 1062, cost = 1500 } }
      local list = T:List()
      local titles = {}
      for i, g in ipairs(list.groups) do
        titles[i] = g.title
      end
      expect(titles).to_equal({ "Available Now", "Coming Soon", "Not Yet Available" })
      expect(listIds(group(list, "now"))).to_equal({ 5232, 99 })
      expect(listIds(group(list, "soon"))).to_equal({ 5229 })
      expect(listIds(group(list, "later"))).to_equal({ 6807, 1062, 3029 })
      local swipe = group(list, "now").rows[1]
      expect({ swipe.name, swipe.subtext, swipe.icon, swipe.level, swipe.cost, swipe.price }).to_equal({
        "spell5232",
        "Rank 2",
        105232,
        10,
        300,
        "3s",
      })
      expect(list.total).to_equal("2 skills, 6s \194\183 your gold 10g")
      expect(#T:Extras()).to_equal(0)
      expect(#T:Sections()).to_equal(2)
      ns.TrainerSpells.DRUID[20] = nil
    end
  )

  it("labels the total's parts, the discounted price only where a trainer's faction gives one", function()
    reset()
    money, standing[81] = 500, 6
    expect(T:List().total).to_equal(
      "2 skills, 5s 40c at faction81 (6s without the reputation discount) \194\183 your gold 5s"
    )
  end)

  it(
    "says why a spell is not yet available, and marks what RestedXP's list leaves out and what the plan needs",
    function()
      reset()
      curatedDruid[5232] = nil
      ns.TrainerData = { overridden = { DRUID = { { 99, 9490 } } } }
      ns.Plan:Use({ sourcePriority = {}, macros = { { body = "/cast {9490}" } } })
      local list = T:List()
      local now, later = group(list, "now").rows, group(list, "later").rows
      expect(now[2].notes).to_equal({ "key for your plan" })
      expect(now[1].notes).to_equal({ "not on RestedXP's list" })
      expect(later[1].notes).to_equal({ "needs spell768" })
      expect(later[2].notes).to_equal({ "needs the talent spell16942" })
      ns.Plan:Use(nil)
    end
  )

  it(
    "marks a quest-taught spell with where its quest starts, at its level, until it is known or the quest is done",
    function()
      reset()
      ns.TrainerData = {
        questSpells = {
          DRUID = {
            [768] = questRow(10, 98362),
            [1066] = questRow(16, 31),
            [5487] = questRow(10, 6002),
          },
        },
      }
      nameCatForm()
      local list = T:List()
      local cat = group(list, "now").rows[1]
      expect({ cat.spellId, cat.quest, cat.where, cat.uiMapId, cat.subtext, cat.cost }).to_equal({
        768,
        true,
        "map1456",
        1456,
        "Shapeshift",
        nil,
      })
      expect(cat.notes).to_equal({ "key for your plan", "quest #98362" })
      expect(listIds(group(list, "now"))).to_equal({ 768, 5232, 99 })
      expect(group(list, "later").rows[2].spellId).to_equal(1066)
      done[98362] = true
      expect(listIds(group(T:List(), "now"))).to_equal({ 5232, 99 })
    end
  )

  it(
    "keeps the spells whose name holds the search text, any case and taken literally, and drops ignored spells",
    function()
      reset()
      expect(listIds(T:List(nil, "SPELL99").groups[1])).to_equal({ 99 })
      expect(T:List(nil, "SPELL99").filter).to_equal("SPELL99")
      expect(#T:List(nil, "(").groups).to_equal(0)
      expect(#T:List(nil, "spell5").groups).to_equal(2)
      T:SetIgnored("spell5232", true)
      expect(listIds(T:List().groups[1])).to_equal({ 99 })
      T:SetIgnored("spell5232", false)
    end
  )
end)

describe("One training cost on every surface", function()
  local factions = {
    factions = { [81] = { city = true }, [68] = { city = true }, [530] = { city = false } },
    roles = { DRUID = { Horde = { 81 } }, PRIEST = { Horde = { 68 } }, HUNTER = { Horde = { 530 } } },
  }
  local data = { factions = factions, petAbilities = { [4187] = true } }
  local function totalLine()
    for _, line in ipairs(T:Report()) do
      if string.find(line, "Tauracle: total ", 1, true) == 1 then return line end
    end
  end
  local cases = {
    {
      "DRUID",
      6,
      10,
      81,
      "2 skills, 5s 40c at faction81",
      " (6s without the reputation discount)",
      "spell99, spell5232",
      " Next two levels: 1 skill, 7s 20c at faction81.",
    },
    {
      "PRIEST",
      5,
      18,
      68,
      "2 skills, 27s at faction68",
      " (30s without the reputation discount)",
      "spell527, spell9035",
      "",
    },
    {
      "HUNTER",
      2,
      10,
      530,
      "1 skill, 2s 70c with your faction530 reputation",
      " (3s without the reputation discount)",
      "spell1130",
      "",
    },
  }
  for _, c in ipairs(cases) do
    it(string.format("states a %s's due spells at one discounted price, with the full price named", c[1]), function()
      reset()
      class, race, level, standing[c[4]] = c[1], c[2], c[3], 6
      ns.TrainerData = data
      T:Notify()
      expect(printed[1]).to_equal("Tauracle: train " .. c[5] .. c[6] .. ": " .. c[7] .. "." .. c[8])
      expect(totalLine()).to_equal("Tauracle: total " .. c[5] .. c[6] .. ".")
      expect(T:List().total).to_equal(c[5] .. c[6] .. " \194\183 your gold 10g")
      expect(T:Priorities().allCost).to_equal(c[5])
    end)
  end

  it("states the price without any discount when the player has none", function()
    reset()
    class, race, level = "PRIEST", 5, 18
    ns.TrainerData = data
    expect(T:Priorities().allCost).to_equal("2 skills, 30s")
  end)
end)
