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

-- Finding 8 (Gathering the Cure): a quest-taught class spell is not suggested when the player knows it, or knows a spell
-- that supersedes it. The supersede pairs reach Training as rank groups (tools/vendor.mjs folds data/spell-supersede.json
-- into WhatsTraining's overridden groups): 8946 Cure Poison -> 2893 Abolish Poison is the db2 row; 101-104 are made up
-- for the chains.
local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
api.Now = function() return 1 end
api.InCombat = function() return false end
api.PlayerClass = function() return "DRUID" end
api.PlayerFaction = function() return "Horde" end
api.PlayerRaceId = function() return 6 end
api.PlayerLevel = function() return 30 end
api.Money = function() return 0 end
local book = {}
api.KnownSpell = function(id) return book[id] == true end
api.SpellInBook = function() return false end
api.PetSpellInBook = function() return false end
api.SpellName = function(id) return "spell" .. id end
api.MapName = function(uiMapId) return "map" .. uiMapId end
api.IsQuestCompleted = function() return false end
ns.TrainerSpells = { DRUID = {} }
TauracleData = { zones = {} }
local function quest(level, q) return { { races = { 6 }, level = level, area = 1, quests = { q } } } end
ns.TrainerData = {
  overridden = { DRUID = { { 8946, 2893 }, { 101, 102 }, { 102, 103 }, { 103, 1031 }, { 104, 102 }, { 104, 105 } } },
  questSpells = { DRUID = { [8946] = quest(14, 6128), [101] = quest(10, 9101), [104] = quest(10, 9104) } },
}
TauracleJournal = nil
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.WhatsTraining)
registry:Load()
ns.Sources = registry
local T = Tauracle.Training

local function taught()
  local out = {}
  for _, q in ipairs(T:QuestTaught()) do
    out[#out + 1] = q.spellId
  end
  table.sort(out)
  return out
end

local function skips()
  local out = {}
  for _, e in ipairs(TauracleJournal.entries) do
    if e.kind == "trainer-skip" then out[#out + 1] = e.data end
  end
  return out
end

local function reset(known)
  book = known
  TauracleJournal = nil
  ns.Journal:Init()
end

describe("Training: quest-taught spells the player has a better one for", function()
  it("suggests a quest spell the player knows neither it nor anything better than", function()
    reset({})
    expect(taught()).to_equal({ 101, 104, 8946 })
    expect(skips()).to_equal({})
  end)

  it("leaves out a quest spell the player knows, with no superseded line", function()
    reset({ [8946] = true })
    expect(taught()).to_equal({ 101, 104 })
    expect(skips()).to_equal({})
  end)

  it("leaves out Gathering the Cure's Cure Poison once Abolish Poison is known, and journals it superseded", function()
    reset({ [2893] = true })
    expect(taught()).to_equal({ 101, 104 })
    expect(skips()).to_equal({ { why = "superseded", spells = "8946>2893" } })
    T:QuestTaught()
    expect(#skips()).to_equal(1)
  end)

  it("follows a chain of supersedes and ranks: 101 -> 102 -> 103, and 103's next rank 1031", function()
    reset({ [103] = true })
    expect(taught()).to_equal({ 8946 })
    expect(skips()).to_equal({ { why = "superseded", spells = "101>103; 104>103" } })
    reset({ [1031] = true })
    expect(taught()).to_equal({ 8946 })
  end)

  it("counts every group a spell is in: 104 is superseded by 102 and by 105", function()
    reset({ [105] = true })
    expect(taught()).to_equal({ 101, 8946 })
    expect(skips()).to_equal({ { why = "superseded", spells = "104>105" } })
  end)
end)
