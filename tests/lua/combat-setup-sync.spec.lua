-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/CombatSetup/Options.lua
-- loads: addon/Tauracle/Display/Dialog.lua
-- loads: addon/Tauracle/Features/CombatSetup/Service.lua
-- loads: addon/Tauracle/Features/CombatSetup/Confirm.lua
-- loads: addon/Tauracle/Features/CombatSetup/Setup.lua
-- loads: tests/lua/support/CombatSetup.lua
-- json: data/research/bar-roles.json __roles

local ns = __addon_ns
local api = ns.ClientApi
local CS, TestCombatSetup = Tauracle.CombatSetup, ns.TestCombatSetup
local game, MACROS, usePlan = TestCombatSetup.game, TestCombatSetup.MACROS, TestCombatSetup.usePlan
local withMacro, PANIC, HEAL = TestCombatSetup.withMacro, TestCombatSetup.PANIC, TestCombatSetup.HEAL
local MANA, last, countOf = TestCombatSetup.MANA, TestCombatSetup.last, TestCombatSetup.countOf
local setupDialog, click = TestCombatSetup.setupDialog, TestCombatSetup.click
local hideDialogs, has = TestCombatSetup.hideDialogs, TestCombatSetup.has
ns.GeneratedPlan = { barRoles = __roles }
ns.Facade:Register("Window", {})
game.level, game.known[1328618], game.known[1850] = 26, true, true
CS:Offer("login")
click("TauracleCombatSetup", "Set up")
click("TauracleLootSettings", "Turn on")

describe("TAUR_EatDrink follows health and mana", function()
  local EAT = {
    name = "TAUR_EatDrink",
    was = "TAUR_Eat",
    role = "utility",
    learnedAt = 1,
    bar = 12,
    icon = "INV_Misc_Food_11",
    doneIcon = "Spell_Holy_Renew",
    body = "/use [nocombat] {?food:4540}\n/use [nocombat] {?drink:159}",
  }
  local FOOD, DRINK = "/use [nocombat] Tough Hunk of Bread", "/use [nocombat] Refreshing Spring Water"
  local NOTHING = "# Tauracle: nothing to eat or drink now"
  local after, now, timers = api.After, api.Now, {}
  local clock = 100
  local function tick(seconds)
    local stop = clock + seconds
    while true do
      table.sort(timers, function(a, b) return a.at < b.at end)
      local t = timers[1]
      if not t or t.at > stop then break end
      table.remove(timers, 1)
      clock = t.at
      t.fn()
    end
    clock = stop
  end
  local function vitals(health, mana, maxMana)
    game.health, game.mana, game.maxMana = health, mana, maxMana
    ns.Events:Dispatch("UNIT_HEALTH", "player")
    tick(1)
  end

  it("renames TAUR_Eat in place, keeping its bar slot, and eats and drinks when both are down", function()
    api.After = function(seconds, fn) timers[#timers + 1] = { at = clock + seconds, fn = fn } end
    api.Now = function() return clock end
    usePlan(withMacro(EAT))
    game.bags = {
      { id = 4540, name = "Tough Hunk of Bread", minLevel = 1, spell = "Food" },
      { id = 159, name = "Refreshing Spring Water", minLevel = 1, spell = "Drink" },
    }
    game.itemIcons = { [4540] = 1001, [159] = 1002 }
    game.macros.TAUR_Eat, game.free, game.slots[12] = "/cast Old", game.free - 1, "TAUR_Eat"
    TauracleCharacter.combatSetup.icons.TAUR_Eat = "INV_Misc_Food_11"
    local errors = api.ErrorCount()
    CS:Offer("login")
    expect(game.macros.TAUR_Eat).to_be_nil()
    expect(game.slots[12]).to_equal("TAUR_EatDrink")
    expect(setupDialog().shown).to_equal(false)
    vitals(50, 50)
    expect(game.macros.TAUR_EatDrink).to_equal(FOOD .. "\n" .. DRINK)
    expect(game.icons.TAUR_EatDrink).to_equal(1001)
    expect(api.ErrorCount()).to_equal(errors)
  end)

  it("only eats when only health is down, a class without mana included", function()
    vitals(50, 100)
    expect(game.macros.TAUR_EatDrink).to_equal(FOOD)
    expect(last("combat-setup").subject).to_equal("vitals")
    expect(last("combat-setup").data.health).to_equal("read")
    vitals(50, 0, 0)
    expect(game.macros.TAUR_EatDrink).to_equal(FOOD)
  end)

  it("reads the macros only when what is needed changes, not at each health change", function()
    local macros, reads = api.Macros, 0
    api.Macros = function()
      reads = reads + 1
      return macros()
    end
    vitals(60, 100)
    vitals(70, 100)
    api.Macros = macros
    expect(reads).to_equal(0)
    expect(game.macros.TAUR_EatDrink).to_equal(FOOD)
  end)

  it("only drinks when only mana is down, read as mana in any form (power type 0)", function()
    game.health, game.mana, game.maxMana = 100, 40, 100
    ns.Events:Dispatch("UNIT_POWER_UPDATE", "player", "MANA")
    tick(1)
    expect(game.macros.TAUR_EatDrink).to_equal(DRINK)
    expect(game.icons.TAUR_EatDrink).to_equal(1002)
  end)

  it("does nothing when pressed at full health and mana: a # line the game neither runs nor says", function()
    vitals(100, 96)
    expect(game.macros.TAUR_EatDrink).to_equal(NOTHING)
    expect(game.icons.TAUR_EatDrink).to_equal("Spell_Holy_Renew")
    vitals(50, 100)
    expect(game.icons.TAUR_EatDrink).to_equal(1001)
    vitals(100, 96)
  end)

  it(
    "while the game hides health (Forever, out of combat too), eats while health still changes and stops once it holds still",
    function()
      game.healthHidden = true
      game.mana = 100
      ns.Events:Dispatch("UNIT_HEALTH", "player")
      tick(1)
      expect(game.macros.TAUR_EatDrink).to_equal(FOOD)
      expect(last("combat-setup").data.health).to_equal("events")
      tick(2)
      ns.Events:Dispatch("UNIT_HEALTH", "player")
      tick(2)
      expect(game.macros.TAUR_EatDrink).to_equal(FOOD)
      tick(10)
      expect(game.macros.TAUR_EatDrink).to_equal(NOTHING)
      game.healthHidden = nil
    end
  )

  it("ends in the sync that finds health still even when its timer runs early (time() counts whole seconds)", function()
    local currentNow, early = api.Now, api.After
    game.healthHidden = true
    api.Now = function() return math.floor(clock) end
    api.After = function(seconds, fn) timers[#timers + 1] = { at = clock + seconds - 0.5, fn = fn } end
    ns.Events:Dispatch("UNIT_HEALTH", "player")
    tick(1)
    expect(game.macros.TAUR_EatDrink).to_equal(FOOD)
    tick(20)
    expect(game.macros.TAUR_EatDrink).to_equal(NOTHING)
    game.healthHidden, api.Now, api.After = nil, currentNow, early
  end)

  it("tries again at the next sync when the edit to stop eating did not take", function()
    local edit = api.EditMacro
    game.healthHidden = true
    ns.Events:Dispatch("UNIT_HEALTH", "player")
    tick(1)
    expect(game.macros.TAUR_EatDrink).to_equal(FOOD)
    api.EditMacro = function() return false end
    tick(10)
    expect(game.macros.TAUR_EatDrink).to_equal(FOOD)
    api.EditMacro = edit
    ns.Events:Dispatch("UNIT_AURA", "player")
    tick(1)
    expect(game.macros.TAUR_EatDrink).to_equal(NOTHING)
    game.healthHidden = nil
  end)

  it(
    "journals a vitals probe at most once a minute while the body eats or drinks, with the last minute's events",
    function()
      game.healthHidden = true
      local function probes()
        local list = {}
        for _, e in ipairs(TauracleJournal.entries) do
          if e.kind == "vitals-probe" then list[#list + 1] = e end
        end
        return list
      end
      tick(61)
      ns.Events:Dispatch("UNIT_HEALTH", "player")
      tick(1)
      ns.Events:Dispatch("UNIT_HEALTH", "player")
      tick(1)
      local list = probes()
      local p = list[#list]
      expect(p.subject).to_equal("minute")
      expect(p.data.healthHidden).to_equal(true)
      expect(p.data.food).to_equal(false)
      expect(p.data.health >= 1).to_equal(true)
      expect(p.data.line).to_equal(FOOD)
      expect(p.data.foodItem).to_equal("Tough Hunk of Bread")
      expect(p.data.foodRestore).to_equal(-1)
      expect(p.data.foodMissing).to_equal("hidden")
      expect(p.data.bags).to_equal("4540:nil:Food:nil/nil,159:nil:Drink:nil/nil")
      local count = #list
      for _ = 1, 5 do
        ns.Events:Dispatch("UNIT_HEALTH", "player")
        tick(1)
      end
      expect(#probes()).to_equal(count)
      tick(70)
      game.healthHidden = nil
    end
  )

  it(
    "while health is hidden, eats from the first health change and stops 8 s after the last of a regeneration's events",
    function()
      game.healthHidden = true
      tick(10)
      ns.Events:Dispatch("UNIT_AURA", "player")
      tick(1)
      expect(game.macros.TAUR_EatDrink).to_equal(NOTHING)
      ns.Events:Dispatch("UNIT_HEALTH", "player")
      tick(1)
      expect(game.macros.TAUR_EatDrink).to_equal(FOOD)
      for _ = 1, 6 do
        tick(1)
        ns.Events:Dispatch("UNIT_HEALTH", "player")
        tick(1)
        expect(game.macros.TAUR_EatDrink).to_equal(FOOD)
      end
      tick(6)
      expect(game.macros.TAUR_EatDrink).to_equal(FOOD)
      tick(2)
      expect(game.macros.TAUR_EatDrink).to_equal(NOTHING)
      game.healthHidden = nil
    end
  )

  it("rewrites nothing in combat, nor for energy, and catches up when combat ends", function()
    game.inCombat = true
    local writes = game.writes
    vitals(30, 30)
    expect(game.writes).to_equal(writes)
    expect(game.macros.TAUR_EatDrink).to_equal(NOTHING)
    game.inCombat = false
    ns.Events:Dispatch("UNIT_POWER_UPDATE", "player", "ENERGY")
    ns.Events:Dispatch("UNIT_HEALTH", "target")
    tick(1)
    expect(game.writes).to_equal(writes)
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    tick(1)
    expect(game.macros.TAUR_EatDrink).to_equal(FOOD .. "\n" .. DRINK)
    tick(30)
    api.After, api.Now = after, now
    game.health, game.mana, game.maxMana, game.bags, game.slots[12], game.itemIcons = nil, nil, nil, nil, nil, nil
    game.macros.TAUR_EatDrink, game.free = nil, game.free + 1
    usePlan()
  end)
end)

describe("TAUR_Buff casts the next missing buff", function()
  local BUFF = {
    name = "TAUR_Buff",
    role = "utility",
    learnedAt = 1,
    bar = 11,
    icon = "Spell_Nature_Regeneration",
    doneIcon = "Achievement_GuildPerk_EverybodysFriend",
    body = "/cancelform [form]\n/cast {buff}",
  }
  local BUFFS = { { spells = { 1126, 5232 }, names = { 1126, 21849 } }, { spells = { 467, 782 }, names = { 467 } } }
  local units, auras, hidden = { "player" }, { player = {} }, {}
  api.BuffUnits = function() return units end
  api.UnitHasAura = function(unit, names)
    if hidden[unit] then return nil end
    for _, name in ipairs(names) do
      if auras[unit] and auras[unit][name] then return true end
    end
    return false
  end
  local spellNames = {
    [1126] = "Mark of the Wild",
    [5232] = "Mark of the Wild",
    [21849] = "Gift of the Wild",
    [467] = "Thorns",
    [782] = "Thorns",
  }
  local spellName, after = api.SpellName, api.After
  local function aura(unit) ns.Events:Dispatch("UNIT_AURA", unit) end

  it("casts Mark of the Wild on you while you lack it, leaving the form first", function()
    api.SpellName = function(id) return spellNames[id] or spellName(id) end
    api.After = function(_, fn) fn() end
    game.known[1126], game.known[5232], game.known[467] = true, true, true
    usePlan(withMacro(BUFF), BUFFS)
    game.macros.TAUR_Buff, game.free = "/cast Old", game.free - 1
    local errors = api.ErrorCount()
    aura("player")
    expect(game.macros.TAUR_Buff).to_equal("/cancelform [form]\n/cast [@player] Mark of the Wild")
    expect(game.icons.TAUR_Buff).to_equal("Spell_Nature_Regeneration")
    expect(api.ErrorCount()).to_equal(errors)
  end)

  it("with your buffs up, casts Thorns on the first party member lacking it", function()
    auras.player = { ["Gift of the Wild"] = true, Thorns = true }
    units[2], auras.party1 = "party1", { ["Mark of the Wild"] = true }
    ns.Events:Dispatch("GROUP_ROSTER_UPDATE")
    expect(game.macros.TAUR_Buff).to_equal("/cancelform [form]\n/cast [@party1] Thorns")
  end)

  it("then the friendly target", function()
    auras.party1.Thorns = true
    units[3], auras.target = "target", { Thorns = true }
    ns.Events:Dispatch("PLAYER_TARGET_CHANGED")
    expect(game.macros.TAUR_Buff).to_equal("/cancelform [form]\n/cast [@target] Mark of the Wild")
  end)

  it("says nothing and shows its done icon when nobody lacks a buff, keeping you in form", function()
    auras.target["Mark of the Wild"] = true
    aura("target")
    expect(game.macros.TAUR_Buff).to_equal("# Tauracle: every buff is up")
    expect(game.icons.TAUR_Buff).to_equal("Achievement_GuildPerk_EverybodysFriend")
  end)

  it("says so, instead of done, when the game hides who has which buff", function()
    hidden.player, hidden.party1, hidden.target = true, true, true
    aura("player")
    expect(game.macros.TAUR_Buff).to_equal("# Tauracle: the game hides the buffs now")
    hidden.player, hidden.party1, hidden.target = nil, nil, nil
  end)

  it("rewrites nothing in combat, and catches up when combat ends", function()
    aura("player")
    expect(game.macros.TAUR_Buff).to_equal("# Tauracle: every buff is up")
    game.inCombat = true
    auras.party1.Thorns = nil
    local writes = game.writes
    aura("party1")
    expect(game.writes).to_equal(writes)
    game.inCombat = false
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    expect(game.macros.TAUR_Buff).to_equal("/cancelform [form]\n/cast [@party1] Thorns")
    api.SpellName, api.After = spellName, after
    game.macros.TAUR_Buff, game.free = nil, game.free + 1
    usePlan()
  end)
end)

describe("TAUR_Panic follows the bags", function()
  local after, sections = api.After, nil
  local function bags(list)
    game.bags = list
    ns.Events:Dispatch("BAG_UPDATE_DELAYED")
  end

  it("is created with a do-nothing line and the coin while the bags hold no potion", function()
    api.After = function(_, fn) fn() end
    usePlan(withMacro(PANIC))
    bags({})
    expect(setupDialog().shown).to_equal(true)
    click("TauracleCombatSetup", "Set up")
    expect(game.macros.TAUR_Panic).to_equal(CS.NO_POTION)
    expect(game.icons.TAUR_Panic).to_equal("INV_Misc_Coin_02")
  end)

  it("uses the healing potion, shift the mana potion, as soon as the bags hold them, out of combat", function()
    game.itemIcons = { [118] = 4001, [2455] = 4002 }
    bags({ HEAL, MANA })
    expect(game.macros.TAUR_Panic).to_equal(
      "/use [mod:shift] Minor Mana Potion\n/use [nomod:shift] Minor Healing Potion"
    )
    expect(game.icons.TAUR_Panic).to_equal(4001)
    game.inCombat = true
    local writes = game.writes
    bags({ MANA })
    expect(game.writes).to_equal(writes)
    game.inCombat = false
    bags({ MANA })
    expect(game.macros.TAUR_Panic).to_equal("/use [mod:shift] Minor Mana Potion")
    expect(game.icons.TAUR_Panic).to_equal(4002)
  end)

  it("goes back to the coin when the last potion is used, and the Now tab names what to buy", function()
    local window = ns.Facade.Window
    window.Extend = function(_, tab, fn)
      if tab == "now" then sections = fn end
    end
    ns.Events:Dispatch("PLAYER_LOGIN")
    expect(#sections()).to_equal(0)
    bags({})
    expect(game.macros.TAUR_Panic).to_equal(CS.NO_POTION)
    expect(game.icons.TAUR_Panic).to_equal("INV_Misc_Coin_02")
    local shown = sections()
    expect(shown[1].title).to_equal("Potions")
    expect(shown[1].lines[1]).to_equal(
      "No healing potion in your bags: buy one; QuestieDB is not loaded, so no vendor is named."
    )
    api.After = after
    game.macros.TAUR_Panic, game.free, game.bags, game.itemIcons = nil, game.free + 1, nil, nil
    usePlan()
    expect(#sections()).to_equal(0)
  end)
end)

describe("Login sync", function()
  local after, timers = api.After, {}
  local function run(seconds)
    local list, due = timers, {}
    timers = {}
    for _, t in ipairs(list) do
      if t.s <= seconds then
        due[#due + 1] = t.fn
      else
        timers[#timers + 1] = t
      end
    end
    for _, fn in ipairs(due) do
      fn()
    end
  end

  it("names the macros it edits, and compares bodies as the game returns them (a trailing newline, CRLF)", function()
    hideDialogs()
    game.macros.TAUR_Builder = game.macros.TAUR_Builder .. "\n"
    game.macros.TAUR_Bite = string.gsub(game.macros.TAUR_Bite, "\n", "\r\n")
    game.macros.TAUR_Finisher = "/cast Old"
    CS:Offer("login")
    local e = last("combat-setup")
    expect(e.data.edits).to_equal(1)
    expect(e.data.edited).to_equal("TAUR_Finisher")
  end)

  it("skips a macro whose spell name has not loaded yet instead of writing it without that line", function()
    local spellName = api.SpellName
    local FINISHER = {
      name = "TAUR_Finisher",
      role = "finisher",
      learnedAt = 20,
      bar = 2,
      key = "BUTTON5",
      body = "#showtooltip\n/startattack\n/cast {1079}\n/cast [combat] {?20549}",
    }
    game.known[20549] = true
    usePlan({ MACROS[1], FINISHER, MACROS[3], MACROS[4] })
    local writes = game.writes
    CS:Offer("login")
    expect(game.writes).to_equal(writes)
    expect(has(last("combat-setup").data.skipped, "TAUR_Finisher:not loaded 20549")).to_equal(true)
    api.SpellName = function(id) return id == 20549 and "War Stomp" or spellName(id) end
    CS:Offer("login")
    expect(game.macros.TAUR_Finisher).to_equal("#showtooltip\n/startattack\n/cast Rip\n/cast [combat] War Stomp")
    api.SpellName, game.known[20549] = spellName, nil
    usePlan()
    CS:Offer("login")
  end)

  it("a bag change with only an edit due reads no bar slot", function()
    local actionAt, reads = api.ActionAt, 0
    api.ActionAt = function(slot)
      reads = reads + 1
      return actionAt(slot)
    end
    game.macros.TAUR_Finisher = "/cast Old"
    CS:Offer("bags")
    api.ActionAt = actionAt
    expect(game.macros.TAUR_Finisher).to_equal("#showtooltip\n/startattack\n/cast Rip")
    expect(reads).to_equal(0)
  end)

  it("at login waits for the macros and spells to load (UPDATE_MACROS, SPELLS_CHANGED) before it syncs", function()
    api.After = function(s, fn) timers[#timers + 1] = { s = s, fn = fn } end
    local count, all = countOf("combat-setup"), #TauracleJournal.entries
    ns.Events:Dispatch("PLAYER_ENTERING_WORLD", true, false)
    ns.Events:Dispatch("UPDATE_MACROS")
    run(5)
    expect(#TauracleJournal.entries).to_equal(all)
    ns.Events:Dispatch("SPELLS_CHANGED")
    run(5)
    expect(last("combat-setup").subject).to_equal("sync")
    expect(countOf("combat-setup")).to_equal(count + 1)
    run(60)
    expect(countOf("combat-setup")).to_equal(count + 1)
    api.After = after
  end)
end)
