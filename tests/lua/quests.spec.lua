-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Automation.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Features/Quests/Rules.lua
-- loads: addon/Tauracle/Features/Quests/Service.lua

local ns = __addon_ns
local api = ns.ClientApi
api.PlayerLevel = function() return 5 end
api.PlayerFaction = function() return "Alliance" end
api.SkillRank = function() return nil end
local completed, inLog = { [10] = true }, { [11] = true }
api.Now = function() return 1 end
api.PlayerRaceId = function() return 4 end   -- night elf: race bit 8
api.PlayerClassId = function() return 11 end -- druid: class bit 1024
api.IsQuestCompleted = function(id) return completed[id] == true end
api.IsQuestInLog = function(id) return inLog[id] == true end
api.HasBit = function(mask, bitValue) return math.floor(mask / bitValue) % 2 == 1 end

TauracleJournal = nil
ns.Journal:Init()

local function quest(id, fields)
  local q = { id = id, name = "Quest " .. id, level = 5, requiredLevel = 1, starts = { { uiMapId = 1438, x = 0.5, y = 0.5 } } }
  for k, v in pairs(fields or {}) do q[k] = v end
  return q
end

local catalog = {
  quest(1), quest(2, { level = 60 }), quest(10), quest(11),
  quest(12, { races = 1 }),             -- human only
  quest(13, { classes = 1024 }),        -- druid only
  quest(14, { preQuestSingle = { 99, 10 } }), quest(15, { preQuestSingle = { 98 } }),
  quest(16, { preQuestGroup = { 10, 98 } }),
}

local registry = ns.SourceRegistry.New()
registry:Register({ id = "Snapshot", trust = "verified", probe = function() return true end,
  provides = { QuestSource = { QuestsOn = function(_, map) return map == 1438 and catalog or nil end } } })
registry:Load()
ns.Sources = registry

local function ids(list)
  local out = {}
  for i, sourced in ipairs(list) do out[i] = sourced.value.id end
  return out
end

describe("Quests service", function()
  it("lists every available quest on the map, low and high level alike", function()
    expect(ids(Tauracle.Quests:AvailableOn(1438))).to_equal({ 1, 2, 13, 14 })
  end)

  it("tags each quest with the source and trust it came from", function()
    local first = Tauracle.Quests:AvailableOn(1438)[1]
    expect(first.provenance).to_equal({ sourceId = "Snapshot", trust = "verified", field = "QuestsOn" })
  end)

  it("returns an empty list for a map no source knows", function()
    expect(#Tauracle.Quests:AvailableOn(9999)).to_equal(0)
  end)
end)
