-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Features/Quests/Rules.lua

local Rules = __addon_ns.QuestRules

describe("Why a quest is not shown, naming no data source", function()
  it("says a quest left out of Forever is not in Forever, without naming who lists it", function()
    local who = {
      level = 12,
      blacklist = { [700] = true },
      done = function() return false end,
      inLog = function() return false end,
    }
    expect(Rules.Why({ id = 700, name = "Gone", level = 12 }, {}, who)[1]).to_equal({
      "blacklist",
      "listed as not in Forever",
    })
  end)
end)
