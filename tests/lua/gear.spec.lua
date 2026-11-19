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
-- loads: addon/Tauracle/Sources/Pawn/Adapter.lua
-- loads: addon/Tauracle/Features/Gear/Service.lua

local ns = __addon_ns
local api = ns.ClientApi
api.Now = function() return 1 end
api.PlayerName = function() return "Turok" end

ns.PawnScales = { [11] = { [2] = { Strength = 2, Agility = 1.5, Stamina = 0.5, MeleeDps = 4 } } }
api.PlayerClassId = function() return 11 end
TauracleCharacter = nil
ns.GeneratedPlan = { defaults = { [11] = 2 }, plans = { [11] = { [2] = {
  scale = { class = 11, spec = 2, name = "Feral (Damage)" },
  usable = { armor = { 0, 1, 2 }, weapons = { 4, 5, 6, 10, 13, 15 } },
  sourcePriority = { ItemValue = { Score = { "Pawn" } } },
}, [3] = { scale = { class = 11, spec = 3, name = "Feral (Tank)" }, usable = { armor = { 0, 1, 2 }, weapons = { 4, 5, 6, 10, 13, 15 } },
  sourcePriority = { ItemValue = { Score = { "Pawn" } } } } } } }
ns.PawnScales[11][3] = { Stamina = 1 }

-- Invented weights (not Pawn's). Items: link -> { info, stats }. Armor class 4 (subclass 2 leather, 3 mail), weapon class 2.
local items = {
  equippedChest = { info = { itemId = 1, equipLoc = "INVTYPE_CHEST", classId = 4, subclassId = 2 }, stats = { ITEM_MOD_AGILITY_SHORT = 4 } },
  betterChest = { info = { itemId = 2, equipLoc = "INVTYPE_CHEST", classId = 4, subclassId = 2 }, stats = { ITEM_MOD_STRENGTH_SHORT = 5, ITEM_MOD_STAMINA_SHORT = 3 } },
  mailChest = { info = { itemId = 3, equipLoc = "INVTYPE_CHEST", classId = 4, subclassId = 3 }, stats = { ITEM_MOD_STRENGTH_SHORT = 50 } },
  staff = { info = { itemId = 4, equipLoc = "INVTYPE_2HWEAPON", classId = 2, subclassId = 10 }, stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 10.5 } },
  potion = { info = { itemId = 5, equipLoc = "", classId = 0, subclassId = 1 }, stats = {} },
}
api.ItemInfo = function(link) return items[link] and items[link].info end
api.ItemStats = function(link) return items[link].stats end
api.EquippedLink = function(slot) return slot == 5 and "equippedChest" or nil end
api.ItemName = function(link) return link end

TauracleJournal = nil
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.Pawn)
registry:Load()
ns.Sources = registry

describe("Gear service", function()
  it("scores an item on the plan's Pawn scale and calls it an upgrade over what is equipped", function()
    local v = Tauracle.Gear:EvaluateItem("betterChest")
    expect(v.score).to_equal(5 * 2 + 3 * 0.5)
    expect(v.equippedScore).to_equal(6)
    expect(v.isUpgrade).to_equal(true)
    expect(v.scale).to_equal("Feral (Damage)")
    expect(v.provenance.sourceId).to_equal("Pawn")
  end)

  it("says the equipped item itself is no upgrade", function()
    expect(Tauracle.Gear:EvaluateItem("equippedChest").isUpgrade).to_equal(false)
  end)

  it("marks armor the class cannot wear as unusable, whatever its stats", function()
    local v = Tauracle.Gear:EvaluateItem("mailChest")
    expect(v.usable).to_equal(false)
    expect(v.isUpgrade).to_equal(false)
  end)

  it("counts weapon DPS, which matters for feral in Forever", function()
    expect(Tauracle.Gear:EvaluateItem("staff").score).to_equal(42)
  end)

  it("returns nil for an item that is not gear", function()
    expect(Tauracle.Gear:EvaluateItem("potion")).to_be_nil()
  end)

  it("picks the quest reward with the biggest gain and records the pick", function()
    local pick = Tauracle.Gear:ChooseReward(77, { "mailChest", "betterChest", "potion" })
    expect(pick.index).to_equal(2)
    expect(pick.itemId).to_equal(2)
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.kind).to_equal("reward-pick")
    expect(last.data.index).to_equal(2)
  end)

  it("returns nil when no reward is usable gear", function()
    expect(Tauracle.Gear:ChooseReward(78, { "potion", "mailChest" })).to_be_nil()
  end)

  it("uses the spec the character saved instead of the class default", function()
    TauracleCharacter = { spec = 3 }
    expect(Tauracle.Gear:EvaluateItem("betterChest").scale).to_equal("Feral (Tank)")
    expect(Tauracle.Gear:EvaluateItem("betterChest").score).to_equal(3)
    TauracleCharacter = nil
  end)

  it("has no scale for a class with no plan", function()
    api.PlayerClassId = function() return 1 end
    expect(Tauracle.Gear:EvaluateItem("betterChest").score).to_be_nil()
    api.PlayerClassId = function() return 11 end
  end)
end)
