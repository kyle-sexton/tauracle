-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/CombatSetup/Options.lua
-- loads: addon/Tauracle/Features/CombatSetup/Service.lua
-- loads: addon/Tauracle/Features/CombatSetup/Setup.lua
-- loads: tests/lua/support/CombatSetup.lua
-- json: data/research/bar-roles.json __roles

local ns = __addon_ns
local api = ns.ClientApi
local CS, TestCombatSetup = Tauracle.CombatSetup, ns.TestCombatSetup
local game, reset, MACROS = TestCombatSetup.game, TestCombatSetup.reset, TestCombatSetup.MACROS
local usePlan, PANIC, HEAL = TestCombatSetup.usePlan, TestCombatSetup.PANIC, TestCombatSetup.HEAL
local MANA = TestCombatSetup.MANA
ns.GeneratedPlan = { barRoles = __roles }

describe("Combat setup templates", function()
  it("resolves {spellId} to the client's spell name and {form:spellId} to the form's stance-bar index", function()
    local env = { spellName = api.SpellName, formIndex = api.FormIndex }
    expect(CS.Resolve(MACROS[1].body, env)).to_equal("#showtooltip\n/startattack\n/cast [stealth] Shred; Claw")
    expect(CS.Resolve(MACROS[4].body, env)).to_equal("/cast [noform:2] !Cat Form\n/cast [form:2] Dash")
  end)

  it(
    "picks the first known spell of a choice, the first item the bags hold, and drops a line whose optional token has none",
    function()
      local known, count = { [1079] = true }, { [858] = 2, [1251] = 5 }
      local names = { [1079] = "Rip", [1328618] = "Ferocious Bite", [20549] = "War Stomp" }
      local env = {
        known = function(id) return known[id] == true end,
        spellName = function(id) return names[id] end,
        formIndex = function() return 3 end,
        itemCount = function(id) return count[id] or 0 end,
        itemName = function(id) return "item" .. id end,
      }
      expect(CS.Resolve("/cast {1328618|1079}", env)).to_equal("/cast Rip")
      known[1328618] = true
      expect(CS.Resolve("/cast {1328618|1079}", env)).to_equal("/cast Ferocious Bite")
      local panic =
        "#showtooltip\n/use [combat] {?item:929|858|118}\n/cast [combat] {?20549}\n/use [nocombat] {?item:2581|1251}"
      expect(CS.Resolve(panic, env)).to_equal("#showtooltip\n/use [combat] item858\n/use [nocombat] item1251")
      known[20549], count[858], count[1251] = true, 0, 0
      expect(CS.Resolve(panic, env)).to_equal("#showtooltip\n/cast [combat] War Stomp")
      known[20549] = nil
      expect({ CS.Resolve(panic, env) }).to_equal({ nil, "nothing" })
      expect({ CS.Resolve("/cast {5221|1082}", env) }).to_equal({ nil, 5221 })
      local wanted, skipped = CS.Wanted({ { name = "TAUR_Panic", role = "utility", learnedAt = 1, body = panic } }, env)
      expect(#wanted).to_equal(0)
      expect(skipped[1].reason).to_equal("nothing to use")
    end
  )

  it("gives nil and the id when a name is not loaded yet", function()
    local body, missing = CS.Resolve("/cast {999}", { spellName = api.SpellName, formIndex = api.FormIndex })
    expect(body).to_be_nil()
    expect(missing).to_equal(999)
  end)

  it("wants only macros at or below the level whose spells are all known", function()
    local wanted, skipped =
      CS.Wanted(MACROS, { level = 22, known = api.KnowsSpell, spellName = api.SpellName, formIndex = api.FormIndex })
    expect(#wanted).to_equal(2)
    expect(wanted[1].name).to_equal("TAUR_Builder")
    expect(wanted[2].name).to_equal("TAUR_Finisher")
    expect(skipped[1].name).to_equal("TAUR_Bite")
    expect(skipped[1].reason).to_equal("level 24")
  end)

  it("diffs against the current macros: create the new, edit a changed body, leave an equal one", function()
    local wanted = { { name = "TAUR_A", body = "a" }, { name = "TAUR_B", body = "b" }, { name = "TAUR_C", body = "c" } }
    local diff = CS.Diff(wanted, { TAUR_A = "a", TAUR_B = "old" }, 18)
    expect(diff.unchanged).to_equal(1)
    expect(#diff.edit).to_equal(1)
    expect(diff.edit[1].name).to_equal("TAUR_B")
    expect(#diff.create).to_equal(1)
    expect(diff.create[1].name).to_equal("TAUR_C")
  end)

  it("never creates more than the free per-character slots", function()
    local wanted = { { name = "TAUR_A", body = "a" }, { name = "TAUR_B", body = "b" } }
    local diff = CS.Diff(wanted, {}, 1)
    expect(#diff.create).to_equal(1)
    expect(diff.full[1]).to_equal("TAUR_B")
  end)

  local SHARED =
    { "Main bar 1", "Bar page 2 button 2", "Bar 4 button 3", "Bar 5 button 4", "Bar 3 button 5", "Bar 2 button 6" }
  local NONE = { "Bar page 7 button 7", "Bar page 8 button 8", "Bar page 9 button 9", "Bar page 10 button 10" }
  local LABELS = {
    DRUID = { "Cat Form bar 7", "Prowl bar 8", "Bear Form bar 9", "Moonkin bar 10" },
    WARRIOR = { "Battle Stance bar 7", "Defensive Stance bar 8", "Berserker Stance bar 9", "Bar page 10 button 10" },
    ROGUE = { "Stealth bar 7", "Bar page 8 button 8", "Bar page 9 button 9", "Bar page 10 button 10" },
    PRIEST = NONE,
    MAGE = NONE,
    HUNTER = NONE,
    PALADIN = NONE,
    SHAMAN = NONE,
    WARLOCK = NONE,
    UNLISTED = NONE,
  }
  for _, class in ipairs({
    "DRUID",
    "WARRIOR",
    "ROGUE",
    "PRIEST",
    "MAGE",
    "HUNTER",
    "PALADIN",
    "SHAMAN",
    "WARLOCK",
    "UNLISTED",
  }) do
    it("names each page's slots as the bars show them for a " .. class, function()
      local pages = CS.ClassPages(__roles, class)
      for page = 1, 10 do
        local want = page <= 6 and SHARED[page] or LABELS[class][page - 6]
        expect(CS.SlotLabel((page - 1) * 12 + page, pages)).to_equal(want)
      end
    end)
  end

  it("names a form page's slot neutrally without the class's pages, and the last slot of a page", function()
    expect(CS.SlotLabel(73)).to_equal("Bar page 7 button 1")
    expect(CS.SlotLabel(120, CS.ClassPages(__roles, "DRUID"))).to_equal("Moonkin bar 12")
    expect(CS.ClassPages(nil, "DRUID")).to_equal({})
    expect(CS.KeyLabel("BUTTON4")).to_equal("Side mouse button 4")
  end)

  it("counts auto attack as covered by a macro with /startattack, and says which macro covers what", function()
    local covered, by = CS.Covered({
      { name = "TAUR_Attack", body = "#showtooltip\n/startattack\n/cast {1082}" },
      { name = "TAUR_Heal", body = "/cast {5176}" },
    }, api.SpellName)
    expect(covered.Attack).to_equal(true)
    expect(by.TAUR_Attack).to_equal({ Attack = true, Claw = true })
    expect(by.TAUR_Heal).to_equal({ Wrath = true })
  end)

  it("undoes only the slots the setup changed that nobody changed since, and names what it cannot place", function()
    local before = {
      [1] = { kind = "spell", id = 1082, name = "Claw" },
      [2] = { kind = "flyout", id = 9, name = "Portals" },
      [3] = { kind = "spell", id = 1822, name = "Rake" },
      [5] = { kind = "item", id = 4540, name = "Bread" },
    }
    local after = {
      [1] = { kind = "macro", name = "TAUR_Builder" },
      [2] = { kind = "macro", name = "TAUR_Finisher" },
      [3] = { kind = "macro", name = "TAUR_Bite" },
      [5] = { kind = "item", id = 4540, name = "Bread" },
      [61] = { kind = "spell", id = 1822, name = "Rake" },
    }
    local now = {
      [1] = after[1],
      [2] = after[2],
      [3] = { kind = "spell", id = 5221, name = "Shred" },
      [5] = after[5],
      [61] = after[61],
    }
    local out = CS.Restore(before, after, function(slot) return now[slot] end)
    expect(out.clears).to_equal({ 1, 61 })
    expect(out.places).to_equal({ { slot = 1, action = before[1] } })
    expect(out.changed).to_equal({ 3 })
    expect(out.skipped).to_equal({ { slot = 2, name = "Portals" } })
  end)

  it(
    "undoes only the key bindings the setup changed that nobody changed since, unbinding a key that was free",
    function()
      local before = { BUTTON3 = "", BUTTON4 = "MOVEFORWARD", BUTTON5 = "MACRO TAUR_Heal" }
      local after = { BUTTON3 = "INTERACTTARGET", BUTTON4 = "MACRO TAUR_Heal", BUTTON5 = "" }
      local now = { BUTTON3 = "INTERACTTARGET", BUTTON4 = "TOGGLEAUTORUN", BUTTON5 = "" }
      local out = CS.RestoreBindings(before, after, function(key) return now[key] or "" end)
      expect(out.clears).to_equal({ "BUTTON3" })
      expect(out.sets).to_equal({ { key = "BUTTON5", command = "MACRO TAUR_Heal" } })
      expect(out.changed).to_equal({ "BUTTON4" })
    end
  )

  local WAS, SET, PLAYER =
    { autoLootDefault = "0", SoftTargetInteract = "1" },
    { autoLootDefault = "1", SoftTargetInteract = "3" },
    { autoLootDefault = "0", SoftTargetInteract = "2" }
  for _, name in ipairs({ "autoLootDefault", "SoftTargetInteract" }) do
    for _, changed in ipairs({ true, false }) do
      for _, since in ipairs({ false, true }) do
        it(
          string.format(
            "undoes loot CVar %s: setup changed it %s, player changed it since %s",
            name,
            tostring(changed),
            tostring(since)
          ),
          function()
            local before, after = {}, {}
            if changed then
              before[name], after[name] = WAS[name], SET[name]
            end
            local now = since and PLAYER[name] or (changed and SET[name] or WAS[name])
            local out = CS.RestoreLoot(before, after, function(n) return n == name and now or nil end)
            if changed and not since then
              expect(out.sets).to_equal({ { name = name, value = WAS[name] } })
            else
              expect(out.sets).to_equal({})
            end
            expect(out.changed).to_equal((changed and since) and { name } or {})
          end
        )
      end
    end
  end

  it("reads what a food or drink restores from its tooltip", function()
    local food = CS.Restores(
      "Moist Cornbread\nRequires Level 15\nUse: Restores 243.6 health over 21 sec. Must remain seated while eating."
    )
    expect(food.health).to_equal(243.6)
    expect(food.mana).to_be_nil()
    expect(food.eat).to_equal(true)
    local drink = CS.Restores("Use: Restores 1,344 mana over 30 sec. Must remain seated while drinking.")
    expect(drink.mana).to_equal(1344)
    expect(drink.drink).to_equal(true)
    local both = CS.Restores("Use: Restores 2148 health and 4410 mana over 30 sec. Must remain seated while eating.")
    expect(both.health).to_equal(2148)
    expect(both.mana).to_equal(4410)
  end)

  it(
    "picks the smallest food that covers the health missing, else the strongest; the lowest-level while health is hidden",
    function()
      local items = {
        {
          id = 4540,
          name = "Tough Hunk of Bread",
          minLevel = 1,
          spell = "Food",
          text = "Use: Restores 61.2 health over 18 sec.",
        },
        {
          id = 4542,
          name = "Moist Cornbread",
          minLevel = 15,
          spell = "Food",
          text = "Use: Restores 243.6 health over 21 sec.",
        },
        {
          id = 4599,
          name = "Cured Ham Steak",
          minLevel = 35,
          spell = "Food",
          text = "Use: Restores 1392 health over 27 sec.",
        },
        {
          id = 4541,
          name = "Freshly Baked Bread",
          minLevel = 5,
          spell = "Food",
          text = "Use: Restores 243.6 health over 21 sec.",
        },
        {
          id = 1179,
          name = "Ice Cold Milk",
          minLevel = 15,
          text = "Use: Restores 835.2 mana over 24 sec. Must remain seated while drinking.",
        },
        {
          id = 159,
          name = "Refreshing Spring Water",
          minLevel = 1,
          spell = "Drink",
          text = "Use: Restores 151.2 mana over 18 sec.",
        },
      }
      local env = {
        level = 22,
        consumables = function() return items end,
        known = function() return true end,
        missing = { food = 50, drink = 500 },
      }
      local eat = "/use [nocombat] {?food:4540}\n/use [nocombat] {?drink:159}"
      expect(CS.Resolve(eat, env)).to_equal("/use [nocombat] Tough Hunk of Bread\n/use [nocombat] Ice Cold Milk")
      env.missing = { food = 200, drink = 100 }
      expect(CS.Resolve(eat, env)).to_equal(
        "/use [nocombat] Freshly Baked Bread\n/use [nocombat] Refreshing Spring Water"
      )
      env.missing = { food = 5000, drink = 5000 }
      env.chosen = {}
      expect(CS.Resolve(eat, env)).to_equal("/use [nocombat] Freshly Baked Bread\n/use [nocombat] Ice Cold Milk")
      expect(env.chosen.drink.restore).to_equal(835.2)
      env.missing = nil
      expect(CS.Resolve(eat, env)).to_equal(
        "/use [nocombat] Tough Hunk of Bread\n/use [nocombat] Refreshing Spring Water"
      )
    end
  )

  it(
    "eats any food the bags hold, listed or not: by its use spell, else by the vendored food and drink lists",
    function()
      local items = {
        { id = 787, name = "Slitherskin Mackerel", minLevel = 5, spell = "Food" },
        { id = 1205, name = "Melon Juice", minLevel = 15 },
        { id = 118, name = "Minor Healing Potion", minLevel = 1, spell = "Healing Potion" },
        { id = 1251, name = "Linen Bandage", minLevel = 1, spell = "First Aid" },
      }
      local env = {
        level = 24,
        consumables = function() return items end,
        known = function() return true end,
        supplies = { food = { 4540, 787 }, drink = { 159, 1205 } },
      }
      local eat = "/use [nocombat] {?food:4540}\n/use [nocombat] {?drink:159}"
      expect(CS.Resolve(eat, env)).to_equal("/use [nocombat] Slitherskin Mackerel\n/use [nocombat] Melon Juice")
      items[1].spell = nil
      expect(CS.Resolve(eat, env)).to_equal("/use [nocombat] Slitherskin Mackerel\n/use [nocombat] Melon Juice")
      table.remove(items, 1)
      table.remove(items, 1)
      local body, why = CS.Resolve(eat, env)
      expect(body).to_be_nil()
      expect(why).to_equal("nothing")
    end
  )

  it(
    "shows the food it eats, else the drink it drinks, else its done icon; never an unloaded item's question mark",
    function()
      local icons = { [4540] = 1001, [159] = 1002 }
      local eat = {
        name = "TAUR_EatDrink",
        learnedAt = 1,
        icon = "INV_Misc_Food_11",
        doneIcon = "Spell_Holy_Renew",
        body = "/use [nocombat] {?food:4540}\n/use [nocombat] {?drink:159}",
      }
      local env = {
        level = 22,
        known = function() return true end,
        itemIcon = function(id) return icons[id] or 134400 end,
        consumables = function()
          return {
            { id = 4540, name = "Tough Hunk of Bread", minLevel = 1, spell = "Food" },
            { id = 159, name = "Refreshing Spring Water", minLevel = 1, spell = "Drink" },
          }
        end,
      }
      local function shown(food, drink)
        env.sated = { food = food, drink = drink }
        local wanted = CS.Wanted({ eat }, env)
        return wanted[1].icon, wanted[1].body
      end
      expect(shown(false, false)).to_equal(1001)
      expect(shown(false, true)).to_equal(1001)
      expect(shown(true, false)).to_equal(1002)
      local icon, body = shown(true, true)
      expect(icon).to_equal("Spell_Holy_Renew")
      expect(body).to_equal(CS.NOTHING_TO_EAT)
      icons[4540] = nil
      expect(shown(false, false)).to_equal("INV_Misc_Food_11")
      env.itemIcon = nil
      expect(shown(true, false)).to_equal("INV_Misc_Food_11")
      expect(
        CS.Wanted(
          { { name = "TAUR_X", learnedAt = 1, icon = "INV_Potion_54", body = "/cast {1082}" } },
          { level = 22, known = function() return true end, spellName = api.SpellName }
        )[1].icon
      ).to_equal("INV_Potion_54")
    end
  )

  it("reads what a potion restores, the top of its range, and nothing for food or drink", function()
    expect(CS.PotionRestores("Use: Restores 140 to 180 health.")).to_equal({ health = 180 })
    expect(CS.PotionRestores("Use: Restores 1,050 to 1,750 mana.")).to_equal({ mana = 1750 })
    expect(CS.PotionRestores("Use: Instantly restores 100 health.")).to_equal({ health = 100 })
    expect(CS.PotionRestores("Use: Restores 61.2 health over 18 sec. Must remain seated while eating.")).to_equal({})
    expect(CS.PotionRestores(nil)).to_equal({})
  end)

  local function panic(bags, icons)
    local wanted = CS.Wanted({ PANIC }, {
      level = 22,
      known = function() return true end,
      consumables = function() return bags end,
      itemIcon = function(id) return (icons or {})[id] or 134400 end,
    })
    return wanted[1] and wanted[1].body, wanted[1] and wanted[1].icon
  end

  it("uses the strongest healing potion it can use, and with shift the strongest mana potion, listed or not", function()
    local bags = {
      { id = 118, name = "Minor Healing Potion", minLevel = 1, text = "Use: Restores 70 to 90 health." },
      { id = 77001, name = "Forever Healing Tonic", minLevel = 15, text = "Use: Restores 400 to 500 health." },
      { id = 3928, name = "Superior Healing Potion", minLevel = 35, text = "Use: Restores 700 to 900 health." },
      { id = 2455, name = "Minor Mana Potion", minLevel = 5, text = "Use: Restores 140 to 180 mana." },
      {
        id = 4540,
        name = "Tough Hunk of Bread",
        minLevel = 1,
        spell = "Food",
        text = "Use: Restores 61.2 health over 18 sec. Must remain seated while eating.",
      },
    }
    local body, icon = panic(bags, { [77001] = 2001, [2455] = 2002 })
    expect(body).to_equal("/use [mod:shift] Minor Mana Potion\n/use [nomod:shift] Forever Healing Tonic")
    expect(icon).to_equal(2001)
    body = panic({
      { id = 118, name = "Minor Healing Potion", minLevel = 1 },
      { id = 858, name = "Lesser Healing Potion", minLevel = 3 },
    })
    expect(body).to_equal("/use [nomod:shift] Lesser Healing Potion")
  end)

  it(
    "shows the healing potion it uses, else the mana potion, else the coin with a do-nothing line; never the question mark",
    function()
      local _, icon = panic({ HEAL, MANA }, { [118] = 3001, [2455] = 3002 })
      expect(icon).to_equal(3001)
      local body
      body, icon = panic({ MANA }, { [2455] = 3002 })
      expect(body).to_equal("/use [mod:shift] Minor Mana Potion")
      expect(icon).to_equal(3002)
      _, icon = panic({ MANA }, {})
      expect(icon).to_equal("INV_Potion_54")
      body, icon = panic({}, {})
      expect(body).to_equal(CS.NO_POTION)
      expect(icon).to_equal("INV_Misc_Coin_02")
    end
  )

  it(
    "names the potion to buy for the level and the nearest vendor on this map that sells it, or says why none",
    function()
      local items = {
        [929] = { name = "Healing Potion", requiredLevel = 12, vendors = { 10, 11 } },
        [858] = { name = "Lesser Healing Potion", requiredLevel = 3, vendors = { 12 } },
        [118] = { name = "Minor Healing Potion", requiredLevel = 1, vendors = {} },
      }
      local npcs = {
        [10] = { name = "Far Away", friendly = "AH", points = { { uiMapId = 1, x = 0.9, y = 0.9 } } },
        [11] = {
          name = "Near By",
          friendly = "H",
          points = { { uiMapId = 1, x = 0.5, y = 0.5 }, { uiMapId = 2, x = 0.1, y = 0.1 } },
        },
        [12] = { name = "Alliance Only", friendly = "A", points = { { uiMapId = 1, x = 0.4, y = 0.4 } } },
      }
      local env = {
        level = 22,
        faction = "Horde",
        here = { uiMapId = 1, x = 0.45, y = 0.45 },
        vendors = function(id) return items[id] end,
        npc = function(id) return npcs[id] end,
      }
      local listed = "13446|3928|1710|929|858|118"
      expect(CS.BuyLine(listed, env)).to_equal(
        "No healing potion in your bags: buy Healing Potion from Near By (50.0, 50.0)."
      )
      env.here = { uiMapId = 3, x = 0.5, y = 0.5 }
      expect(CS.BuyLine(listed, env)).to_equal(
        "No healing potion in your bags: buy Healing Potion; no vendor on this map sells it."
      )
      env.level = 5
      expect(CS.BuyLine(listed, env)).to_equal(
        "No healing potion in your bags: buy Lesser Healing Potion; no vendor in the data sells it (alchemists make it)."
      )
      env.level = 2
      expect(CS.BuyLine(listed, env)).to_equal(
        "No healing potion in your bags: buy Minor Healing Potion; no vendor in the data sells it (alchemists make it)."
      )
      env.vendors = nil
      expect(CS.BuyLine(listed, env)).to_equal(
        "No healing potion in your bags: buy one; QuestieDB is not loaded, so no vendor is named."
      )
    end
  )

  it(
    "casts a self-only buff on you alone, the group buff on your party, and shows the icon of the buff it casts",
    function()
      local names = { [1243] = "Power Word: Fortitude", [588] = "Inner Fire" }
      local wears = { player = { ["Power Word: Fortitude"] = true }, party1 = {} }
      local env = {
        known = function(id) return names[id] ~= nil end,
        spellName = function(id) return names[id] end,
        units = function() return { "player", "party1" } end,
        hasAura = function(unit, list) return wears[unit][list[1]] == true end,
      }
      local buffs = { { spells = { 1243 }, names = { 1243 } }, { self = true, spells = { 588 }, names = { 588 } } }
      local line, why, id = CS.NextBuff(buffs, env)
      expect(line).to_equal("[@player] Inner Fire")
      expect(id).to_equal(588)
      wears.player["Inner Fire"] = true
      line, why, id = CS.NextBuff(buffs, env)
      expect(line).to_equal("[@party1] Power Word: Fortitude")
      expect(id).to_equal(1243)
      wears.party1["Power Word: Fortitude"] = true
      line, why = CS.NextBuff(buffs, env)
      expect(line).to_equal(nil)
      expect(why).to_equal("buffed")
      local buff = { name = "TAUR_Buff", learnedAt = 1, icon = "Spell_Nature_Regeneration", body = "/cast {buff}" }
      local wanted = CS.Wanted({ buff }, {
        level = 12,
        known = env.known,
        spellName = env.spellName,
        buff = { line = "[@player] Inner Fire", id = 588 },
        spellIcon = function(spell) return spell == 588 and 135926 or 134400 end,
      })
      expect(wanted[1].body).to_equal("/cast [@player] Inner Fire")
      expect(wanted[1].icon).to_equal(135926)
      wanted = CS.Wanted({ buff }, {
        level = 12,
        known = env.known,
        spellName = env.spellName,
        buff = { line = "[@player] Inner Fire", id = 588 },
        spellIcon = function() return 134400 end,
      })
      expect(wanted[1].icon).to_equal("Spell_Nature_Regeneration")
    end
  )
end)

describe("Food and potions resolved together", function()
  local EATS = { name = "TAUR_EatDrink", learnedAt = 1, bar = 12, body = "/use {?food:4540}\n/use {?drink:159}" }
  local POTION = {
    name = "TAUR_Panic",
    learnedAt = 1,
    bar = false,
    body = "/use [mod:shift] {?mpotion:2455}\n/use [nomod:shift] {?hpotion:118}",
  }
  local BAGS = {
    { id = 4540, name = "Bread", minLevel = 1, spell = "Food" },
    { id = 159, name = "Water", minLevel = 1, spell = "Drink" },
    { id = 118, name = "Healing Potion", minLevel = 1 },
    { id = 2455, name = "Mana Potion", minLevel = 1 },
  }

  it("names all four in one read of the plan's macros", function()
    reset()
    game.bags = BAGS
    usePlan({ EATS, POTION })
    local wanted = CS:Read().wanted
    expect({ wanted[1].body, wanted[2].body }).to_equal({
      "/use Bread\n/use Water",
      "/use [mod:shift] Mana Potion\n/use [nomod:shift] Healing Potion",
    })
  end)

  it("tells which potion to buy only while the plan has TAUR_Panic and the bags hold no potion", function()
    expect(CS:PotionSections()).to_equal({})
    game.bags = {}
    expect(CS:PotionSections()).to_equal({
      {
        title = "Potions",
        lines = {
          "No healing potion in your bags: buy one; QuestieDB is not loaded, so no vendor is named.",
        },
      },
    })
    usePlan({ EATS })
    expect(CS:PotionSections()).to_equal({})
  end)
end)
