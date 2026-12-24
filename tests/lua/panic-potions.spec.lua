-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Features/CombatSetup/Service.lua
-- json: data/research/bar-roles.json __roles

-- TAUR_Panic's own lists (bar-roles.json consumable.healing, which tools/plan.mjs writes into its body), for an
-- Alliance Warrior: Forever's vendor-sold copies of the Classic potions count.
local CS = __addon_ns.Facade.CombatSetup
local healing = table.concat(__roles.items.consumable.healing, "|")

describe("TAUR_Panic's potion lists", function()
  it("drinks Forever's Major Healing Potion before its tooltip is read, over the Classic one", function()
    local bags = {
      { id = 13446, name = "Major Healing Potion", minLevel = 45 },
      { id = 223913, name = "Major Healing Potion", minLevel = 45 },
    }
    expect(CS.Strongest("hpotion", healing, bags, 50).id).to_equal(223913)
  end)

  it("names the Forever copy a vendor sells as the potion to buy", function()
    local items = {
      [223913] = { name = "Major Healing Potion", requiredLevel = 45, vendors = { 20 } },
      [13446] = { name = "Major Healing Potion", requiredLevel = 45, vendors = {} },
    }
    local npcs =
      { [20] = { name = "Ironforge Vendor", friendly = "A", points = { { uiMapId = 1455, x = 0.3, y = 0.6 } } } }
    local env = {
      level = 50,
      faction = "Alliance",
      here = { uiMapId = 1455, x = 0.31, y = 0.61 },
      vendors = function(id) return items[id] end,
      npc = function(id) return npcs[id] end,
    }
    expect(CS.BuyLine(healing, env)).to_equal(
      "No healing potion in your bags: buy Major Healing Potion from Ironforge Vendor (30.0, 60.0)."
    )
  end)
end)
