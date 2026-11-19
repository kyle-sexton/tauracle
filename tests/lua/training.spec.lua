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
-- loads: addon/Tauracle/Sources/WhatsTraining/Adapter.lua
-- loads: addon/Tauracle/Features/Training/Service.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
api.Now = function() return 1 end
api.PlayerClass = function() return "DRUID" end
api.PlayerFaction = function() return "Horde" end
local level = 10
api.PlayerLevel = function() return level end
local known = { [1126] = true, [8921] = true, [774] = true, [5487] = true }
api.KnownSpell = function(id) return known[id] == true end
api.SpellName = function(id) return "spell" .. id end
local printed = {}
api.Print = function(text) printed[#printed + 1] = text end

ns.TrainerSpells = { DRUID = {
  [1] = { { id = 1126, cost = 10 } },
  [4] = { { id = 8921, cost = 100 }, { id = 774, cost = 100 } },
  [10] = { { id = 99, cost = 300, requiredIds = { 5487 } }, { id = 5232, cost = 300, requiredIds = { 1126 } },
           { id = 6807, cost = 300, requiredIds = { 768 } }, { id = 9001, cost = 300, faction = "Alliance" } },
  [12] = { { id = 5229, cost = 800 } },
  [24] = { { id = 3029, cost = 4500, requiredIds = { 16942 }, requiredTalentId = 16942 } },
} }

TauracleJournal = nil
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.WhatsTraining)
registry:Load()
ns.Sources = registry

local function ids(list)
  local out = {}
  for i, s in ipairs(list) do out[i] = s.spellId end
  table.sort(out)
  return out
end

describe("Training service", function()
  it("lists a level 10 Druid's trainable spells from the snapshot, skipping known ones", function()
    expect(ids(Tauracle.Training:Due())).to_equal({ 99, 5232 })
  end)

  it("skips a spell whose required spell is not known", function()
    for _, s in ipairs(Tauracle.Training:Due()) do expect(s.spellId == 6807).to_equal(false) end
  end)

  it("skips the other faction's spells and spells above the player's level", function()
    local due = ids(Tauracle.Training:Due())
    for _, id in ipairs(due) do expect(id == 9001 or id == 5229).to_equal(false) end
  end)

  it("skips a talent-granted rank until the talent is learned", function()
    level, known[16942] = 24, nil
    for _, s in ipairs(Tauracle.Training:Due()) do expect(s.spellId == 3029).to_equal(false) end
    known[16942] = true
    local found = false
    for _, s in ipairs(Tauracle.Training:Due()) do if s.spellId == 3029 then found = true end end
    expect(found).to_equal(true)
    level, known[16942] = 10, nil
  end)

  it("tells the player once what to train and records it", function()
    printed = {}
    Tauracle.Training:Notify()
    Tauracle.Training:Notify()
    expect(#printed).to_equal(1)
    expect(printed[1]).to_equal("Tauracle: 2 new skills at your trainer: spell99, spell5232")
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.kind).to_equal("training-due")
    expect(last.data.count).to_equal(2)
  end)

  it("says nothing when nothing is trainable", function()
    printed = {}
    known[99], known[5232] = true, true
    Tauracle.Training:Notify()
    expect(#printed).to_equal(0)
    known[99], known[5232] = nil, nil
  end)
end)
