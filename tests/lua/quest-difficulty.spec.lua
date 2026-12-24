-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Features/Quests/Rules.lua
-- loads: tests/lua/support/Globals.lua

-- D45: gray is the game's own per-quest difficulty (C_PlayerInfo.GetContentDifficultyQuestForPlayer, read only when
-- HaveQuestData, as installed Questie's QuestieCompat.GetQuestDifficulty reads it), else the level rule (quest level
-- below player level minus the green range).
local ns = __addon_ns
local api = ns.ClientApi
local Rules = ns.QuestRules

ns.TestGlobals.C_QuestLog = {}
local cached, difficulty = {}, {}
local function install()
  ns.TestGlobals.Enum =
    { RelativeContentDifficulty = { Trivial = 40, Easy = 41, Fair = 42, Difficult = 43, Impossible = 44 } }
  ns.TestGlobals.HaveQuestData = function(id) return cached[id] == true end
  ns.TestGlobals.C_PlayerInfo = { GetContentDifficultyQuestForPlayer = function(id) return difficulty[id] end }
end
install()

describe("ClientApi.QuestDifficulty", function()
  it("names the game's difficulty for a quest whose data is loaded", function()
    cached[6442], difficulty[6442] = true, 40
    cached[6563], difficulty[6563] = true, 42
    expect({ api.QuestDifficulty(6442), api.QuestDifficulty(6563) }).to_equal({ "trivial", "fair" })
  end)

  it(
    "is nil before the game has the quest's data, for a value it does not name, or on a client without the call",
    function()
      cached[1062], difficulty[1062] = false, 40
      cached[899], difficulty[899] = true, 99
      expect({ api.QuestDifficulty(1062), api.QuestDifficulty(899) }).to_equal({})
      ns.TestGlobals.C_PlayerInfo = nil
      expect(api.QuestDifficulty(6442)).to_be_nil()
      install()
      ns.TestGlobals.Enum = nil
      expect(api.QuestDifficulty(6442)).to_be_nil()
      install()
      ns.TestGlobals.HaveQuestData = nil
      expect(api.QuestDifficulty(6442)).to_be_nil()
      install()
    end
  )
end)

describe("Rules.IsGray", function()
  it("follows the game's difficulty over the level rule", function()
    cached[6442], difficulty[6442] = true, 40
    expect(Rules.IsGray(6442, 21, 25, 5)).to_equal(true)
    cached[6563], difficulty[6563] = true, 42
    expect(Rules.IsGray(6563, 16, 27, 5)).to_equal(false)
  end)

  it("uses the level rule when the game gives no difficulty", function()
    cached[30] = false
    expect({
      Rules.IsGray(30, 16, 27, 5),
      Rules.IsGray(30, 22, 27, 5),
      Rules.IsGray(30, 21, 27, 5),
      Rules.IsGray(nil, 16, 27, 5),
    }).to_equal({ true, false, true, true })
    expect({ Rules.IsGray(30, nil, 27, 5), Rules.IsGray(30, 0, 27, 5) }).to_equal({ false, false })
  end)

  it("reads the game's green range when none is given, else 5", function()
    cached[30] = false
    api.QuestGreenRange = function() return 7 end
    expect({ Rules.IsGray(30, 21, 27), Rules.IsGray(30, 19, 27) }).to_equal({ false, true })
    api.QuestGreenRange = function() return nil end
    expect({ Rules.IsGray(30, 22, 27), Rules.IsGray(30, 21, 27) }).to_equal({ false, true })
  end)
end)

describe("Triage reads the game's difficulty", function()
  local who = { level = 27, greenRange = 5, needed = 30000 }
  local function q(fields)
    local t = {
      id = 6442,
      name = "Naga at the Zoram Strand",
      level = 25,
      xp = 2000,
      onRoute = false,
      followers = {},
      reward = { value = 0 },
    }
    for k, v in pairs(fields) do
      t[k] = v
    end
    return t
  end

  it("abandons a quest off the route the game calls trivial, though its level is not gray", function()
    cached[6442], difficulty[6442] = true, 40
    expect({ Rules.Triage(q({}), who) }).to_equal({ "abandon", "grey, 2000 xp, off the route" })
  end)

  it("keeps the same quest when the game calls it easy", function()
    cached[6442], difficulty[6442] = true, 41
    expect({ Rules.Triage(q({}), who) }).to_equal({ "keep", "worth 2000 xp" })
  end)
end)
