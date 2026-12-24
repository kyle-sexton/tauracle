-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Features/CombatSetup/Service.lua
-- loads: addon/Tauracle/Features/BarLayout/Service.lua
-- loads: addon/Tauracle/Features/BarLayout/PreviewText.lua
-- loads: tests/lua/support/BarLayout.lua
-- loads: tests/lua/support/Globals.lua
-- loads: tests/lua/support/BarLayoutTable.lua
-- json: data/research/bar-roles.json __roles
-- json: data/research/shared-macros.json __shared
-- json: data/research/druid-feral.json __class_druid_feral
-- json: data/research/mage-frost.json __class_mage_frost
-- json: data/research/priest-shadow.json __class_priest_shadow
-- json: data/research/rogue-combat.json __class_rogue_combat
-- json: data/research/warrior-arms.json __class_warrior_arms

local ns = __addon_ns
local Layout, TestBarLayout = ns.Facade.BarLayout, ns.TestBarLayout
local has, contains = TestBarLayout.has, TestBarLayout.contains
local TestBarLayoutTable = ns.TestBarLayoutTable
local specFor, tableInput = TestBarLayoutTable.specFor, TestBarLayoutTable.tableInput
local tableVerdict, listed = TestBarLayoutTable.tableVerdict, TestBarLayoutTable.listed
local dropItemMacros, promises = TestBarLayoutTable.dropItemMacros, TestBarLayoutTable.promises

local HEARTH = { id = 6948, name = "Hearthstone", minLevel = 0 }
local LINEN = { id = 1251, name = "Linen Bandage", minLevel = 0 }
local KODO = { id = 71, name = "Gray Kodo", faction = "Horde", usable = true }
local HORSE = { id = 6, name = "Brown Horse", faction = "Alliance", usable = true }

local function itemInput(class, name, bags, extra)
  local input = tableInput(specFor(class, name), true)
  input.fillItems, input.level, input.faction, input.bags, input.mounts = true, 30, "Horde", bags, {}
  dropItemMacros(input)
  for k, v in pairs(extra or {}) do
    input[k] = v
  end
  return input
end

local function sideItems(result)
  local list = {}
  for slot = 25, 72 do
    if result.state.added[slot] then list[#list + 1] = slot .. "=" .. result.proposed[slot].name end
  end
  return table.concat(list, ",")
end

describe("bar layout table: side-bar items fill empty slots only", function()
  it("puts the Hearthstone on the first empty Bar 4 slot and moves nothing the player placed", function()
    local input = itemInput("WARRIOR", "Arms", { HEARTH })
    input.actions[25] = { kind = "spell", name = "Bloodrage" }
    input.actions[61] = { kind = "macro", name = "My Macro" }
    local result = Layout.Propose(input)
    expect(sideItems(result)).to_equal("26=Hearthstone")
    for slot = 1, 120 do
      if input.actions[slot] then
        expect(Layout.Same(result.proposed[slot] or input.actions[slot], input.actions[slot])).to_equal(true)
      end
    end
    expect(promises(input, result)).to_equal("ok")
    expect(contains(Layout.PreviewText(result, "Arms"), "  Bar 4 button 2: empty -> Hearthstone (item)")).to_equal(true)
  end)

  it("places no mount the character does not know, nor one of the other faction", function()
    expect(sideItems(Layout.Propose(itemInput("WARRIOR", "Arms", {})))).to_equal("")
    expect(sideItems(Layout.Propose(itemInput("WARRIOR", "Arms", {}, { mounts = { HORSE } })))).to_equal("")
    expect(
      sideItems(
        Layout.Propose(itemInput("WARRIOR", "Arms", {}, { mounts = { { id = 9, name = "Hidden", usable = false } } }))
      )
    ).to_equal("")
  end)

  it("gives the Horde its Kodo and the Alliance its horse, each on Bar 4 button 1", function()
    local both = { HORSE, KODO }
    local horde = Layout.Propose(itemInput("WARRIOR", "Arms", {}, { mounts = both }))
    local alliance = Layout.Propose(itemInput("WARRIOR", "Arms", {}, { mounts = both, faction = "Alliance" }))
    expect(sideItems(horde)).to_equal("25=Gray Kodo")
    expect(sideItems(alliance)).to_equal("25=Brown Horse")
    expect(contains(Layout.PreviewText(horde, "Arms"), "  Bar 4 button 1: empty -> Gray Kodo (mount)")).to_equal(true)
  end)

  it("places no potion with none in the bags, and the strongest one the level can use when there are", function()
    expect(sideItems(Layout.Propose(itemInput("MAGE", "Frost", { HEARTH })))).to_equal("25=Hearthstone")
    local bags = {
      { id = 13446, name = "Major Healing Potion", minLevel = 45 },
      { id = 858, name = "Lesser Healing Potion", minLevel = 3 },
      { id = 929, name = "Healing Potion", minLevel = 12 },
    }
    expect(sideItems(Layout.Propose(itemInput("MAGE", "Frost", bags)))).to_equal("49=Healing Potion")
  end)

  it("names the item that finds no empty slot on its bars", function()
    local input = itemInput("ROGUE", "Combat", { HEARTH }, { mounts = { KODO } })
    for slot = 25, 35 do
      input.actions[slot] = { kind = "macro", name = "M" .. slot }
    end
    for slot = 61, 72 do
      input.actions[slot] = { kind = "macro", name = "N" .. slot }
    end
    local result = Layout.Propose(input)
    expect(sideItems(result)).to_equal("36=Hearthstone")
    expect(
      has(
        listed(result),
        function(l) return l == "Gray Kodo: no empty slot on Bar 4 (right) or Bar 2 (bottom left)" end
      )
    ).to_equal(true)
    expect(
      contains(
        Layout.PreviewText(result, "Combat"),
        "Not placed: Gray Kodo (no empty slot on Bar 4 (right) or Bar 2 (bottom left))"
      )
    ).to_equal(true)
  end)

  it("takes Bar 2 from its last button once the group's own bar is full", function()
    local input = itemInput("PRIEST", "Shadow", { LINEN })
    for slot = 49, 60 do
      input.actions[slot] = { kind = "macro", name = "M" .. slot }
    end
    expect(sideItems(Layout.Propose(input))).to_equal("72=Linen Bandage")
  end)

  it(
    "places nothing already on a bar: the Hearthstone on the main bar, a mount, a weaker potion of the same list",
    function()
      local input = itemInput(
        "MAGE",
        "Frost",
        { HEARTH, { id = 929, name = "Healing Potion", minLevel = 12 } },
        { mounts = { KODO } }
      )
      input.actions[9] = { kind = "item", id = 6948, name = "Hearthstone" }
      input.actions[40] = { kind = "summonmount", id = 14, name = "Black Wolf" }
      input.actions[50] = { kind = "item", id = 858, name = "Lesser Healing Potion" }
      local result = Layout.Propose(input)
      expect(sideItems(result)).to_equal("")
      expect(has(result.changes, function(c) return c.slot >= 25 and c.slot <= 72 end)).to_equal(false)
    end
  )

  it("leaves a potion to TAUR_Panic and a bandage to TAUR_Bandage when they exist, and says so", function()
    local input = itemInput("DRUID", "Feral (Damage)", { LINEN, { id = 929, name = "Healing Potion", minLevel = 12 } })
    input.macros.TAUR_Panic, input.macros.TAUR_Bandage = true, true
    local result = Layout.Propose(input)
    expect(sideItems(result)).to_equal("")
    expect(
      contains(
        Layout.PreviewText(result, "Feral"),
        "Left to the TAUR macro that uses it: Healing Potion (TAUR_Panic), Linen Bandage (TAUR_Bandage)"
      )
    ).to_equal(true)
  end)

  it("places the highest-level food and drink, a Refreshment once for both, and each engineering device", function()
    local foods = {
      { id = 4540, name = "Tough Hunk of Bread", minLevel = 1, spell = "Food" },
      { id = 4541, name = "Freshly Baked Bread", minLevel = 15, spell = "Food" },
      { id = 1179, name = "Ice Cold Milk", minLevel = 15, spell = "Drink" },
      { id = 4384, name = "Explosive Sheep", minLevel = 0 },
      { id = 18232, name = "Field Repair Bot 74A", minLevel = 0 },
    }
    expect(sideItems(Layout.Propose(itemInput("WARRIOR", "Arms", foods)))).to_equal(
      "37=Field Repair Bot 74A,38=Explosive Sheep,49=Freshly Baked Bread,50=Ice Cold Milk"
    )
    local refresh = { { id = 900001, name = "Conjured Refreshment", minLevel = 5, spell = "Refreshment" } }
    expect(sideItems(Layout.Propose(itemInput("WARRIOR", "Arms", refresh)))).to_equal("49=Conjured Refreshment")
  end)

  it(
    "puts the Hearthstone and a bandage on the same buttons for every class, applies, undoes and keeps on a second preview",
    function()
      for _, c in ipairs({
        { "DRUID", "Feral (Damage)" },
        { "WARRIOR", "Arms" },
        { "MAGE", "Frost" },
        { "ROGUE", "Combat" },
        { "PRIEST", "Shadow" },
      }) do
        local input = itemInput(c[1], c[2], { HEARTH, LINEN })
        local result = Layout.Propose(input)
        expect(c[1] .. ": " .. sideItems(result)).to_equal(c[1] .. ": 25=Hearthstone,49=Linen Bandage")
        expect(c[1] .. ": " .. tableVerdict(input, result)).to_equal(c[1] .. ": ok")
      end
    end
  )

  it("proposes no item with fillItems off", function()
    local input = itemInput("WARRIOR", "Arms", { HEARTH, LINEN }, { mounts = { KODO } })
    input.fillItems = false
    expect(sideItems(Layout.Propose(input))).to_equal("")
  end)
end)
