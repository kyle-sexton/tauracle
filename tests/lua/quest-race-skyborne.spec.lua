-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Features/Quests/Rules.lua
-- loads: addon/Tauracle/Features/Quests/Service.lua
-- loads: tests/lua/support/Globals.lua

local ns = __addon_ns
local api = ns.ClientApi
local race = 96

ns.TestGlobals.bit = {
  band = function(a, b)
    a, b = a % 4294967296, b % 4294967296
    local out, place = 0, 1
    while a > 0 and b > 0 do
      if a % 2 == 1 and b % 2 == 1 then out = out + place end
      a, b, place = math.floor(a / 2), math.floor(b / 2), place * 2
    end
    return out
  end,
}

api.PlayerRaceId = function() return race end
api.PlayerClassId = function() return 11 end
api.PlayerLevel = function() return 20 end
api.PlayerFaction = function() return "Horde" end
api.IsQuestCompleted = function() return false end
api.IsQuestInLog = function() return false end

local Quests = ns.Facade.Quests
local SKYBORNE_HORDE, SKYBORNE_ALLIANCE, ORC = 2 ^ 33, 2 ^ 32, 2

local function why(races)
  for _, row in ipairs(ns.QuestRules.Why({ id = 1, races = races, level = 20, requiredLevel = 1 }, {}, Quests:Player())) do
    if row[1] == "race" then return row[2] end
  end
end

describe("Race masks for Forever's Skyborne bits 32 and 33", function()
  it("a Skyborne Horde player may take a Skyborne Horde quest and not a Skyborne Alliance one", function()
    race = 96
    expect({ why(SKYBORNE_HORDE + ORC) or "allowed", why(SKYBORNE_ALLIANCE + ORC) }).to_equal({
      "allowed",
      "not for your race",
    })
  end)
  it("an Orc keeps bit 2 and may not take a Skyborne-only quest", function()
    race = 2
    expect({ why(SKYBORNE_HORDE + ORC) or "allowed", why(SKYBORNE_HORDE) }).to_equal({ "allowed", "not for your race" })
  end)
  it(
    "a mask under bit 32 still tests through bit.band",
    function() expect({ api.HasBit(44, 4), api.HasBit(44, 2) }).to_equal({ true, false }) end
  )
end)
