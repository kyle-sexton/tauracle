-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Leveling/Tracker.lua
-- loads: tests/lua/support/Globals.lua

local ns = __addon_ns
local api = ns.ClientApi
local T = ns.LevelingTracker
local now, game = 1000, { level = 10, xp = 100, max = 1000 }
api.Now = function() return now end
api.InCombat = function() return false end
api.After = function(_, fn) fn() end
api.PlayerLevel = function() return game.level end
api.PlayerXP = function() return game.xp, game.max end
ns.Settings:Use(ns.SettingsAdapters.Memory.New())
TauracleCharacter = {}
TauracleJournal = nil
ns.Journal:Init()

describe("The leveling tracker's numbers", function()
  local data = T.New()

  it("splits each gain into quest, kill and other experience by the credit that came with it", function()
    expect(T.Gain(data, 10, 100, 1000)).to_equal({})
    T.Credit(data, "quest", 300)
    T.Gain(data, 10, 400, 1000)
    T.Credit(data, "kill", 45)
    T.Gain(data, 10, 445, 1000)
    T.Gain(data, 10, 500, 1000)
    expect({ data.levels[10].quest, data.levels[10].kill, data.levels[10].other }).to_equal({ 300, 45, 55 })
  end)

  it(
    "closes a level crossed by a quest's experience, giving the old level the rest it needed and the new one what is past it",
    function()
      T.Tick(data, 10, 600)
      T.Tick(data, 10, 125)
      T.Death(data, 10)
      T.Credit(data, "quest", 1000)
      expect(T.Gain(data, 11, 500, 1200)).to_equal({
        { level = 10, reached = 11, seconds = 725, deaths = 1, quest = 800, kill = 45, other = 55 },
      })
      expect(data.levels[11]).to_equal({ seconds = 0, deaths = 0, quest = 500, kill = 0, other = 0 })
    end
  )

  it("drops credit a gain did not use, so a later gain is not counted as a kill", function()
    T.Credit(data, "kill", 50)
    T.Gain(data, 11, 520, 1200)
    T.Gain(data, 11, 530, 1200)
    expect({ data.levels[11].kill, data.levels[11].other }).to_equal({ 20, 10 })
  end)

  it("reads as the level so far, then the levels before it, newest first", function()
    expect(T.Lines(data, 11)).to_equal({
      "Level 11 so far: 0s, 0 deaths; experience from quests 500, kills 20, other 10",
      "Level 10: 12m, 1 death; experience from quests 800, kills 45, other 55",
    })
    expect({ T.Duration(45), T.Duration(725), T.Duration(3725) }).to_equal({ "45s", "12m", "1h 02m" })
  end)

  it("reads the experience a kill line gives", function()
    expect(T.KillXp("Kobold Vermin dies, you gain 90 experience. (+45 exp Rested bonus)")).to_equal(90)
    expect(T.KillXp("You feel rested.")).to_be_nil()
  end)

  it("counts a kill's group bonus with the kill, not as other experience", function()
    expect(T.KillXp("Kobold Vermin dies, you gain 45 experience. (+9 group bonus)")).to_equal(54)
    expect(T.KillXp("Kobold Vermin dies, you gain 45 experience. (+9 exp Group bonus)")).to_equal(54)
    expect(T.KillXp("Kobold Vermin dies, you gain 90 experience. (+45 exp Rested bonus, +9 exp group bonus)")).to_equal(
      99
    )
  end)

  it("reads a kill line's mob, experience, rested and group bonus for the journal", function()
    expect(T.Kill("Kobold Vermin dies, you gain 90 experience. (+45 exp Rested bonus, +9 exp group bonus)")).to_equal({
      mob = "Kobold Vermin",
      xp = 90,
      rested = 45,
      group = 9,
    })
    expect(T.Kill("Kobold Vermin dies, you gain 45 experience.")).to_equal({
      mob = "Kobold Vermin",
      xp = 45,
      rested = 0,
      group = 0,
    })
    expect(T.Kill("You gain 45 experience.")).to_be_nil()
  end)

  it(
    "says a level with no experience yet has none, instead of three zeros",
    function()
      expect(T.Lines({ levels = {} }, 12)).to_equal({ "Level 12 so far: 0s, 0 deaths; no experience yet this level" })
    end
  )
end)

describe("The leveling tracker in play", function()
  local extend
  ns.Facade:Register("Window", { Extend = function(_, tab, fn) extend = { tab = tab, fn = fn } end })
  ns.Events:Dispatch("PLAYER_LOGIN")

  it(
    "counts the time logged in, the deaths and each source, and journals one level-up entry when the level ends",
    function()
      ns.Events:Dispatch("PLAYER_ENTERING_WORLD", true, false)
      now = 1300
      ns.Events:Dispatch("QUEST_TURNED_IN", 747, 875, 0)
      game.xp = 975
      ns.Events:Dispatch("PLAYER_XP_UPDATE", "player")
      ns.Events:Dispatch("PLAYER_DEAD")
      now = 1420
      ns.Events:Dispatch("CHAT_MSG_COMBAT_XP_GAIN", "Bristleback Quilboar dies, you gain 60 experience.")
      game.level, game.xp, game.max = 11, 35, 1200
      ns.Events:Dispatch("PLAYER_LEVEL_UP", 11)
      local entries = {}
      for _, e in ipairs(TauracleJournal.entries) do
        if e.kind == "level-up" then entries[#entries + 1] = e end
      end
      expect(#entries).to_equal(1)
      expect(entries[1].subject).to_equal("level:10")
      expect(entries[1].data).to_equal({
        level = 10,
        reached = 11,
        seconds = 420,
        deaths = 1,
        quest = 875,
        kill = 25,
        other = 0,
      })
      expect(TauracleCharacter.leveling.levels[11]).to_equal({
        seconds = 0,
        deaths = 0,
        quest = 0,
        kill = 35,
        other = 0,
      })
    end
  )

  it("shows the level so far in the Now tab, and nothing with the switch off", function()
    now = 1480
    expect(extend.tab).to_equal("now")
    expect(extend.fn()).to_equal({
      {
        title = "Leveling",
        lines = {
          "Level 11 so far: 1m, 0 deaths; experience from quests 0, kills 35, other 0",
          "Level 10: 7m, 1 death; experience from quests 875, kills 25, other 0",
        },
      },
    })
    ns.TestGlobals.GetXPExhaustion = function() return 39000 end
    expect(extend.fn()[1].lines[2]).to_equal("Rested: the next 39000 experience from kills comes at double rate")
    ns.TestGlobals.GetXPExhaustion = nil
    ns.Settings:Set("levelingTracker", false)
    expect(extend.fn()).to_equal({})
  end)
end)
