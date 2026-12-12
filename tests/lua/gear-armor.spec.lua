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
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Gear/Options.lua
-- loads: addon/Tauracle/Sources/Pawn/Adapter.lua
-- loads: addon/Tauracle/Sources/RestedXP/Weights.lua
-- loads: addon/Tauracle/Features/Gear/ItemReader.lua
-- loads: addon/Tauracle/Features/Gear/Service.lua
-- json: data/research/best-armor.json __bestArmor

-- Which armor type each class counts as its best at a level (Gear's wrongArmor), for all nine classes on both sides
-- of level 40. Every plan allows every armor type, so only the best-armor rule can rule a chest out.
local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New())
local api = ns.ClientApi
api.Now = function() return 1 end
api.PlayerName = function() return "Turok" end
api.InCombat = function() return false end

-- The compiled table tools/plan.mjs writes: class -> armor subclass id -> the level it becomes best.
local SUBCLASS = { Cloth = 1, Leather = 2, Mail = 3, Plate = 4 }
local best = {}
for class, c in pairs(__bestArmor.classes) do
  best[class] = {}
  for name, from in pairs(c.from) do best[class][SUBCLASS[name]] = from end
end

local CLASS_ID = { WARRIOR = 1, PALADIN = 2, HUNTER = 3, ROGUE = 4, PRIEST = 5, SHAMAN = 7, MAGE = 8, WARLOCK = 9, DRUID = 11 }
local CLASS = {}
local plans, defaults, scales = {}, {}, {}
for class, id in pairs(CLASS_ID) do
  CLASS[id] = class
  plans[id] = { [1] = { scale = { class = id, spec = 1, name = class }, usable = { armor = { 0, 1, 2, 3, 4, 6 }, weapons = {} },
    sourcePriority = { ItemValue = { Score = { "Pawn" } } } } }
  defaults[id] = 1
  scales[id] = { [1] = { Stamina = 1 } }
end
ns.PawnScales = scales
ns.GeneratedPlan = { defaults = defaults, plans = plans, bestArmor = best }
local classId, level = 1, 1
api.PlayerClassId = function() return classId end
api.PlayerClass = function() return CLASS[classId] end
api.PlayerLevel = function() return level end

-- Item id = armor subclass id: a chest of that type.
local NAMES = { "Cloth", "Leather", "Mail", "Plate" }
local function link(id) return "item:" .. id .. ":::::" end
local function sub(l) return tonumber(l:match("item:(%d+)")) end
api.ItemInfo = function(l) return { itemId = sub(l), equipLoc = "INVTYPE_CHEST", classId = 4, subclassId = sub(l) } end
api.ItemLoaded = function() return true end
api.ItemStats = function() return { ITEM_MOD_STAMINA_SHORT = 5 } end
api.ItemTooltipLines = function() return {} end
api.ItemTextFormats = function() return {} end
api.ItemName = function(l) return NAMES[sub(l)] end
api.ItemMinLevel = function() return 0 end
api.ItemSellPrice = function() return 0 end
api.EquippedLink = function() return nil end

TauracleJournal, TauracleCharacter = nil, nil
ns.Journal:Init()
ns.RXPStatWeights = {}
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.Pawn)
registry:Register(ns.SourceAdapters.RestedXPWeights)
registry:Load()
ns.Sources = registry
local G = Tauracle.Gear

-- class -> the armor types that are its best at levels 1 and 39, and at 40 and 60.
local CASES = {
  WARRIOR = { before = { "Cloth", "Leather", "Mail" }, after = { "Cloth", "Leather", "Mail", "Plate" } },
  PALADIN = { before = { "Cloth", "Leather", "Mail" }, after = { "Cloth", "Leather", "Mail", "Plate" } },
  HUNTER = { before = { "Cloth", "Leather" }, after = { "Cloth", "Leather", "Mail" } },
  SHAMAN = { before = { "Cloth", "Leather" }, after = { "Cloth", "Leather", "Mail" } },
  ROGUE = { before = { "Cloth", "Leather" }, after = { "Cloth", "Leather" } },
  DRUID = { before = { "Cloth", "Leather" }, after = { "Cloth", "Leather" } },
  MAGE = { before = { "Cloth" }, after = { "Cloth" } },
  PRIEST = { before = { "Cloth" }, after = { "Cloth" } },
  WARLOCK = { before = { "Cloth" }, after = { "Cloth" } },
}

describe("Gear service, each class's best armor by level", function()
  local count = 0
  for _ in pairs(CASES) do count = count + 1 end
  it("covers all nine classes", function() expect(count).to_equal(9) end)

  for _, class in ipairs({ "WARRIOR", "PALADIN", "HUNTER", "SHAMAN", "ROGUE", "DRUID", "MAGE", "PRIEST", "WARLOCK" }) do
    for _, lvl in ipairs({ 1, 39, 40, 60 }) do
      local wants = lvl < 40 and CASES[class].before or CASES[class].after
      local ok = {}
      for _, name in ipairs(wants) do ok[name] = true end
      local later = {}
      for _, name in ipairs(CASES[class].after) do if not ok[name] then later[name] = 40 end end
      for id, name in ipairs(NAMES) do
        it(string.format("%s at level %d: %s %s", class, lvl, name, ok[name] and "is a best type" or "is wrong armor"), function()
          classId, level = CLASS_ID[class], lvl
          ns.ItemReader.Reset()
          local v = G:EvaluateItem(link(id))
          expect(v.usable).to_equal(true)
          expect(v.score).to_equal(5)
          if ok[name] then expect(v.wrongArmor).to_be_nil() else expect(v.wrongArmor).to_equal(true) end
          expect(v.fromLevel).to_equal(later[name])
        end)
      end
    end
  end
end)
