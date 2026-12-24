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
-- loads: addon/Tauracle/Display/Dialog.lua
-- loads: addon/Tauracle/Features/CombatSetup/Service.lua
-- loads: addon/Tauracle/Features/CombatSetup/Confirm.lua
-- loads: addon/Tauracle/Features/CombatSetup/Setup.lua
-- loads: tests/lua/support/CombatSetup.lua
-- loads: tests/lua/support/Globals.lua
-- json: data/research/bar-roles.json __roles

local ns = __addon_ns
local api = ns.ClientApi
local CS, TestCombatSetup = Tauracle.CombatSetup, ns.TestCombatSetup
local real, game, write = TestCombatSetup.real, TestCombatSetup.game, TestCombatSetup.write
local MACROS, last, countOf = TestCombatSetup.MACROS, TestCombatSetup.last, TestCombatSetup.countOf
local setupDialog, lootDialog, click = TestCombatSetup.setupDialog, TestCombatSetup.lootDialog, TestCombatSetup.click
local confirmSetup, hideDialogs = TestCombatSetup.confirmSetup, TestCombatSetup.hideDialogs
local text, has = TestCombatSetup.text, TestCombatSetup.has
ns.GeneratedPlan = { barRoles = __roles }

describe("First setup on Turok", function()
  it(
    "offers, after the wizard, the macros, their buttons and mouse buttons, saying what each slot holds now; nothing changes yet",
    function()
      game.slots[61], game.slots[1], game.slots[2] = "Attack", "Claw", "Rake"
      game.bindings.BUTTON5 = "TOGGLEAUTORUN"
      CS:Offer("login")
      expect(setupDialog().shown).to_equal(true)
      expect(game.writes).to_equal(0)
      expect(has(text(), "Main bar 1: Claw -> TAUR_Builder (Claw moves to Bar 2 button 2)")).to_equal(true)
      expect(has(text(), "Cat Form bar 1: empty -> TAUR_Builder")).to_equal(true)
      expect(has(text(), "Main bar 2: Rake -> TAUR_Finisher (Rake moves to Bar 2 button 3)")).to_equal(true)
      expect(has(text(), "Side mouse button 5: TAUR_Finisher (was TOGGLEAUTORUN)")).to_equal(true)
      expect(has(text(), "Middle mouse button: Interact")).to_equal(true)
      expect(has(text(), "account-wide: the mouse buttons change on every character")).to_equal(true)
    end
  )

  it("declining changes nothing and does not ask again at the next login", function()
    click("TauracleCombatSetup", "Not now")
    expect(game.writes).to_equal(0)
    expect(next(game.macros)).to_be_nil()
    expect(game.bindings.BUTTON4).to_be_nil()
    expect(game.bindings.BUTTON5).to_equal("TOGGLEAUTORUN")
    expect(TauracleCharacter.combatSetup.confirmed).to_be_nil()
    expect(setupDialog().shown).to_equal(false)
    expect(lootDialog().shown).to_equal(true)
    click("TauracleLootSettings", "Not now")
    expect(game.cvars.autoLootDefault).to_equal("0")
    expect(game.writes).to_equal(0)
    CS:Offer("login")
    expect(setupDialog().shown).to_equal(false)
    expect(lootDialog().shown).to_equal(false)
  end)

  it("Set up again offers it once more", function()
    CS:Offer("again")
    expect(setupDialog().shown).to_equal(true)
  end)

  it("a click in combat writes nothing; the queue runs the setup when combat ends", function()
    game.inCombat = true
    click("TauracleCombatSetup", "Set up")
    expect(game.writes).to_equal(0)
    game.inCombat = false
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    expect(game.macros.TAUR_Builder).to_equal("#showtooltip\n/startattack\n/cast [stealth] Shred; Claw")
    expect(game.macros.TAUR_Finisher).to_equal("#showtooltip\n/startattack\n/cast Rip")
    expect(game.slots[61]).to_equal("Attack")
    expect(game.slots[1]).to_equal("TAUR_Builder")
    expect(game.slots[73]).to_equal("TAUR_Builder")
    expect(game.slots[2]).to_equal("TAUR_Finisher")
    expect(game.slots[62]).to_equal("Claw")
    expect(game.slots[63]).to_equal("Rake")
    expect(game.bindings.BUTTON4).to_be_nil()
    expect(game.bindings.BUTTON5).to_equal("MACRO TAUR_Finisher")
    expect(game.bindings.BUTTON3).to_equal("INTERACTTARGET")
    expect(game.saved).to_equal(1)
    expect(TauracleCharacter.combatSetup.confirmed).to_equal(true)
  end)

  it("asks a second time for the loot settings and journals the whole setup once answered", function()
    expect(lootDialog().shown).to_equal(true)
    expect(game.cvars.autoLootDefault).to_equal("0")
    click("TauracleLootSettings", "Turn on")
    expect(game.cvars.autoLootDefault).to_equal("1")
    expect(game.cvars.SoftTargetInteract).to_equal("3")
    local e = last("combat-setup")
    expect(e.subject).to_equal("setup")
    expect(e.data.created).to_equal("TAUR_Builder,TAUR_Finisher")
    expect(e.data.placed).to_equal("TAUR_Builder@1,TAUR_Builder@73,TAUR_Finisher@2")
    expect(e.data.moved).to_equal("1>62,2>63")
    expect(e.data.bindings).to_equal("BUTTON5=MACRO TAUR_Finisher,BUTTON3=INTERACTTARGET")
    expect(e.data.edits).to_equal(0)
    expect(e.data.autoLootDefault).to_equal("1")
    expect(e.data.SoftTargetInteract).to_equal("3")
    expect(e.data.skipped).to_equal("TAUR_Bite:level 24,TAUR_CatDash:level 26")
  end)
end)

describe("Later logins", function()
  it("an unchanged body makes no edit and journals edits=0", function()
    hideDialogs()
    local writes = game.writes
    CS:Offer("login")
    expect(game.writes).to_equal(writes)
    expect(setupDialog().shown).to_equal(false)
    local e = last("combat-setup")
    expect(e.subject).to_equal("sync")
    expect(e.data.edits).to_equal(0)
  end)

  it("a changed body is edited without asking (the first confirm covers Tauracle's own macros)", function()
    game.macros.TAUR_Finisher = "/cast Rip"
    CS:Offer("login")
    expect(game.macros.TAUR_Finisher).to_equal("#showtooltip\n/startattack\n/cast Rip")
    expect(last("combat-setup").data.edits).to_equal(1)
    expect(setupDialog().shown).to_equal(false)
  end)

  it("a learned spell adds one macro, after the same confirm, on its button and with no binding change", function()
    game.level, game.known[1328618] = 24, true
    ns.Events:Dispatch("LEARNED_SPELL_IN_SKILL_LINE")
    expect(setupDialog().shown).to_equal(true)
    expect(game.macros.TAUR_Bite).to_be_nil()
    game.bindings.BUTTON4 = "MOVEFORWARD"
    click("TauracleCombatSetup", "Set up")
    expect(game.macros.TAUR_Bite).to_equal("#showtooltip\n/startattack\n/cast Ferocious Bite")
    expect(game.slots[3]).to_equal("TAUR_Bite")
    expect(game.bindings.BUTTON4).to_equal("MOVEFORWARD")
    expect(last("combat-setup").data.created).to_equal("TAUR_Bite")
  end)

  it("does nothing while its switch is off", function()
    setupDialog():Hide()
    ns.Features:Set("combatSetup", false)
    game.level, game.known[1850] = 26, true
    CS:Offer("learned")
    expect(setupDialog().shown).to_equal(false)
    ns.Features:Set("combatSetup", true)
    expect(setupDialog().shown).to_equal(true)
  end)
end)

describe("Set up combat again", function()
  local reports = {}
  ns.Facade:Register(
    "Window",
    { Report = function(_, tab, title, lines) reports[#reports + 1] = { tab = tab, title = title, lines = lines } end }
  )

  it("offers a binding that differs even when every macro exists and is placed", function()
    confirmSetup()
    expect(game.slots[64]).to_equal("TAUR_CatDash")
    expect(game.icons.TAUR_CatDash).to_equal("Ability_Druid_Dash")
    game.bindings.BUTTON5 = "MOVEFORWARD"
    CS:Offer("again")
    expect(setupDialog().shown).to_equal(true)
    expect(has(text(), "TAUR_Builder")).to_equal(true)
    expect(has(text(), "Side mouse button 5: TAUR_Finisher (was MOVEFORWARD)")).to_equal(true)
    confirmSetup()
    expect(game.bindings.BUTTON5).to_equal("MACRO TAUR_Finisher")
  end)

  it("says in the window that it is up to date when nothing differs", function()
    setupDialog():Hide()
    CS:Offer("again")
    expect(setupDialog().shown).to_equal(false)
    local r = reports[#reports]
    expect(r.tab).to_equal("tools")
    expect(r.lines[1]).to_equal("Combat setup is up to date.")
  end)

  it("says why when the setup is off, instead of doing nothing", function()
    ns.Features:Set("combatSetup", false)
    CS:Offer("again")
    expect(has(reports[#reports].lines[1], "off")).to_equal(true)
    ns.Features:Set("combatSetup", true)
    hideDialogs()
  end)

  it(
    "deletes the Tauracle macros the plan no longer names, keeps TAUR_Target and puts it on a free main-bar slot",
    function()
      setupDialog():Hide()
      game.macros.TAUR_Old, game.macros.TAUR_Target, game.slots[5] = "/cast Old", "/targetexact Kobold", "TAUR_Old"
      CS:Offer("again")
      expect(has(text(), "Delete unused macros: TAUR_Old")).to_equal(true)
      expect(has(text(), "Main bar 4: empty -> TAUR_Target")).to_equal(true)
      confirmSetup()
      expect(game.macros.TAUR_Old).to_be_nil()
      expect(game.slots[5]).to_be_nil()
      expect(game.macros.TAUR_Target).to_equal("/targetexact Kobold")
      expect(game.slots[4]).to_equal("TAUR_Target")
      expect(last("combat-setup").data.deleted).to_equal("TAUR_Old")
    end
  )

  it("moves a bar macro off a slot it no longer belongs on", function()
    game.slots[1], game.slots[40] = nil, "TAUR_Builder"
    CS:Offer("again")
    expect(has(text(), "Main bar 1: empty -> TAUR_Builder")).to_equal(true)
    expect(has(text(), "Bar 5 button 4: TAUR_Builder -> empty")).to_equal(true)
    confirmSetup()
    expect(game.slots[1]).to_equal("TAUR_Builder")
    expect(game.slots[40]).to_be_nil()
  end)

  it("a failure closing the settings window cannot abort the offer", function()
    game.bindings.BUTTON5 = "TOGGLEAUTORUN"
    local close, tried = api.CloseOptions, 0
    api.CloseOptions = function()
      tried = tried + 1
      error("boom")
    end
    CS:Again()
    api.CloseOptions = close
    expect(tried).to_equal(1)
    expect(setupDialog().shown).to_equal(true)
    click("TauracleCombatSetup", "Not now")
    lootDialog():Hide()
  end)
end)

describe("Each macro's mouse button", function()
  it(
    "is a per-character setting, the plan's key by default, offering the side and middle mouse buttons or none",
    function()
      ns.CombatSetupKeys(MACROS)
      local o = ns.Settings:Option("macroKeyTAUR_Finisher")
      expect(o.default).to_equal("BUTTON5")
      expect(o.perCharacter).to_equal(true)
      expect(o.kind).to_equal("choice")
      local values = {}
      for i, c in ipairs(o.choices()) do
        values[i] = c.value
      end
      expect(values).to_equal({ "none", "BUTTON3", "BUTTON4", "BUTTON5" })
      expect(ns.Settings:Option("macroKeyTAUR_Builder").default).to_equal("none")
      ns.CombatSetupKeys({ { name = "TAUR_Other", key = "BUTTON4" } })
      expect(o.shown()).to_equal(true)
      expect(ns.Settings:Option("macroKeyTAUR_Other").shown()).to_equal(false)
    end
  )

  it("explains the setting in words that read right whether the choice is a button or None", function()
    ns.CombatSetupKeys(MACROS)
    expect(ns.Settings:Option("macroKeyTAUR_Builder").description).to_equal(
      "The mouse button that runs TAUR_Builder on this "
        .. "character, or None to leave it unbound. Combat setup offers to move the binding when you choose another, after you confirm."
    )
  end)

  it("a new key offers to move the binding there, clearing the old key, and remembers which key it bound", function()
    game.bindings.BUTTON5, game.bindings.BUTTON4 = "MACRO TAUR_Finisher", "MOVEFORWARD"
    setupDialog():Hide()
    ns.Settings:Set("macroKeyTAUR_Finisher", "BUTTON4")
    expect(setupDialog().shown).to_equal(true)
    expect(has(text(), "Side mouse button 4: TAUR_Finisher (was MOVEFORWARD)")).to_equal(true)
    expect(has(text(), "Side mouse button 5: nothing (was TAUR_Finisher)")).to_equal(true)
    confirmSetup()
    expect(game.bindings.BUTTON4).to_equal("MACRO TAUR_Finisher")
    expect(game.bindings.BUTTON5).to_be_nil()
    expect(TauracleCharacter.combatSetup.bound.TAUR_Finisher).to_equal("BUTTON4")
  end)

  it("Set up again leaves a macro you bound to another key yourself", function()
    game.bindings.BUTTON4, game.bindings["CTRL-F"] = "MOVEFORWARD", "MACRO TAUR_Finisher"
    setupDialog():Hide()
    CS:Offer("again")
    expect(setupDialog().shown and has(text(), "TAUR_Finisher (was")).to_equal(false)
    setupDialog():Hide()
    expect(game.bindings.BUTTON4).to_equal("MOVEFORWARD")
    expect(game.bindings["CTRL-F"]).to_equal("MACRO TAUR_Finisher")
  end)

  it(
    "a macro on the middle button takes it from Interact, which is then not offered back; none gives it back",
    function()
      ns.Settings:Set("macroKeyTAUR_Builder", "BUTTON3")
      expect(has(text(), "Middle mouse button: TAUR_Builder (was INTERACTTARGET)")).to_equal(true)
      confirmSetup()
      expect(game.bindings.BUTTON3).to_equal("MACRO TAUR_Builder")
      CS:Offer("again")
      expect(setupDialog().shown and has(text(), "Interact")).to_equal(false)
      setupDialog():Hide()
      ns.Settings:Set("macroKeyTAUR_Builder", "none")
      expect(has(text(), "Middle mouse button: nothing (was TAUR_Builder)")).to_equal(true)
      confirmSetup()
      expect(game.bindings.BUTTON3).to_be_nil()
      expect(TauracleCharacter.combatSetup.bound.TAUR_Builder).to_be_nil()
      CS:Offer("again")
      expect(has(text(), "Middle mouse button: Interact")).to_equal(true)
      confirmSetup()
      expect(game.bindings.BUTTON3).to_equal("INTERACTTARGET")
      game.bindings["CTRL-F"] = nil
      ns.Settings:Set("macroKeyTAUR_Finisher", "BUTTON5")
      expect(has(text(), "Side mouse button 5: TAUR_Finisher")).to_equal(true)
      confirmSetup()
      expect(game.bindings.BUTTON5).to_equal("MACRO TAUR_Finisher")
      expect(TauracleCharacter.combatSetup.bound.TAUR_Finisher).to_equal("BUTTON5")
    end
  )
end)

describe("The bar layout's slots for each macro", function()
  it("keep a macro on a slot only the layout gives it (Setup.lua passes BarLayout.MacroSlots to Layout)", function()
    local asked
    ns.Facade:Register("BarLayout", {
      MacroSlots = function(roles, class, macros)
        asked = { roles = roles, class = class, count = #macros }
        return { TAUR_Builder = { 1, 73, 97 } }
      end,
    })
    local generated = ns.GeneratedPlan
    ns.GeneratedPlan = { barRoles = { classes = {} } }
    setupDialog():Hide()
    game.slots[97] = "TAUR_Builder"
    CS:Offer("again")
    expect(asked.class).to_equal("DRUID")
    expect(asked.roles).to_equal(ns.GeneratedPlan.barRoles)
    expect(asked.count).to_equal(#MACROS)
    expect(setupDialog().shown).to_equal(false)
    expect(game.slots[97]).to_equal("TAUR_Builder")
    game.slots[97], ns.GeneratedPlan = nil, generated
    rawset(ns.Facade, "BarLayout", nil)
  end)
end)

describe("The pages a macro's page list takes", function()
  local ALL = { "caster", "cat", "prowl", "bear" }
  for _, case in ipairs({
    { what = "a druid knowing Cat Form", class = "DRUID", list = ALL, known = { 768 }, pages = { 1, 7 } },
    {
      what = "a druid knowing Cat Form and Prowl",
      class = "DRUID",
      list = ALL,
      known = { 768, 5215 },
      pages = { 1, 7, 8 },
    },
    { what = "a druid knowing no form", class = "DRUID", list = ALL, known = {}, pages = { 1 } },
    { what = "a druid knowing Dire Bear Form only", class = "DRUID", list = ALL, known = { 9634 }, pages = { 1, 9 } },
    {
      what = "a druid's bear-only macro, Bear Form known",
      class = "DRUID",
      list = { "bear" },
      known = { 768, 5487 },
      pages = { 9 },
    },
    {
      what = "a druid healer's list without the main bar",
      class = "DRUID",
      list = { "cat", "prowl", "bear" },
      known = { 768, 5487 },
      pages = { 7, 9 },
    },
    {
      what = "a rogue's list naming Stealth, knowing Stealth",
      class = "ROGUE",
      list = { "none", "stealth" },
      known = { 1784 },
      pages = { 1, 7 },
    },
    {
      what = "a rogue's list naming Stealth, not knowing it",
      class = "ROGUE",
      list = { "none", "stealth" },
      known = {},
      pages = { 1 },
    },
    {
      what = "a warrior's stance list, knowing two stances",
      class = "WARRIOR",
      list = { "battle", "defensive", "berserker" },
      known = { 2457, 71, 768 },
      pages = { 7, 8 },
    },
    { what = "a macro with no page list", class = "DRUID", known = { 768, 5215 }, pages = { 1 } },
    { what = "a class the roles do not list", class = "UNLISTED", list = { "cat" }, known = { 768 }, pages = {} },
  }) do
    it("are " .. table.concat(case.pages, ",") .. " for " .. case.what, function()
      local known = {}
      for _, id in ipairs(case.known) do
        known[id] = true
      end
      expect(CS.MacroPages(__roles, case.class, function(id) return known[id] == true end, case.list)).to_equal(
        case.pages
      )
    end)
  end

  it("reach Layout from the setup: a macro takes its button on each page its list gives", function()
    local seen
    local layout, known = CS.Layout, game.known
    CS.Layout = function(list, env)
      seen = env.pagesOf({ pages = { "caster", "cat", "prowl" } })
      return layout(list, env)
    end
    game.known = { [768] = true }
    setupDialog():Hide()
    CS:Offer("again")
    CS.Layout, game.known = layout, known
    setupDialog():Hide()
    expect(seen).to_equal({ 1, 7 })
  end)
end)

describe("The bars stay yours", function()
  local reports = {}
  ns.Facade.Window.Report = function(_, _, _, lines) reports[#reports + 1] = lines end
  api.PlaceSaved = function(action, slot)
    if game.inCombat or game.slots[slot] or (action.kind == "macro" and not game.macros[action.name]) then
      return false
    end
    write()
    game.slots[slot] = action.name
    return true
  end

  local movedTo
  it("keeps a button for a spell a placed macro casts, on the main bar and the form page it sits on", function()
    hideDialogs()
    game.slots[7], game.slots[76], game.slots[80], game.slots[73] = "Rip", "Rip", "Claw", "Wrath"
    CS:Offer("again")
    expect(has(text(), "Rip -> empty")).to_equal(false)
    expect(has(text(), "Claw -> empty")).to_equal(false)
    expect(has(text(), "Cat Form bar 1: Wrath -> TAUR_Builder (Wrath moves to")).to_equal(true)
    confirmSetup()
    expect(game.slots[7]).to_equal("Rip")
    expect(game.slots[80]).to_equal("Claw")
    expect(game.slots[76]).to_equal("Rip")
    expect(game.slots[73]).to_equal("TAUR_Builder")
    movedTo = tonumber(string.match(last("combat-setup").data.moved, "73>(%d+)"))
    expect(game.slots[movedTo]).to_equal("Wrath")
    expect(last("combat-setup").data.deduped).to_be_nil()
  end)

  it("Undo last setup puts back what the setup changed, and leaves a slot you changed since", function()
    game.slots[movedTo] = "Rake"
    CS:Undo()
    expect(game.slots[73]).to_equal("Wrath")
    expect(game.slots[movedTo]).to_equal("Rake")
    local lines = reports[#reports]
    expect(lines[1]).to_equal("Undid the last setup: 1 slots put back.")
    expect(lines[2]).to_equal("Left as you changed them since: " .. CS.SlotLabel(movedTo))
    expect(last("combat-setup").subject).to_equal("undo")
    expect(last("combat-setup").data.restored).to_equal("Wrath@73")
    game.slots[movedTo], game.slots[73] = nil, "TAUR_Builder"
    CS:Undo()
    expect(reports[#reports][1]).to_equal("No setup to undo.")
  end)

  it("Undo waits for combat to end", function()
    game.inCombat = true
    local writes = game.writes
    TauracleCharacter.combatSetup.barsBefore = { [10] = { kind = "spell", name = "Wrath" } }
    TauracleCharacter.combatSetup.barsAfter = {}
    CS:Undo()
    expect(game.writes).to_equal(writes)
    game.inCombat = false
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    expect(game.slots[10]).to_equal("Wrath")
    game.slots[10] = nil
  end)

  it("Undo last setup puts back the key bindings too, and leaves a key you bound since", function()
    setupDialog():Hide()
    game.bindings.BUTTON3, game.bindings.BUTTON5 = nil, "MOVEFORWARD"
    CS:Offer("again")
    confirmSetup()
    expect(game.bindings.BUTTON3).to_equal("INTERACTTARGET")
    expect(game.bindings.BUTTON5).to_equal("MACRO TAUR_Finisher")
    local saved = game.saved
    CS:Undo()
    expect(game.bindings.BUTTON3).to_be_nil()
    expect(game.bindings.BUTTON5).to_equal("MOVEFORWARD")
    expect(game.saved).to_equal(saved + 1)
    local data = last("combat-setup").data
    expect(data.bindings).to_equal("BUTTON3=,BUTTON5=MOVEFORWARD")
    expect(reports[#reports][2]).to_equal("Key bindings put back: Middle mouse button, Side mouse button 5")
    CS:Offer("again")
    confirmSetup()
    game.bindings.BUTTON5 = "TOGGLEAUTORUN"
    CS:Undo()
    expect(game.bindings.BUTTON5).to_equal("TOGGLEAUTORUN")
    expect(game.bindings.BUTTON3).to_be_nil()
    expect(last("combat-setup").data.bindingsChanged).to_equal("BUTTON5")
    local lines = reports[#reports]
    expect(lines[#lines]).to_equal("Key bindings left as you changed them since: Side mouse button 5")
  end)

  it("journals every bar slot at login, only when the bars changed", function()
    local function login()
      ns.Events:Dispatch("PLAYER_ENTERING_WORLD", true, false)
      ns.Events:Dispatch("UPDATE_MACROS")
      ns.Events:Dispatch("SPELLS_CHANGED")
    end
    login()
    hideDialogs()
    local e = last("bars")
    expect(e.subject).to_equal("login")
    expect(has(e.data.slots, "1=macro:TAUR_Builder")).to_equal(true)
    expect(has(e.data.slots, "7=spell:Rip")).to_equal(true)
    expect(last("vitals-probe").subject).to_equal("login")
    local count = countOf("bars")
    login()
    expect(countOf("bars")).to_equal(count)
    game.slots[11] = "Wrath"
    login()
    expect(countOf("bars")).to_equal(count + 1)
    expect(has(last("bars").data.slots, "11=spell:Wrath")).to_equal(true)
    game.slots[11] = nil
    hideDialogs()
  end)

  local function offerAndAnswerLoot(loot)
    hideDialogs()
    CS:Offer("again")
    if setupDialog().shown then click("TauracleCombatSetup", "Set up") end
    if lootDialog().shown then click("TauracleLootSettings", loot) end
  end
  local function reload()
    local function copy(t)
      if type(t) ~= "table" then return t end
      local out = {}
      for k, v in pairs(t) do
        out[k] = copy(v)
      end
      return out
    end
    TauracleCharacter = copy(TauracleCharacter)
  end

  for _, since in ipairs({ "none", "autoLootDefault", "SoftTargetInteract" }) do
    for _, reloaded in ipairs({ false, true }) do
      it(
        string.format(
          "Undo puts back the loot settings the setup turned on (player changed %s since, reload %s)",
          since,
          tostring(reloaded)
        ),
        function()
          game.cvars.autoLootDefault, game.cvars.SoftTargetInteract = "0", "1"
          offerAndAnswerLoot("Turn on")
          expect(game.cvars.autoLootDefault).to_equal("1")
          expect(game.cvars.SoftTargetInteract).to_equal("3")
          if reloaded then reload() end
          local mine = { autoLootDefault = "0", SoftTargetInteract = "2" }
          if since ~= "none" then game.cvars[since] = mine[since] end
          CS:Undo()
          expect(game.cvars.autoLootDefault).to_equal("0")
          expect(game.cvars.SoftTargetInteract).to_equal(since == "SoftTargetInteract" and "2" or "1")
          local data, lines = last("combat-setup").data, reports[#reports]
          expect(data.cvars).to_equal(({
            none = "autoLootDefault:0,SoftTargetInteract:1",
            autoLootDefault = "SoftTargetInteract:1",
            SoftTargetInteract = "autoLootDefault:0",
          })[since])
          expect(data.cvarsChanged).to_equal(since == "none" and "" or since)
          local put = {
            none = "Loot settings put back: Auto loot (autoLootDefault 0), Interact key (SoftTargetInteract 1)",
            autoLootDefault = "Loot settings put back: Interact key (SoftTargetInteract 1)",
            SoftTargetInteract = "Loot settings put back: Auto loot (autoLootDefault 0)",
          }
          expect(has(table.concat(lines, "\n"), put[since])).to_equal(true)
          if since ~= "none" then
            expect(lines[#lines]).to_equal(
              "Loot settings left as you changed them since: "
                .. (since == "autoLootDefault" and "Auto loot" or "Interact key")
            )
          end
          CS:Undo()
          expect(reports[#reports][1]).to_equal("No setup to undo.")
        end
      )
    end
  end

  it("Undo puts back only the loot setting the setup changed", function()
    game.cvars.autoLootDefault, game.cvars.SoftTargetInteract = "1", "1"
    offerAndAnswerLoot("Turn on")
    expect(game.cvars.SoftTargetInteract).to_equal("3")
    CS:Undo()
    expect(game.cvars.autoLootDefault).to_equal("1")
    expect(game.cvars.SoftTargetInteract).to_equal("1")
    expect(last("combat-setup").data.cvars).to_equal("SoftTargetInteract:1")
  end)

  it("a setup that changed no loot setting leaves them on Undo, even after an earlier setup that did", function()
    game.cvars.autoLootDefault, game.cvars.SoftTargetInteract = "0", "1"
    offerAndAnswerLoot("Turn on")
    game.slots[1] = nil
    offerAndAnswerLoot("Turn on")
    expect(lootDialog().shown).to_equal(false)
    CS:Undo()
    expect(game.cvars.autoLootDefault).to_equal("1")
    expect(game.cvars.SoftTargetInteract).to_equal("3")
    expect(last("combat-setup").data.cvars).to_equal("")
    expect(table.concat(reports[#reports], "\n"):find("Loot settings", 1, true)).to_be_nil()
  end)

  it("declining the loot settings leaves nothing for Undo to put back", function()
    game.cvars.autoLootDefault, game.cvars.SoftTargetInteract = "0", "1"
    offerAndAnswerLoot("Not now")
    expect(game.cvars.autoLootDefault).to_equal("0")
    game.cvars.autoLootDefault = "1"
    CS:Undo()
    expect(game.cvars.autoLootDefault).to_equal("1")
    expect(last("combat-setup").data.cvars).to_equal("")
  end)
end)

describe("ClientApi writes", function()
  it("refuse in combat, and never call the game", function()
    local names = {
      "CreateMacro",
      "EditMacro",
      "DeleteMacro",
      "PickupMacro",
      "PickupAction",
      "PlaceAction",
      "SetBinding",
      "SetBindingMacro",
      "SaveBindings",
      "InCombatLockdown",
    }
    local calls, saved, inCombat = 0, {}, api.InCombat
    for _, name in ipairs(names) do
      saved[name] = ns.TestGlobals[name]
      ns.TestGlobals[name] = function()
        calls = calls + 1
        return true
      end
    end
    ns.TestGlobals.InCombatLockdown = function() return true end
    api.InCombat = real.InCombat
    expect(real.CreateMacro("TAUR_X", "/cast x")).to_equal(false)
    expect(real.EditMacro("TAUR_X", "/cast x")).to_equal(false)
    expect(real.PlaceMacro("TAUR_X", 61)).to_equal(false)
    expect(real.DeleteMacro("TAUR_X")).to_equal(false)
    expect(real.MoveAction(1, 61)).to_equal(false)
    expect(real.ClearAction(1)).to_equal(false)
    expect(real.SetBinding("BUTTON4", "MACRO TAUR_X")).to_equal(false)
    expect(real.ClearBinding("BUTTON4")).to_equal(false)
    expect(real.SaveBindings()).to_equal(false)
    expect(real.SetCVar("autoLootDefault", "1")).to_equal(false)
    expect(real.PlaceSaved({ kind = "spell", id = 1079, name = "Rip" }, 7)).to_equal(false)
    expect(calls).to_equal(0)
    for _, name in ipairs(names) do
      ns.TestGlobals[name] = saved[name]
    end
    api.InCombat = inCombat
  end)

  it("put a saved spell, item or macro back on an empty slot, and refuse one the game cannot pick up", function()
    local names = {
      "InCombatLockdown",
      "HasAction",
      "GetCursorInfo",
      "PickupSpell",
      "PickupItem",
      "PickupMacro",
      "PlaceAction",
      "ClearCursor",
    }
    local saved, spell, item, inCombat, hasAction = {}, C_Spell, C_Item, api.InCombat, api.HasAction
    for _, name in ipairs(names) do
      saved[name] = ns.TestGlobals[name]
    end
    local slots, cursor, macros = {}, nil, { TAUR_Builder = true }
    ns.TestGlobals.InCombatLockdown = function() return false end
    ns.TestGlobals.HasAction = function(slot) return slots[slot] ~= nil end
    ns.TestGlobals.GetCursorInfo = function() return cursor end
    ns.TestGlobals.PickupSpell = function(id) cursor = "spell:" .. id end
    ns.TestGlobals.PickupItem = function(id) cursor = "item:" .. id end
    ns.TestGlobals.PickupMacro = function(name)
      if macros[name] then cursor = "macro:" .. name end
    end
    ns.TestGlobals.PlaceAction = function(slot)
      slots[slot], cursor = cursor, nil
    end
    ns.TestGlobals.ClearCursor = function() cursor = nil end
    ns.TestGlobals.C_Spell, ns.TestGlobals.C_Item = nil, nil
    api.InCombat, api.HasAction = real.InCombat, real.HasAction
    expect(real.PlaceSaved({ kind = "spell", id = 1079 }, 7)).to_equal(true)
    expect(slots[7]).to_equal("spell:1079")
    expect(real.PlaceSaved({ kind = "item", id = 4540 }, 7)).to_equal(false)
    expect(real.PlaceSaved({ kind = "item", id = 4540 }, 8)).to_equal(true)
    expect(real.PlaceSaved({ kind = "macro", name = "TAUR_Gone" }, 9)).to_equal(false)
    expect(real.PlaceSaved({ kind = "macro", name = "TAUR_Builder" }, 9)).to_equal(true)
    expect(real.PlaceSaved({ kind = "flyout", id = 9 }, 10)).to_equal(false)
    for _, name in ipairs(names) do
      ns.TestGlobals[name] = saved[name]
    end
    ns.TestGlobals.C_Spell, ns.TestGlobals.C_Item, api.InCombat, api.HasAction = spell, item, inCombat, hasAction
  end)
end)
