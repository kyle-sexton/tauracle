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

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New())
local api = ns.ClientApi
api.Now = function() return 1 end
api.PlayerName = function() return "Turok" end
api.InCombat = function() return false end

local IGNORE = -1000000
ns.PawnScales = {
  [11] = { [2] = { Strength = 2, Agility = 1, Stamina = 0.5, MeleeDps = 4, IsWand = IGNORE }, [3] = { Stamina = 1 } },
  [3] = { [2] = { Agility = 1, MeleeDps = 2, RangedDps = 6 } },
  [1] = { [2] = { Strength = 2, MeleeDps = 4, MeleeMinDamage = 1, MeleeMaxDamage = 1 } },
  [7] = { [1] = { Strength = 1, MeleeDps = 3, IsOffHand = IGNORE } },
  [8] = { [3] = { Intellect = 1 } },
  [4] = { [2] = { Agility = 1, MeleeDps = 6, IsOffHand = IGNORE }, [0] = { Agility = 1, MeleeDps = 1, MeleeSpeed = -20, SpeedBaseline = 2, IsShield = IGNORE } },
}
local ANY_ARMOR, ANY_WEAPON = { 0, 1, 2, 3, 4, 6 }, { 0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 13, 15, 16, 18, 19 }
local function plan(class, spec, name, armor)
  return { scale = { class = class, spec = spec, name = name }, usable = { armor = armor or ANY_ARMOR, weapons = ANY_WEAPON },
    sourcePriority = { ItemValue = { Score = { "Pawn" } } } }
end
ns.GeneratedPlan = { defaults = { [11] = 2, [3] = 2, [1] = 2, [7] = 1, [8] = 3, [4] = 2 }, plans = {
  [11] = { [2] = plan(11, 2, "Feral (Damage)", { 0, 1, 2, 8 }), [3] = plan(11, 3, "Feral (Tank)", { 0, 1, 2 }) },
  [3] = { [2] = plan(3, 2, "Marksmanship") }, [1] = { [2] = plan(1, 2, "Fury") }, [7] = { [1] = plan(7, 1, "Enhancement", { 0, 2, 3, 6 }) },
  [8] = { [3] = plan(8, 3, "Frost", { 0, 1 }) }, [4] = { [2] = plan(4, 2, "Combat", { 0, 1, 2 }) },
} }
-- The best-armor table as tools/plan.mjs compiles it: class -> armor subclass id -> level.
ns.GeneratedPlan.bestArmor = {}
for class, c in pairs(__bestArmor.classes) do
  ns.GeneratedPlan.bestArmor[class] = {}
  for name, from in pairs(c.from) do
    ns.GeneratedPlan.bestArmor[class][({ Cloth = 1, Leather = 2, Mail = 3, Plate = 4 })[name]] = from
  end
end
local CLASS = { [11] = "DRUID", [3] = "HUNTER", [1] = "WARRIOR", [7] = "SHAMAN", [8] = "MAGE", [4] = "ROGUE" }
local classId, level = 11, 30
api.PlayerClassId = function() return classId end
api.PlayerClass = function() return CLASS[classId] end
api.PlayerClassName = function() return (CLASS[classId]:lower():gsub("^%l", string.upper)) end
api.PlayerLevel = function() return level end
local dualWields, skills = true, {}
api.CanDualWield = function() return dualWields end
api.SkillRank = function(line) return skills[line] end
local knows = {}
api.KnowsSpell = function(id) return knows[id] == true end

local A, W = 4, 2
local items = {
  [1] = { name = "Chest", loc = "INVTYPE_CHEST", class = A, sub = 2, stats = { ITEM_MOD_AGILITY_SHORT = 4 } },
  [2] = { name = "Better Chest", loc = "INVTYPE_CHEST", class = A, sub = 2, stats = { ITEM_MOD_STRENGTH_SHORT = 5, ITEM_MOD_STAMINA_SHORT = 3 } },
  [3] = { name = "Mail Chest", loc = "INVTYPE_CHEST", class = A, sub = 3, stats = { ITEM_MOD_STRENGTH_SHORT = 50 } },
  [4] = { name = "Staff", loc = "INVTYPE_2HWEAPON", class = W, sub = 10, stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 10.5 } },
  [5] = { name = "Potion", loc = "", class = 0, sub = 1, stats = {} },
  [6] = { name = "Later Chest", loc = "INVTYPE_CHEST", class = A, sub = 2, stats = { ITEM_MOD_AGILITY_SHORT = 6 }, min = 35 },
  [10] = { name = "Neck", loc = "INVTYPE_NECK", class = A, sub = 0, stats = { ITEM_MOD_AGILITY_SHORT = 100 } },
  [11] = { name = "Neck +0.4%", loc = "INVTYPE_NECK", class = A, sub = 0, stats = { ITEM_MOD_AGILITY_SHORT = 100.4 } },
  [12] = { name = "Neck +0.6%", loc = "INVTYPE_NECK", class = A, sub = 0, stats = { ITEM_MOD_AGILITY_SHORT = 100.6 } },
  [20] = { name = "Ring A", loc = "INVTYPE_FINGER", class = A, sub = 0, stats = { ITEM_MOD_AGILITY_SHORT = 20 } },
  [21] = { name = "Ring B", loc = "INVTYPE_FINGER", class = A, sub = 0, stats = { ITEM_MOD_AGILITY_SHORT = 10 } },
  [22] = { name = "Ring C", loc = "INVTYPE_FINGER", class = A, sub = 0, stats = { ITEM_MOD_AGILITY_SHORT = 15 } },
  [23] = { name = "Ring D", loc = "INVTYPE_FINGER", class = A, sub = 0, stats = { ITEM_MOD_AGILITY_SHORT = 9 } },
  [30] = { name = "Trinket", loc = "INVTYPE_TRINKET", class = A, sub = 0, stats = { ITEM_MOD_AGILITY_SHORT = 50 } },
  [40] = { name = "Unloaded Boots", loc = "INVTYPE_FEET", class = A, sub = 2, stats = { ITEM_MOD_AGILITY_SHORT = 5 }, unloaded = true },
  [41] = { name = "Unloaded Cloak", loc = "INVTYPE_CLOAK", class = A, sub = 1, stats = { ITEM_MOD_AGILITY_SHORT = 1 }, unloaded = true },
  [42] = { name = "Cloak", loc = "INVTYPE_CLOAK", class = A, sub = 1, stats = { ITEM_MOD_AGILITY_SHORT = 5 } },
  [43] = { name = "Cloth Robe", loc = "INVTYPE_ROBE", class = A, sub = 1, stats = { ITEM_MOD_STRENGTH_SHORT = 5 } },
  [45] = { name = "Wand", loc = "INVTYPE_RANGEDRIGHT", class = W, sub = 19, stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 20 } },
  [50] = { name = "Gun", loc = "INVTYPE_RANGEDRIGHT", class = W, sub = 3, stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 7.5 } },
  [51] = { name = "Bow", loc = "INVTYPE_RANGED", class = W, sub = 2, stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 5 } },
  [52] = { name = "Throwing Axe", loc = "INVTYPE_THROWN", class = W, sub = 16, stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 4 } },
  [53] = { name = "Crossbow", loc = "INVTYPE_RANGEDRIGHT", class = W, sub = 18, stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 6 } },
  [55] = { name = "Hunter Mail", loc = "INVTYPE_CHEST", class = A, sub = 3, stats = { ITEM_MOD_AGILITY_SHORT = 9 } },
  [60] = { name = "Greatsword", loc = "INVTYPE_2HWEAPON", class = W, sub = 8, stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 10 } },
  [61] = { name = "Sword", loc = "INVTYPE_WEAPON", class = W, sub = 7, stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 20 } },
  [62] = { name = "Mace", loc = "INVTYPE_WEAPON", class = W, sub = 4, stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 5 } },
  [63] = { name = "Poleaxe", loc = "INVTYPE_2HWEAPON", class = W, sub = 1, stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 30 } },
  [64] = { name = "Ranged Sword", loc = "INVTYPE_WEAPON", class = W, sub = 7, stats = {},
    lines = { { left = "Ranged Sword" }, { left = "10 - 20 Damage", right = "Speed 2.00" } } },
  [65] = { name = "Off-hand Blade", loc = "INVTYPE_WEAPONOFFHAND", class = W, sub = 7, stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 20 } },
  [66] = { name = "Shield", loc = "INVTYPE_SHIELD", class = A, sub = 6, stats = { ITEM_MOD_STRENGTH_SHORT = 1 } },
  [67] = { name = "Slow Sword", loc = "INVTYPE_WEAPON", class = W, sub = 7, stats = {}, lines = { { left = "27 - 33 Damage", right = "Speed 3.00" } } },
  [68] = { name = "Fast Dagger", loc = "INVTYPE_WEAPON", class = W, sub = 15, stats = {}, lines = { { left = "10 - 14 Damage", right = "Speed 1.50" } } },
  [69] = { name = "Left Blade", loc = "INVTYPE_WEAPONOFFHAND", class = W, sub = 7, stats = {}, lines = { { left = "8 - 10 Damage", right = "Speed 1.50" } } },
  [80] = { name = "Hunter Cape", loc = "INVTYPE_CLOAK", class = A, sub = 1, stats = { ITEM_MOD_AGILITY_SHORT = 9 }, lines = { { left = "Classes: Hunter, Rogue" } } },
  [81] = { name = "Green Goggles", loc = "INVTYPE_HEAD", class = A, sub = 1, stats = { ITEM_MOD_AGILITY_SHORT = 9 }, lines = { { left = "Requires Engineering (150)" } } },
  [82] = { name = "Outrider's Ring", loc = "INVTYPE_FINGER", class = A, sub = 0, stats = { ITEM_MOD_AGILITY_SHORT = 9 },
    lines = { { left = "Requires Warsong Outriders - Honored" } } },
  [83] = { name = "Gnomish Charm", loc = "INVTYPE_TRINKET", class = A, sub = 0, stats = {}, lines = { { left = "Requires Engineering (150)" } } },
  [84] = { name = "Wrench", loc = "INVTYPE_WEAPON", class = W, sub = 4, stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 50 },
    lines = { { left = "Requires Engineering (150)" } } },
  [85] = { name = "Sprocket", loc = "INVTYPE_HOLDABLE", class = A, sub = 0, stats = {},
    lines = { { left = "Requires Engineering (150)" }, { left = "Use: Throws a spark." } } },
  [87] = { name = "Maul", loc = "INVTYPE_2HWEAPON", class = W, sub = 5, stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 30 } },
  [88] = { name = "Left Blade +0.04", loc = "INVTYPE_WEAPONOFFHAND", class = W, sub = 7, stats = { ITEM_MOD_AGILITY_SHORT = 0.04 },
    lines = { { left = "27 - 33 Damage", right = "Speed 3.00" } } },
  [89] = { name = "Left Blade +0.06", loc = "INVTYPE_WEAPONOFFHAND", class = W, sub = 7, stats = { ITEM_MOD_AGILITY_SHORT = 0.06 },
    lines = { { left = "27 - 33 Damage", right = "Speed 3.00" } } },
  [86] = { name = "Libram", loc = "INVTYPE_RELIC", class = A, sub = 7, stats = {}, lines = { { left = "Classes: Paladin" } } },
  [70] = { name = "Proc Chest", loc = "INVTYPE_CHEST", class = A, sub = 2, stats = { ITEM_MOD_AGILITY_SHORT = 1 },
    lines = { { left = "Equip: When struck in combat has a 5% chance to heal you." } } },
  [71] = { name = "Suffix Chest", loc = "INVTYPE_CHEST", class = A, sub = 2, stats = {}, lines = { { left = "<Random additional stats>" } } },
  [72] = { name = "Unique Ring", loc = "INVTYPE_FINGER", class = A, sub = 0, stats = { ITEM_MOD_AGILITY_SHORT = 8 }, lines = { { left = "Unique" } } },
  [73] = { name = "Idol", loc = "INVTYPE_RELIC", class = A, sub = 8, stats = {}, lines = { { left = "Equip: Reduces the mana cost of your shapeshifts by 40" } } },
  [74] = { name = "Weak Wand", loc = "INVTYPE_RANGEDRIGHT", class = W, sub = 19, stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 15.2, ITEM_MOD_INTELLECT_SHORT = 5 } },
  [75] = { name = "Strong Wand", loc = "INVTYPE_RANGEDRIGHT", class = W, sub = 19, stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 31 } },
  [76] = { name = "Orb", loc = "INVTYPE_HOLDABLE", class = A, sub = 0, stats = {}, lines = { { left = "Use: Increase your run speed by 60% for 10 sec." } } },
  [77] = { name = "Proc Mace", loc = "INVTYPE_WEAPON", class = W, sub = 4, stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 5 },
    lines = { { left = "Chance on hit: Wounds the target for 30 damage." } } },
  [78] = { name = "Suffix Blade", loc = "INVTYPE_WEAPONMAINHAND", class = W, sub = 7, stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 5 },
    lines = { { left = "<Random additional stats>" } } },
  [79] = { name = "Proc Maul", loc = "INVTYPE_2HWEAPON", class = W, sub = 5, stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 5 },
    lines = { { left = "Chance on hit: Wounds the target for 30 damage." } } },
}
local function link(id, enchant, suffix) return "item:" .. id .. ":" .. (enchant or "") .. "::::" .. ":" .. (suffix or "") end
local function rec(l) return items[tonumber(l:match("item:(%d+)"))] end
api.ItemInfo = function(l)
  local r = rec(l)
  return r and { itemId = tonumber(l:match("item:(%d+)")), equipLoc = r.loc, classId = r.class, subclassId = r.sub }
end
api.ItemLoaded = function(l) return not rec(l).unloaded end
api.ItemStats = function(l)
  local out = {}
  for k, v in pairs(rec(l).stats) do out[k] = v end
  if l:match("^item:%d+:55:") then out.ITEM_MOD_STAMINA_SHORT = (out.ITEM_MOD_STAMINA_SHORT or 0) + 10 end
  return out
end
api.ItemTooltipLines = function(l) return rec(l).lines or {} end
api.ItemTextFormats = function() return {} end
api.ItemName = function(l) return rec(l).name end
api.ItemMinLevel = function(l) return not rec(l).unloaded and (rec(l).min or 0) or nil end
local sellPrice = {}
api.ItemSellPrice = function(l) return sellPrice[tonumber(l:match("item:(%d+)"))] end
local equipped = {}
api.EquippedLink = function(slot) return equipped[slot] end
local function wear(set)
  equipped = {}
  for slot, id in pairs(set) do equipped[slot] = type(id) == "string" and id or link(id) end
  ns.ItemReader.Reset()
end

TauracleJournal, TauracleCharacter = nil, nil
ns.Journal:Init()
ns.RXPStatWeights = { { class = "DRUID", kind = "Speedrun", min = 1, max = 60, title = "Druid Speedrun 1-60",
  weights = { ITEM_MOD_STRENGTH_SHORT = 10 } },
  { class = "ROGUE", kind = "Speedrun", min = 1, max = 60, title = "Rogue Speedrun 1-60", weights = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 1 } } }
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.Pawn)
registry:Register(ns.SourceAdapters.RestedXPWeights)
registry:Load()
ns.Sources = registry
local G = Tauracle.Gear
local function as(class, lvl) classId, level = class, lvl or 30 ns.ItemReader.Reset() end

describe("Gear service", function()
  it("scores an item on the plan's Pawn scale and gives the gain over the equipped item as a percent", function()
    as(11) wear({ [5] = 1 })
    local v = G:EvaluateItem(link(2))
    expect(v.score).to_equal(5 * 2 + 3 * 0.5)
    expect(v.equippedScore).to_equal(4)
    expect(v.isUpgrade).to_equal(true)
    expect(v.percent).to_equal(1.875)
    expect(v.versus).to_equal("Chest")
    expect(v.scale).to_equal("Feral (Damage)")
    expect(v.provenance.sourceId).to_equal("Pawn")
  end)

  it("compares both sides unenchanted: the equipped chest's enchant adds nothing to what it is worth", function()
    as(11) wear({ [5] = link(1, "55") })
    expect(G:EvaluateItem(link(2)).equippedScore).to_equal(4)
  end)

  it("never calls the equipped item its own upgrade, enchanted or not", function()
    as(11) wear({ [5] = link(1, "55") })
    local v = G:EvaluateItem(link(1))
    expect(v.equipped).to_equal(true)
    expect(v.isUpgrade).to_equal(false)
  end)

  it("calls neither equipped ring an upgrade, and compares a new ring with the weaker one", function()
    as(11) wear({ [11] = 20, [12] = 21 })
    expect(G:EvaluateItem(link(20)).equipped).to_equal(true)
    expect(G:EvaluateItem(link(21)).equipped).to_equal(true)
    expect(G:EvaluateItem(link(20)).isUpgrade).to_equal(false)
    local c = G:EvaluateItem(link(22))
    expect(c.isUpgrade).to_equal(true)
    expect(c.equippedScore).to_equal(10)
    expect(c.versus).to_equal("Ring B")
    expect(c.percent).to_equal(0.5)
    expect(G:EvaluateItem(link(23)).isUpgrade).to_equal(false)
  end)

  it("calls any ring an upgrade while a ring slot is empty", function()
    as(11) wear({ [11] = 20 })
    local v = G:EvaluateItem(link(23))
    expect(v.emptySlot).to_equal(true)
    expect(v.isUpgrade).to_equal(true)
  end)

  it("gives trinkets no score verdict", function()
    as(11) wear({})
    local v = G:EvaluateItem(link(30))
    expect(v.trinket).to_equal(true)
    expect(v.isUpgrade).to_equal(false)
  end)

  it("needs a gain of at least 0.5%: 100.4 over 100 is not an upgrade, 100.6 is", function()
    as(11) wear({ [2] = 10 })
    expect(G:EvaluateItem(link(11)).isUpgrade).to_equal(false)
    local v = G:EvaluateItem(link(12))
    expect(v.isUpgrade).to_equal(true)
    expect(math.floor(v.percent * 10000 + 0.5)).to_equal(60)
  end)

  it("gives no verdict until the item's data loads, and none while an equipped item's has not", function()
    as(11) wear({})
    local v = G:EvaluateItem(link(40))
    expect(v.pending).to_equal(true)
    expect(v.isUpgrade).to_equal(false)
    expect(v.score).to_be_nil()
    wear({ [15] = 41 })
    local c = G:EvaluateItem(link(42))
    expect(c.pending).to_equal(true)
    expect(c.isUpgrade).to_equal(false)
  end)

  it("calls an item above the character's level an upgrade from the level it can be worn, not now", function()
    as(11, 34) wear({ [5] = 1 })
    local v = G:EvaluateItem(link(6))
    expect(v.isUpgrade).to_equal(false)
    expect(v.fromLevel).to_equal(35)
    expect(v.percent).to_equal(0.5)
    as(11, 35)
    v = G:EvaluateItem(link(6))
    expect(v.isUpgrade).to_equal(true)
    expect(v.fromLevel).to_be_nil()
    as(11, 34) wear({ [5] = 2 })
    expect(G:EvaluateItem(link(6)).fromLevel).to_be_nil()
  end)

  it("gives no verdict while the client has not said what level an item needs", function()
    as(11) wear({ [5] = 1 })
    local read = api.ItemMinLevel
    api.ItemMinLevel = function() return nil end
    local v = G:EvaluateItem(link(2))
    api.ItemMinLevel = read
    expect(v.pending).to_equal(true)
    expect(v.isUpgrade).to_equal(false)
  end)

  it("marks an item the scale gives a never-usable weight as one the class can't use", function()
    as(11) wear({})
    local v = G:EvaluateItem(link(45))
    expect(v.usable).to_equal(false)
    expect(v.score).to_equal(0)
    expect(v.isUpgrade).to_equal(false)
  end)

  it("marks armor the plan rules out as unusable, whatever its stats", function()
    as(11) wear({})
    local v = G:EvaluateItem(link(3))
    expect(v.usable).to_equal(false)
    expect(v.isUpgrade).to_equal(false)
  end)

  it("lets every class wear a cloak, which the game files as cloth, even when the plan's armor list has no cloth", function()
    as(7) wear({})
    expect(G:EvaluateItem(link(42)).usable).to_equal(true)
    expect(G:EvaluateItem(link(43)).usable).to_equal(false)
  end)

  it("counts melee weapon DPS with the melee weight", function()
    as(11) wear({})
    expect(G:EvaluateItem(link(4)).score).to_equal(42)
  end)

  it("returns nil for an item that is not gear", function()
    expect(G:EvaluateItem(link(5))).to_be_nil()
  end)

  it("uses the spec the character saved instead of the class default", function()
    as(11) wear({})
    TauracleCharacter = { spec = 3 }
    expect(G:EvaluateItem(link(2)).scale).to_equal("Feral (Tank)")
    expect(G:EvaluateItem(link(2)).score).to_equal(3)
    TauracleCharacter = nil
  end)

  it("has no scale for a class with no plan", function()
    as(5) wear({})
    expect(G:EvaluateItem(link(2)).score).to_be_nil()
  end)
end)

describe("Gear service, ranged slot", function()
  it("gives guns, crossbows, bows and thrown weapons a verdict against the ranged slot", function()
    as(3) wear({ [18] = 51 })
    for _, id in ipairs({ 50, 53, 52 }) do expect(G:EvaluateItem(link(id)).equippedScore).to_equal(30) end
    expect(G:EvaluateItem(link(51)).equipped).to_equal(true)
  end)

  it("scores ranged weapon DPS with the ranged weight, not the melee one", function()
    as(3) wear({ [18] = 51 })
    local gun = G:EvaluateItem(link(50))
    expect(gun.score).to_equal(7.5 * 6)
    expect(gun.isUpgrade).to_equal(true)
    expect(gun.percent).to_equal(0.5)
    expect(gun.versus).to_equal("Bow")
    expect(G:EvaluateItem(link(52)).isUpgrade).to_equal(false)
  end)
end)

describe("Gear service, armor and handedness", function()
  it("does not offer mail to a hunter until level 40", function()
    as(3, 39) wear({ [5] = 1 })
    expect(G:EvaluateItem(link(55)).wrongArmor).to_equal(true)
    expect(G:EvaluateItem(link(55)).isUpgrade).to_equal(false)
    expect(G:AdviseRewards(82, { link(55) }).best).to_be_nil()
    as(3, 40) wear({ [5] = 1 })
    expect(G:EvaluateItem(link(55)).isUpgrade).to_equal(true)
  end)

  it("offers no one-hander while a two-hander is equipped", function()
    as(1) wear({ [16] = 60 })
    local v = G:EvaluateItem(link(61))
    expect(v.wrongHand).to_equal(true)
    expect(v.isUpgrade).to_equal(false)
  end)

  it("offers no two-hander while a one-hander is equipped, and fills an empty off hand with a one-hander", function()
    as(1) wear({ [16] = 62 })
    expect(G:EvaluateItem(link(63)).wrongHand).to_equal(true)
    local v = G:EvaluateItem(link(61))
    expect(v.emptySlot).to_equal(true)
    expect(v.isUpgrade).to_equal(true)
  end)

  it("gives both scores when it does not compare across handedness: the worn side is every weapon in hand", function()
    as(1) wear({ [16] = 60 })
    local v = G:EvaluateItem(link(61))
    expect({ v.score, v.equippedScore, v.versus }).to_equal({ 80, 40, "Greatsword" })
    wear({ [16] = 62, [17] = 66 })
    v = G:EvaluateItem(link(63))
    expect({ v.wrongHand, v.score, v.equippedScore }).to_equal({ true, 120, 22 })
  end)

  it("puts a second weapon in the off hand only for a character who can dual wield", function()
    dualWields = false
    as(1) wear({ [16] = 62 })
    local second, blade = G:EvaluateItem(link(61)), G:EvaluateItem(link(65))
    dualWields = true
    expect(second.emptySlot).to_be_nil()
    expect({ second.isUpgrade, second.versus }).to_equal({ true, "Mace" })
    expect({ blade.isUpgrade, blade.train }).to_equal({ false, "Dual Wield" })
    expect(G:EvaluateItem(link(65)).isUpgrade).to_equal(true)
  end)

  it("leaves an off-hand weapon open until Dual Wield is trained, for a rogue as well, and never for a class that cannot train it", function()
    dualWields = false
    as(1, 12) wear({ [16] = 62 })
    local warrior = G:EvaluateItem(link(65))
    wear({ [16] = 63 })
    local twoHanded = G:EvaluateItem(link(65))
    as(4, 8) wear({ [16] = 68 })
    local rogue = G:EvaluateItem(link(65))
    as(7, 12) wear({ [16] = 62 })
    local shaman = G:EvaluateItem(link(65))
    dualWields = true
    expect({ warrior.notYet, warrior.unsettled }).to_equal({ true, true })
    expect({ twoHanded.wrongHand, twoHanded.train, twoHanded.unsettled }).to_equal({ true, "Dual Wield", nil })
    expect({ rogue.usable, rogue.train, rogue.notYet, rogue.unsettled }).to_equal({ true, "Dual Wield", true, true })
    expect({ shaman.usable, shaman.unsettled }).to_equal({ false, nil })
  end)

  it("names the weapon skill a character has yet to train, and none while the client lists no weapon skill at all", function()
    as(11) wear({ [16] = 4 })
    skills = { [136] = 130 }
    local trained, untrained = G:EvaluateItem(link(4)), G:EvaluateItem(link(62))
    skills = {}
    expect(trained.train).to_be_nil()
    expect(untrained.train).to_equal("Maces")
    expect(G:EvaluateItem(link(62)).train).to_be_nil()
  end)

  it("compares a one-hander with the main hand only when the scale rules out the off hand", function()
    as(7) wear({ [16] = 62 })
    local v = G:EvaluateItem(link(61))
    expect(v.emptySlot).to_be_nil()
    expect(v.equippedScore).to_equal(15)
    expect(v.percent).to_equal(3)
  end)

  it("scores a weapon from its tooltip damage range and speed when the stats carry no DPS", function()
    as(1) wear({})
    expect(G:EvaluateItem(link(64)).score).to_equal(60)
  end)
end)

describe("Gear service, who may wear it", function()
  it("offers an item limited to other classes to none of them", function()
    as(11) wear({})
    expect({ G:EvaluateItem(link(80)).usable, G:EvaluateItem(link(80)).isUpgrade }).to_equal({ false, false })
    as(3) wear({})
    expect(G:EvaluateItem(link(80)).isUpgrade).to_equal(true)
  end)

  it("offers an item behind a profession only from the rank it asks for", function()
    as(11) wear({})
    local without = G:EvaluateItem(link(81))
    expect({ without.isUpgrade, without.needs }).to_equal({ false, "it requires Engineering (150)" })
    skills = { [202] = 149 }
    expect(G:EvaluateItem(link(81)).isUpgrade).to_equal(false)
    skills = { [202] = 150 }
    expect(G:EvaluateItem(link(81)).isUpgrade).to_equal(true)
    skills = {}
  end)

  it("names a missing profession rank on a trinket and on a weapon of the other handedness as well", function()
    as(1) wear({ [16] = 60 })
    local seen = {}
    for i, id in ipairs({ 83, 84, 85 }) do
      local v = G:EvaluateItem(link(id))
      seen[i] = { v.needs, v.trinket or false, v.wrongHand or false, v.unsettled or false }
    end
    local needs = "it requires Engineering (150)"
    expect(seen).to_equal({ { needs, false, false, false }, { needs, false, false, false }, { needs, false, false, false } })
    skills = { [202] = 150 }
    expect({ G:EvaluateItem(link(83)).trinket, G:EvaluateItem(link(84)).wrongHand, G:EvaluateItem(link(85)).needs })
      .to_equal({ true, true, nil })
    skills = {}
  end)

  it("leaves an item open while its profession is known at a lower rank, which can still rise", function()
    as(11) wear({})
    skills = { [202] = 149 }
    local known = G:EvaluateItem(link(81))
    skills = { [171] = 300 }
    local other = G:EvaluateItem(link(81))
    skills = {}
    expect({ known.needs, known.unsettled }).to_equal({ "it requires Engineering (150)", true })
    expect({ other.needs, other.unsettled }).to_equal({ "it requires Engineering (150)", nil })
  end)

  it("still calls a worn item equipped while the client has not said what rank its profession has", function()
    as(11) wear({ [1] = 81 })
    expect({ G:EvaluateItem(link(81)).equipped, G:EvaluateItem(link(81)).needs }).to_equal({ true, nil })
  end)

  it("marks no trinket or relic the class cannot use among the rewards", function()
    as(11) wear({ [5] = 2 })
    sellPrice = { [1] = 120 }
    local advice = G:AdviseRewards(94, { link(1), link(86) })
    sellPrice = {}
    expect({ #advice.trinkets, advice.vendor }).to_equal({ 0, 1 })
  end)

  it("names the standing a vendor asks for", function()
    as(11) wear({})
    local v = G:EvaluateItem(link(82))
    expect({ v.isUpgrade, v.standing }).to_equal({ true, "Warsong Outriders - Honored" })
  end)
end)

describe("Gear service, off hand and abilities", function()
  it("weighs a rogue's off hand on the scale made for it, where a fast weapon beats a harder-hitting slow one", function()
    as(4) wear({ [16] = 67, [17] = 67 })
    local v = G:EvaluateItem(link(68))
    expect({ v.offHand, v.isUpgrade, v.score, v.equippedScore }).to_equal({ true, true, 18, -10 })
    wear({ [16] = 68, [17] = 68 })
    v = G:EvaluateItem(link(67))
    expect({ v.offHand or false, v.isUpgrade, v.versus }).to_equal({ false, true, "Fast Dagger" })
    expect(G:EvaluateItem(link(68)).equipped).to_equal(true)
    wear({ [16] = 67, [17] = 68 })
    expect(G:EvaluateItem(link(68)).equipped).to_equal(true)
    wear({ [16] = 67 })
    v = G:EvaluateItem(link(69))
    expect({ v.usable, v.isUpgrade, v.emptySlot }).to_equal({ true, true, true })
    dualWields = false
    v = G:EvaluateItem(link(68))
    dualWields = true
    expect(v.isUpgrade).to_equal(false)
  end)

  it("asks the same 0.5% of a worn weapon that scores below zero: -9.96 over -10 is no upgrade, -9.94 is", function()
    as(4) wear({ [16] = 67, [17] = 67 })
    local near, over = G:EvaluateItem(link(88)), G:EvaluateItem(link(89))
    expect({ near.equippedScore, near.isUpgrade }).to_equal({ -10, false })
    expect({ over.equippedScore, over.isUpgrade }).to_equal({ -10, true })
  end)

  it("offers no weapon that a known ability cannot be used with: Auto Shot with a thrown weapon, Mutilate without daggers", function()
    as(3) wear({ [18] = 52 })
    knows = { [75] = true }
    expect(G:EvaluateItem(link(52)).equipped).to_equal(true)
    wear({})
    expect({ G:EvaluateItem(link(52)).isUpgrade, G:EvaluateItem(link(52)).needs, G:EvaluateItem(link(51)).isUpgrade })
      .to_equal({ false, "Auto Shot needs a bow, gun or crossbow", true })
    as(4) wear({ [16] = 68 })
    knows = { [1329] = true }
    local sword = G:EvaluateItem(link(67))
    knows = {}
    expect({ sword.isUpgrade, sword.needs }).to_equal({ false, "Mutilate needs daggers" })
    expect(G:EvaluateItem(link(67)).isUpgrade).to_equal(true)
  end)
end)

describe("Gear service, what a score cannot count", function()
  it("flags an effect or random stats on the item, and an effect on the one it would replace", function()
    as(11) wear({ [5] = 70 })
    expect(G:EvaluateItem(link(2)).wornEffect).to_equal(true)
    expect(G:EvaluateItem(link(2)).effect).to_be_nil()
    expect(G:EvaluateItem(link(71)).random).to_equal(true)
    wear({ [5] = 1 })
    local v = G:EvaluateItem(link(70))
    expect({ v.effect, v.isUpgrade, v.wornEffect or false }).to_equal({ true, false, false })
  end)

  it("settles a weapon of the other handedness by its lower score only when that leaves out no effect or random stats", function()
    local function unsettled(id) return G:EvaluateItem(link(id)).unsettled == true end
    as(1) wear({ [16] = 60 })
    expect({ unsettled(62), unsettled(76), unsettled(77), unsettled(78), unsettled(61) }).to_equal({ false, true, true, true, true })
    wear({ [16] = 61, [17] = 66 })
    expect({ unsettled(4), unsettled(79), unsettled(63) }).to_equal({ false, true, true })
  end)

  it("flags an effect on any weapon in hand when it gives both scores", function()
    as(1) wear({ [16] = 79 })
    expect(G:EvaluateItem(link(62)).wornEffect).to_equal(true)
    wear({ [16] = 62, [17] = 77 })
    expect(G:EvaluateItem(link(63)).wornEffect).to_equal(true)
    wear({ [16] = 62, [17] = 66 })
    expect(G:EvaluateItem(link(63)).wornEffect).to_be_nil()
  end)

  it("gives an idol no verdict, like a trinket, and says when a slot for either is empty", function()
    as(11) wear({})
    local idol, trinket = G:EvaluateItem(link(73)), G:EvaluateItem(link(30))
    expect({ idol.relic, idol.isUpgrade, idol.emptySlot }).to_equal({ true, false, true })
    expect({ trinket.trinket, trinket.emptySlot }).to_equal({ true, true })
    wear({ [13] = 30, [14] = 30, [18] = 73 })
    expect(G:EvaluateItem(link(30)).emptySlot).to_be_nil()
    expect(G:EvaluateItem(link(73)).emptySlot).to_be_nil()
  end)

  it("gives a wand's damage beside the worn one's, which a caster's scale leaves out", function()
    as(8) wear({ [18] = 74 })
    local v = G:EvaluateItem(link(75))
    expect({ v.isUpgrade, v.dps, v.wornDps }).to_equal({ false, 31, 15.2 })
    as(3) wear({ [18] = 51 })
    expect(G:EvaluateItem(link(50)).dps).to_be_nil()
  end)

  it("never offers a second copy of a unique item that is worn, whatever its link", function()
    as(11) wear({ [11] = "item:72::::::::30:1484" })
    local v = G:EvaluateItem("item:72::::::::30:1484::5")
    expect({ v.equipped, v.isUpgrade }).to_equal({ true, false })
    wear({ [11] = "item:23::::::::30:1484" })
    expect(G:EvaluateItem("item:23::::::::30:1484::5").isUpgrade).to_equal(true)
  end)
end)

describe("Gear service, leveling weights", function()
  it("scores with RestedXP's level band only once the player switches leveling weights on", function()
    as(11) wear({ [5] = 1 })
    expect(G:EvaluateItem(link(2)).score).to_equal(11.5)
    ns.Features:Set("gearLevelingWeights", true)
    local v = G:EvaluateItem(link(2))
    expect(v.score).to_equal(50)
    expect(v.equippedScore).to_equal(0)
    expect(v.scale).to_equal("Druid Speedrun 1-60")
    expect(v.provenance.sourceId).to_equal("RestedXPWeights")
    ns.Features:Set("gearLevelingWeights", false)
  end)

  it("weighs a rogue's weapon against both hands on the leveling weights, whose one set covers the off hand too", function()
    as(4) wear({ [16] = 61, [17] = 69 })
    ns.Features:Set("gearLevelingWeights", true)
    local blade, dagger = G:EvaluateItem(link(65)), G:EvaluateItem(link(68))
    ns.Features:Set("gearLevelingWeights", false)
    expect({ blade.usable, blade.isUpgrade, blade.score, blade.equippedScore, blade.versus }).to_equal({ true, true, 20, 6, "Left Blade" })
    expect({ dagger.usable, dagger.isUpgrade, dagger.score, dagger.versus }).to_equal({ true, true, 8, "Left Blade" })
  end)
end)

describe("Gear service, random suffixes", function()
  it("treats another suffix of the equipped item as a different item, compared like any other", function()
    as(11) wear({ [5] = link(1, "55", "7") })
    local v = G:EvaluateItem(link(1, nil, "8"))
    expect(v.equipped).to_be_nil()
    expect(v.equippedScore).to_equal(4)
    expect(G:EvaluateItem(link(1, nil, "7")).equipped).to_equal(true)
  end)
end)

describe("Quest reward advice", function()
  it("lists every upgrade among the choices, picks the biggest, and records the advice", function()
    as(11) wear({ [5] = 1, [2] = 10 })
    local advice = G:AdviseRewards(77, { link(3), link(2), link(5), link(12) })
    expect(#advice.upgrades).to_equal(2)
    expect(advice.upgrades[1].index).to_equal(2)
    expect(advice.upgrades[2].index).to_equal(4)
    expect(advice.best).to_equal(2)
    expect(advice.vendor).to_be_nil()
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.kind).to_equal("reward-pick")
    expect(last.data.best).to_equal(2)
    expect(last.data.upgrades).to_equal(2)
  end)

  it("picks by the points a reward adds, not the percent over a weak item or the empty slot it fills", function()
    as(11) wear({ [5] = 1, [2] = 10, [11] = 23, [12] = 23 })
    expect(G:AdviseRewards(92, { link(20), link(2), link(42) }).best).to_equal(1)
    expect(G:AdviseRewards(93, { link(42), link(2) }).best).to_equal(2)
  end)

  it("points at the choice that sells for most when none is an upgrade", function()
    as(11) wear({ [5] = 2, [2] = 10 })
    sellPrice = { [1] = 120, [11] = 300 }
    local advice = G:AdviseRewards(78, { link(1), link(11), link(3) })
    expect(#advice.upgrades).to_equal(0)
    expect(advice.best).to_be_nil()
    expect(advice.vendor).to_equal(2)
  end)

  it("picks a reward that becomes an upgrade at a later level over selling one, but after an upgrade that fits now", function()
    as(11, 34) wear({ [5] = 1, [2] = 10 })
    sellPrice = { [11] = 300 }
    local advice = G:AdviseRewards(80, { link(11), link(6) })
    expect({ advice.best, advice.bestFrom }).to_equal({ 2, 35 })
    expect(advice.upgrades[1].fromLevel).to_equal(35)
    expect(advice.vendor).to_be_nil()
    for _, order in ipairs({ { link(6), link(12) }, { link(12), link(6) } }) do
      advice = G:AdviseRewards(81, order)
      expect(order[advice.best]).to_equal(link(12))
      expect(advice.bestFrom).to_be_nil()
      for _, u in ipairs(advice.upgrades) do expect(u.fromLevel).to_equal(order[u.index] == link(6) and 35 or nil) end
    end
    sellPrice = {}
  end)

  it("flags the choices its score does not settle: not compared, or with an effect or wand damage it does not count", function()
    as(1) wear({ [16] = 60, [5] = 2 })
    sellPrice = { [1] = 120 }
    local advice = G:AdviseRewards(90, { link(1), link(61), link(70) })
    sellPrice = {}
    expect(advice.vendor).to_equal(1)
    expect(advice.unsettled).to_equal({ 2, 3 })
    expect(G:AdviseRewards(91, { link(1) }).unsettled).to_equal({})
  end)

  it("flags a smaller upgrade whose effect or random stats its score leaves out, but not the pick for its own", function()
    as(11) wear({ [2] = 10 })
    local advice = G:AdviseRewards(95, { link(2), link(70), link(12) })
    expect({ advice.best, #advice.upgrades, advice.unsettled }).to_equal({ 1, 3, { 2 } })
    expect(G:AdviseRewards(96, { link(70) }).unsettled).to_equal({})
  end)

  it("says which weapon skill the pick still needs", function()
    as(11) wear({ [16] = 4 })
    skills = { [136] = 130 }
    local untrained = G:AdviseRewards(97, { link(87), link(70) })
    local last = TauracleJournal.entries[#TauracleJournal.entries].data
    local noted = { last.train, last.unsettled }
    skills = { [136] = 130, [160] = 1 }
    local trained = G:AdviseRewards(97, { link(87), link(1) })
    skills = {}
    expect(noted).to_equal({ "Two-Handed Maces", { 2 } })
    expect({ untrained.best, untrained.bestTrain }).to_equal({ 1, "Two-Handed Maces" })
    expect({ trained.best, trained.bestTrain }).to_equal({ 1, nil })
  end)

  it("marks trinkets and points at no sale when a choice is a trinket", function()
    as(11) wear({ [5] = 2, [2] = 10 })
    sellPrice = { [1] = 120, [30] = 50 }
    local advice = G:AdviseRewards(79, { link(1), link(30) })
    expect(advice.trinkets).to_equal({ 2 })
    expect(advice.vendor).to_be_nil()
    sellPrice = {}
  end)
end)
