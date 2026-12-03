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
-- json: data/research/bar-roles.json __roles

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
local real = { CreateMacro = api.CreateMacro, EditMacro = api.EditMacro, PlaceMacro = api.PlaceMacro, SetBinding = api.SetBinding,
  ClearBinding = api.ClearBinding,
  DeleteMacro = api.DeleteMacro, MoveAction = api.MoveAction, ClearAction = api.ClearAction,
  SaveBindings = api.SaveBindings, SetCVar = api.SetCVar, InCombat = api.InCombat, PlaceSaved = api.PlaceSaved,
  HasAction = api.HasAction }

-- The game, as far as combat setup sees it: macros, bar slots, bindings, CVars, known spells.
local game
local function reset()
  game = {
    macros = {}, icons = {}, free = 18, slots = {}, bindings = {}, cvars = { autoLootDefault = "0", SoftTargetInteract = "1" },
    known = { [1082] = true, [5221] = true, [1079] = true, [768] = true }, level = 22, inCombat = false, writes = 0,
    saved = 0, accountBindings = true,
  }
end
reset()
local NAMES = { [1082] = "Claw", [5221] = "Shred", [1079] = "Rip", [768] = "Cat Form", [1850] = "Dash", [1328618] = "Ferocious Bite",
  [1822] = "Rake", [6603] = "Attack", [5176] = "Wrath" }

api.Now = function() return 1 end
api.After = function(_, fn) fn() end
api.InCombat = function() return game.inCombat end
api.PlayerLevel = function() return game.level end
api.PlayerClassId = function() return 11 end
api.PlayerClass = function() return "DRUID" end
-- The bar roles the plan carries, for the druid's page labels ("Cat Form bar 1"); no BarLayout is loaded, so no
-- macro slots come from them.
ns.GeneratedPlan = { barRoles = __roles }
api.KnownSpell = function(id) return game.known[id] == true end
api.SpellName = function(id) return NAMES[id] end
api.FormIndex = function(id) return id == 768 and 2 or nil end
api.Macros = function()
  local list = {}
  for name, body in pairs(game.macros) do list[#list + 1] = { name = name, body = body } end
  return { list = list, free = game.free }
end
local function write() game.writes = game.writes + 1 end
api.CreateMacro = function(name, body, icon)
  if game.inCombat or game.free < 1 then return false end
  write()
  game.macros[name], game.icons[name], game.free = body, icon, game.free - 1
  return true
end
api.EditMacro = function(name, body, icon)
  if game.inCombat or not game.macros[name] then return false end
  write()
  game.macros[name] = body
  if icon then game.icons[name] = icon end
  return true
end
-- A rename keeps the macro's slots, as the game's do (a slot holds the macro's index, not its name).
api.RenameMacro = function(name, newName)
  if game.inCombat or not game.macros[name] or game.macros[newName] then return false end
  write()
  game.macros[newName], game.macros[name] = game.macros[name], nil
  game.icons[newName], game.icons[name] = game.icons[name], nil
  for slot, what in pairs(game.slots) do if what == name then game.slots[slot] = newName end end
  return true
end
api.DeleteMacro = function(name)
  if game.inCombat or not game.macros[name] then return false end
  write()
  game.macros[name], game.free = nil, game.free + 1
  for slot, what in pairs(game.slots) do if what == name then game.slots[slot] = nil end end
  return true
end
-- A slot holds a name: a macro's when the game has that macro, else a spell's.
api.ActionAt = function(slot)
  local what = game.slots[slot]
  if not what then return nil end
  return { kind = game.macros[what] and "macro" or "spell", name = what }
end
api.MoveAction = function(from, to)
  if game.inCombat or game.slots[to] or not game.slots[from] then return false end
  write()
  game.slots[to], game.slots[from] = game.slots[from], nil
  return true
end
api.ClearAction = function(slot)
  if game.inCombat then return false end
  write()
  game.slots[slot] = nil
  return true
end
api.PlaceMacro = function(name, slot)
  if game.inCombat or game.slots[slot] then return false end
  write()
  game.slots[slot] = name
  return true
end
api.BagConsumables = function() return game.bags or {} end
-- An item's icon file id; 134400 (the question mark) while the item is not loaded, as the game gives it.
api.ItemIcon = function(id) return (game.itemIcons or {})[id] or 134400 end
-- A spell's icon file id, nil while a test gives none.
api.SpellIcon = function(id) return (game.spellIcons or {})[id] end
-- Health and mana out of 100; half of each unless a test sets them.
api.PlayerHealth = function() return game.health or 50, 100, false end
api.PlayerMana = function() return game.mana or 50, game.maxMana or 100, false end
api.BindingAction = function(key) return game.bindings[key] or "" end
api.BindingKeys = function(command)
  local keys = {}
  for key, what in pairs(game.bindings) do if what == command then keys[#keys + 1] = key end end
  table.sort(keys)
  return keys
end
api.ClearBinding = function(key)
  if game.inCombat then return false end
  write()
  game.bindings[key] = nil
  return true
end
api.AccountBindings = function() return game.accountBindings end
api.SetBinding = function(key, command)
  if game.inCombat then return false end
  write()
  game.bindings[key] = command
  return true
end
api.SaveBindings = function()
  if game.inCombat then return false end
  game.saved = game.saved + 1
  return true
end
api.GetCVar = function(name) return game.cvars[name] end
api.SetCVar = function(name, value)
  if game.inCombat then return false end
  write()
  game.cvars[name] = value
  return true
end

-- Frames: a no-op stand-in that keeps text, shown state and scripts; buttons in creation order.
local function fake()
  local object = { shown = false, scripts = {} }
  object.SetText = function(self, text) self.text = text end
  object.Show = function(self) self.shown = true end
  object.Hide = function(self) self.shown = false end
  object.IsShown = function(self) return self.shown end
  object.SetScript = function(self, name, fn) self.scripts[name] = fn end
  object.CreateFontString = function() return fake() end
  return setmetatable(object, { __index = function() return function() end end })
end
local buttons, frames = {}, {}
api.CreateFrame = function(kind, name, parent)
  local frame = fake()
  frame.parent = parent
  if kind == "Button" then buttons[#buttons + 1] = frame end
  if name then frames[name] = frame end
  return frame
end
api.Global = function() return fake() end

-- Builder on Main bar 1 and the Cat Form page, Finisher on Main bar 2 and side button 5, Bite on Main bar 3,
-- CatDash (no button) on the first empty slot of the side bars, with its own icon.
local MACROS = {
  { name = "TAUR_Builder", role = "builder", learnedAt = 20, bar = 1, forms = true, body = "#showtooltip\n/startattack\n/cast [stealth] {5221}; {1082}" },
  { name = "TAUR_Finisher", role = "finisher", learnedAt = 20, bar = 2, key = "BUTTON5", body = "#showtooltip\n/startattack\n/cast {1079}" },
  { name = "TAUR_Bite", role = "finisher", learnedAt = 24, bar = 3, body = "#showtooltip\n/startattack\n/cast {1328618}" },
  { name = "TAUR_CatDash", role = "utility", learnedAt = 26, icon = "Ability_Druid_Dash", body = "/cast [noform:{form:768}] !{768}\n/cast [form:{form:768}] {1850}" },
}
ns.Plan:Use({ sourcePriority = {}, macros = MACROS, comboPoints = { finisherAt = 5 } })
TauracleJournal, TauracleCharacter = nil, { wizardDone = true, spec = 2 }
ns.Journal:Init()
local CS = Tauracle.CombatSetup
local function last(kind)
  for i = #TauracleJournal.entries, 1, -1 do
    local e = TauracleJournal.entries[i]
    if e.kind == kind then return e end
  end
end
local function setupDialog() return frames.TauracleCombatSetup end
local function lootDialog() return frames.TauracleLootSettings end
-- The dialogs' buttons: setup [Set up, Not now], loot [Turn on, Not now], built on first show.
local function click(dialogName, which)
  for _, b in ipairs(buttons) do
    if b.parent == frames[dialogName] and b.text == which then return b.scripts.OnClick() end
  end
  error("no button " .. which .. " on " .. dialogName)
end

describe("Combat setup templates", function()
  it("resolves {spellId} to the client's spell name and {form:spellId} to the form's stance-bar index", function()
    local env = { spellName = api.SpellName, formIndex = api.FormIndex }
    expect(CS.Resolve(MACROS[1].body, env)).to_equal("#showtooltip\n/startattack\n/cast [stealth] Shred; Claw")
    expect(CS.Resolve(MACROS[4].body, env)).to_equal("/cast [noform:2] !Cat Form\n/cast [form:2] Dash")
  end)

  it("picks the first known spell of a choice, the first item the bags hold, and drops a line whose optional token has none", function()
    local known, count = { [1079] = true }, { [858] = 2, [1251] = 5 }
    local names = { [1079] = "Rip", [1328618] = "Ferocious Bite", [20549] = "War Stomp" }
    local env = { known = function(id) return known[id] == true end, spellName = function(id) return names[id] end, formIndex = function() return 3 end,
      itemCount = function(id) return count[id] or 0 end, itemName = function(id) return "item" .. id end }
    expect(CS.Resolve("/cast {1328618|1079}", env)).to_equal("/cast Rip")
    known[1328618] = true
    expect(CS.Resolve("/cast {1328618|1079}", env)).to_equal("/cast Ferocious Bite")
    local panic = "#showtooltip\n/use [combat] {?item:929|858|118}\n/cast [combat] {?20549}\n/use [nocombat] {?item:2581|1251}"
    expect(CS.Resolve(panic, env)).to_equal("#showtooltip\n/use [combat] item858\n/use [nocombat] item1251")
    known[20549], count[858], count[1251] = true, 0, 0
    expect(CS.Resolve(panic, env)).to_equal("#showtooltip\n/cast [combat] War Stomp")
    known[20549] = nil
    expect({ CS.Resolve(panic, env) }).to_equal({ nil, "nothing" })
    expect({ CS.Resolve("/cast {5221|1082}", env) }).to_equal({ nil, 5221 })
    local wanted, skipped = CS.Wanted({ { name = "TAUR_Panic", role = "utility", learnedAt = 1, body = panic } }, env)
    expect(#wanted).to_equal(0)
    expect(skipped[1].reason).to_equal("nothing to use")
  end)

  it("gives nil and the id when a name is not loaded yet", function()
    local body, missing = CS.Resolve("/cast {999}", { spellName = api.SpellName, formIndex = api.FormIndex })
    expect(body).to_be_nil()
    expect(missing).to_equal(999)
  end)

  it("wants only macros at or below the level whose spells are all known", function()
    local wanted, skipped = CS.Wanted(MACROS, { level = 22, known = api.KnownSpell, spellName = api.SpellName, formIndex = api.FormIndex })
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

  -- Each class's label for button `page` of pages 1 to 10 (slot (page - 1) * 12 + page), its pages read from
  -- data/research/bar-roles.json: pages 1 and 3 to 6 are every class's, 7 to 10 the class's own form, stance or
  -- stealth pages, and a page the class does not list (no shadowform page for the priest) a neutral one.
  local SHARED = { "Main bar 1", "Bar page 2 button 2", "Bar 4 button 3", "Bar 5 button 4", "Bar 3 button 5", "Bar 2 button 6" }
  local NONE = { "Bar page 7 button 7", "Bar page 8 button 8", "Bar page 9 button 9", "Bar page 10 button 10" }
  local LABELS = {
    DRUID = { "Cat Form bar 7", "Prowl bar 8", "Bear Form bar 9", "Moonkin bar 10" },
    WARRIOR = { "Battle Stance bar 7", "Defensive Stance bar 8", "Berserker Stance bar 9", "Bar page 10 button 10" },
    ROGUE = { "Stealth bar 7", "Bar page 8 button 8", "Bar page 9 button 9", "Bar page 10 button 10" },
    PRIEST = NONE, MAGE = NONE, HUNTER = NONE, PALADIN = NONE, SHAMAN = NONE, WARLOCK = NONE, UNLISTED = NONE,
  }
  for _, class in ipairs({ "DRUID", "WARRIOR", "ROGUE", "PRIEST", "MAGE", "HUNTER", "PALADIN", "SHAMAN", "WARLOCK", "UNLISTED" }) do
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

  it("lays a macro on its main-bar button, moving what was there (a spell it casts too) to a free side-bar slot, or not at all when none is free", function()
    local slots = { [1] = { kind = "spell", name = "Claw" }, [2] = { kind = "spell", name = "Rake" } }
    local env = { actionAt = function(slot) return slots[slot] end, slotsOf = function() return {} end, formPages = {} }
    local out = CS.Layout({ { name = "TAUR_A", bar = 1 }, { name = "TAUR_B", bar = 2 } }, env)
    expect(out.places[1]).to_equal({ name = "TAUR_A", slot = 1, was = "Claw", move = 61 })
    expect(out.places[2].move).to_equal(62)
    for slot = 13, 72 do slots[slot] = slots[slot] or { kind = "spell", name = "Full" } end
    out = CS.Layout({ { name = "TAUR_A", bar = 1 }, { name = "TAUR_B", bar = 2 } }, env)
    expect(#out.places).to_equal(0)
    expect(out.unplaced[1]).to_equal({ name = "TAUR_A", slot = 1, was = "Claw" })
    expect(out.unplaced[2]).to_equal({ name = "TAUR_B", slot = 2, was = "Rake" })
    expect(#CS.Layout({ { name = "TAUR_K", bar = false, key = "BUTTON4" } }, env).places).to_equal(0)
  end)

  it("counts auto attack as covered by a macro with /startattack, and says which macro covers what", function()
    local covered, by = CS.Covered({ { name = "TAUR_Attack", body = "#showtooltip\n/startattack\n/cast {1082}" },
      { name = "TAUR_Heal", body = "/cast {5176}" } }, api.SpellName)
    expect(covered.Attack).to_equal(true)
    expect(by.TAUR_Attack).to_equal({ Attack = true, Claw = true })
    expect(by.TAUR_Heal).to_equal({ Wrath = true })
  end)

  -- The bars of the 'Set up combat again' that put three copies of Attack on Bar 2.
  local function bars(slots, covers, formPages, slotsOf)
    return { actionAt = function(slot) return slots[slot] end, slotsOf = function(name) return (slotsOf or {})[name] or {} end,
      covers = covers, formPages = formPages or { 7, 8 } }
  end
  local ATTACK, WRATH = { kind = "spell", name = "Attack" }, { kind = "spell", name = "Wrath" }
  local ON_FORMS = { { name = "TAUR_Attack", bar = 1, forms = true }, { name = "TAUR_Finisher", bar = 2, forms = true } }

  it("never moves the same action twice: the copies after the first are dropped", function()
    local slots = { [1] = ATTACK, [73] = ATTACK, [85] = ATTACK, [2] = WRATH }
    local out = CS.Layout(ON_FORMS, bars(slots, {}))
    expect(out.places[1].move).to_equal(61)
    expect(out.places[2]).to_equal({ name = "TAUR_Attack", slot = 73, was = "Attack", drop = true, kept = 61 })
    expect(out.places[3]).to_equal({ name = "TAUR_Attack", slot = 85, was = "Attack", drop = true, kept = 61 })
    expect(out.places[4].move).to_equal(62)
  end)

  it("drops an action that has a copy the player still sees, and moves one whose only copy is on another form's page", function()
    local out = CS.Layout({ { name = "TAUR_Finisher", bar = 2 } }, bars({ [2] = WRATH, [49] = WRATH }, {}, {}))
    expect(out.places[1]).to_equal({ name = "TAUR_Finisher", slot = 2, was = "Wrath", drop = true, kept = 49 })
    out = CS.Layout({ { name = "TAUR_Finisher", bar = 2 } }, bars({ [2] = WRATH, [98] = WRATH }, {}, {}))
    expect(out.places[1]).to_equal({ name = "TAUR_Finisher", slot = 2, was = "Wrath", move = 61 })
  end)

  it("leaves a spell a macro casts on its own buttons, clearing only the macro's own slot off its button", function()
    local FIN, RIP = { kind = "macro", name = "TAUR_Finisher" }, { kind = "spell", name = "Rip" }
    local slots = { [2] = FIN, [74] = FIN, [76] = RIP, [6] = RIP, [64] = RIP }
    local on = { TAUR_Finisher = { 2, 74 } }
    local out = CS.Layout({ { name = "TAUR_Finisher", bar = 2, forms = true } }, bars(slots, {}, { 7 }, on))
    expect(#out.places + #out.clears).to_equal(0)
    out = CS.Layout({ { name = "TAUR_Finisher", bar = 2 } }, bars(slots, {}, { 7 }, on))
    expect(out.clears).to_equal({ { name = "TAUR_Finisher", slot = 74 } })
    expect(#out.places).to_equal(0)
  end)

  it("leaves a bar macro on the slots the bar layout gives it, clearing it from any other", function()
    local BUFF = { kind = "macro", name = "TAUR_Buff" }
    local slots = { [11] = BUFF, [83] = BUFF, [95] = BUFF, [40] = BUFF }
    local env = bars(slots, {}, { 7, 8 }, { TAUR_Buff = { 11, 40, 83, 95 } })
    env.allowed = { TAUR_Buff = { 11, 83, 95, 107 } }
    local out = CS.Layout({ { name = "TAUR_Buff", bar = 11 } }, env)
    expect(out.clears).to_equal({ { name = "TAUR_Buff", slot = 40 } })
    env.allowed = nil
    out = CS.Layout({ { name = "TAUR_Buff", bar = 11 } }, env)
    expect(#out.clears).to_equal(3)
  end)

  it("undoes only the slots the setup changed that nobody changed since, and names what it cannot place", function()
    local before = { [1] = { kind = "spell", id = 1082, name = "Claw" }, [2] = { kind = "flyout", id = 9, name = "Portals" },
      [3] = { kind = "spell", id = 1822, name = "Rake" }, [5] = { kind = "item", id = 4540, name = "Bread" } }
    local after = { [1] = { kind = "macro", name = "TAUR_Builder" }, [2] = { kind = "macro", name = "TAUR_Finisher" },
      [3] = { kind = "macro", name = "TAUR_Bite" }, [5] = { kind = "item", id = 4540, name = "Bread" }, [61] = { kind = "spell", id = 1822, name = "Rake" } }
    local now = { [1] = after[1], [2] = after[2], [3] = { kind = "spell", id = 5221, name = "Shred" }, [5] = after[5], [61] = after[61] }
    local out = CS.Restore(before, after, function(slot) return now[slot] end)
    expect(out.clears).to_equal({ 1, 61 })
    expect(out.places).to_equal({ { slot = 1, action = before[1] } })
    expect(out.changed).to_equal({ 3 })
    expect(out.skipped).to_equal({ { slot = 2, name = "Portals" } })
  end)

  it("undoes only the key bindings the setup changed that nobody changed since, unbinding a key that was free", function()
    local before = { BUTTON3 = "", BUTTON4 = "MOVEFORWARD", BUTTON5 = "MACRO TAUR_Heal" }
    local after = { BUTTON3 = "INTERACTTARGET", BUTTON4 = "MACRO TAUR_Heal", BUTTON5 = "" }
    local now = { BUTTON3 = "INTERACTTARGET", BUTTON4 = "TOGGLEAUTORUN", BUTTON5 = "" }
    local out = CS.RestoreBindings(before, after, function(key) return now[key] or "" end)
    expect(out.clears).to_equal({ "BUTTON3" })
    expect(out.sets).to_equal({ { key = "BUTTON5", command = "MACRO TAUR_Heal" } })
    expect(out.changed).to_equal({ "BUTTON4" })
  end)

  -- Each loot CVar x whether the setup changed it x whether the player changed it since.
  local WAS, SET, PLAYER = { autoLootDefault = "0", SoftTargetInteract = "1" }, { autoLootDefault = "1", SoftTargetInteract = "3" },
    { autoLootDefault = "0", SoftTargetInteract = "2" }
  for _, name in ipairs({ "autoLootDefault", "SoftTargetInteract" }) do
    for _, changed in ipairs({ true, false }) do
      for _, since in ipairs({ false, true }) do
        it(string.format("undoes loot CVar %s: setup changed it %s, player changed it since %s", name, tostring(changed), tostring(since)), function()
          local before, after = {}, {}
          if changed then before[name], after[name] = WAS[name], SET[name] end
          local now = since and PLAYER[name] or (changed and SET[name] or WAS[name])
          local out = CS.RestoreLoot(before, after, function(n) return n == name and now or nil end)
          if changed and not since then
            expect(out.sets).to_equal({ { name = name, value = WAS[name] } })
          else
            expect(out.sets).to_equal({})
          end
          expect(out.changed).to_equal((changed and since) and { name } or {})
        end)
      end
    end
  end

  it("reads what a food or drink restores from its tooltip", function()
    local food = CS.Restores("Moist Cornbread\nRequires Level 15\nUse: Restores 243.6 health over 21 sec. Must remain seated while eating.")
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

  it("picks the smallest food that covers the health missing, else the strongest; the lowest-level while health is hidden", function()
    local items = { { id = 4540, name = "Tough Hunk of Bread", minLevel = 1, spell = "Food", text = "Use: Restores 61.2 health over 18 sec." },
      { id = 4542, name = "Moist Cornbread", minLevel = 15, spell = "Food", text = "Use: Restores 243.6 health over 21 sec." },
      { id = 4599, name = "Cured Ham Steak", minLevel = 35, spell = "Food", text = "Use: Restores 1392 health over 27 sec." },
      { id = 4541, name = "Freshly Baked Bread", minLevel = 5, spell = "Food", text = "Use: Restores 243.6 health over 21 sec." },
      { id = 1179, name = "Ice Cold Milk", minLevel = 15, text = "Use: Restores 835.2 mana over 24 sec. Must remain seated while drinking." },
      { id = 159, name = "Refreshing Spring Water", minLevel = 1, spell = "Drink", text = "Use: Restores 151.2 mana over 18 sec." } }
    local env = { level = 22, consumables = function() return items end, known = function() return true end, missing = { food = 50, drink = 500 } }
    local eat = "/use [nocombat] {?food:4540}\n/use [nocombat] {?drink:159}"
    expect(CS.Resolve(eat, env)).to_equal("/use [nocombat] Tough Hunk of Bread\n/use [nocombat] Ice Cold Milk")
    env.missing = { food = 200, drink = 100 }
    -- Two foods restore as much: the lower-level one.
    expect(CS.Resolve(eat, env)).to_equal("/use [nocombat] Freshly Baked Bread\n/use [nocombat] Refreshing Spring Water")
    env.missing = { food = 5000, drink = 5000 }
    -- Nothing covers it: the strongest the character can use (Cured Ham Steak needs level 35).
    env.chosen = {}
    expect(CS.Resolve(eat, env)).to_equal("/use [nocombat] Freshly Baked Bread\n/use [nocombat] Ice Cold Milk")
    expect(env.chosen.drink.restore).to_equal(835.2)
    env.missing = nil
    expect(CS.Resolve(eat, env)).to_equal("/use [nocombat] Tough Hunk of Bread\n/use [nocombat] Refreshing Spring Water")
  end)

  it("eats any food the bags hold, listed or not: by its use spell, else by the vendored food and drink lists", function()
    local items = { { id = 787, name = "Slitherskin Mackerel", minLevel = 5, spell = "Food" },
      { id = 1205, name = "Melon Juice", minLevel = 15 }, { id = 118, name = "Minor Healing Potion", minLevel = 1, spell = "Healing Potion" },
      { id = 1251, name = "Linen Bandage", minLevel = 1, spell = "First Aid" } }
    local env = { level = 24, consumables = function() return items end, known = function() return true end,
      supplies = { food = { 4540, 787 }, drink = { 159, 1205 } } }
    local eat = "/use [nocombat] {?food:4540}\n/use [nocombat] {?drink:159}"
    expect(CS.Resolve(eat, env)).to_equal("/use [nocombat] Slitherskin Mackerel\n/use [nocombat] Melon Juice")
    -- The client gave no use spell: the vendored list still names the mackerel.
    items[1].spell = nil
    expect(CS.Resolve(eat, env)).to_equal("/use [nocombat] Slitherskin Mackerel\n/use [nocombat] Melon Juice")
    -- A potion or bandage is never food or drink.
    table.remove(items, 1)
    table.remove(items, 1)
    local body, why = CS.Resolve(eat, env)
    expect(body).to_be_nil()
    expect(why).to_equal("nothing")
  end)

  it("shows the food it eats, else the drink it drinks, else its done icon; never an unloaded item's question mark", function()
    local icons = { [4540] = 1001, [159] = 1002 }
    local eat = { name = "TAUR_EatDrink", learnedAt = 1, icon = "INV_Misc_Food_11", doneIcon = "Spell_Holy_Renew",
      body = "/use [nocombat] {?food:4540}\n/use [nocombat] {?drink:159}" }
    local env = { level = 22, known = function() return true end, itemIcon = function(id) return icons[id] or 134400 end,
      consumables = function() return { { id = 4540, name = "Tough Hunk of Bread", minLevel = 1, spell = "Food" },
        { id = 159, name = "Refreshing Spring Water", minLevel = 1, spell = "Drink" } } end }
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
    -- The food's icon has not loaded: the macro's own bread, not the question mark.
    icons[4540] = nil
    expect(shown(false, false)).to_equal("INV_Misc_Food_11")
    env.itemIcon = nil
    expect(shown(true, false)).to_equal("INV_Misc_Food_11")
    -- A macro with no food or drink keeps its own icon.
    expect(CS.Wanted({ { name = "TAUR_X", learnedAt = 1, icon = "INV_Potion_54", body = "/cast {1082}" } },
      { level = 22, known = function() return true end, spellName = api.SpellName })[1].icon).to_equal("INV_Potion_54")
  end)

  it("reads what a potion restores, the top of its range, and nothing for food or drink", function()
    expect(CS.PotionRestores("Use: Restores 140 to 180 health.")).to_equal({ health = 180 })
    expect(CS.PotionRestores("Use: Restores 1,050 to 1,750 mana.")).to_equal({ mana = 1750 })
    expect(CS.PotionRestores("Use: Instantly restores 100 health.")).to_equal({ health = 100 })
    expect(CS.PotionRestores("Use: Restores 61.2 health over 18 sec. Must remain seated while eating.")).to_equal({})
    expect(CS.PotionRestores(nil)).to_equal({})
  end)

  local PANIC = { name = "TAUR_Panic", learnedAt = 1, bar = false, key = "BUTTON5", icon = "INV_Potion_54", doneIcon = "INV_Misc_Coin_02",
    body = "/use [mod:shift] {?mpotion:3385|2455}\n/use [nomod:shift] {?hpotion:929|858|118}" }
  local function panic(bags, icons)
    local wanted = CS.Wanted({ PANIC }, { level = 22, known = function() return true end, consumables = function() return bags end,
      itemIcon = function(id) return (icons or {})[id] or 134400 end })
    return wanted[1] and wanted[1].body, wanted[1] and wanted[1].icon
  end

  it("uses the strongest healing potion it can use, and with shift the strongest mana potion, listed or not", function()
    local bags = {
      { id = 118, name = "Minor Healing Potion", minLevel = 1, text = "Use: Restores 70 to 90 health." },
      { id = 77001, name = "Forever Healing Draught", minLevel = 15, text = "Use: Restores 400 to 500 health." },
      { id = 3928, name = "Superior Healing Potion", minLevel = 35, text = "Use: Restores 700 to 900 health." },
      { id = 2455, name = "Minor Mana Potion", minLevel = 5, text = "Use: Restores 140 to 180 mana." },
      { id = 4540, name = "Tough Hunk of Bread", minLevel = 1, spell = "Food", text = "Use: Restores 61.2 health over 18 sec. Must remain seated while eating." },
    }
    local body, icon = panic(bags, { [77001] = 2001, [2455] = 2002 })
    expect(body).to_equal("/use [mod:shift] Minor Mana Potion\n/use [nomod:shift] Forever Healing Draught")
    expect(icon).to_equal(2001)
    -- Tooltips not read yet: the listed order, strongest first.
    body = panic({ { id = 118, name = "Minor Healing Potion", minLevel = 1 }, { id = 858, name = "Lesser Healing Potion", minLevel = 3 } })
    expect(body).to_equal("/use [nomod:shift] Lesser Healing Potion")
  end)

  it("shows the healing potion it uses, else the mana potion, else the coin with a do-nothing line; never the question mark", function()
    local heal = { id = 118, name = "Minor Healing Potion", minLevel = 1, text = "Use: Restores 70 to 90 health." }
    local mana = { id = 2455, name = "Minor Mana Potion", minLevel = 1, text = "Use: Restores 140 to 180 mana." }
    local _, icon = panic({ heal, mana }, { [118] = 3001, [2455] = 3002 })
    expect(icon).to_equal(3001)
    local body
    body, icon = panic({ mana }, { [2455] = 3002 })
    expect(body).to_equal("/use [mod:shift] Minor Mana Potion")
    expect(icon).to_equal(3002)
    _, icon = panic({ mana }, {})
    expect(icon).to_equal("INV_Potion_54")
    body, icon = panic({}, {})
    expect(body).to_equal(CS.NO_POTION)
    expect(icon).to_equal("INV_Misc_Coin_02")
  end)

  it("names the potion to buy for the level and the nearest vendor on this map that sells it, or says why none", function()
    local items = { [929] = { name = "Healing Potion", requiredLevel = 12, vendors = { 10, 11 } },
      [858] = { name = "Lesser Healing Potion", requiredLevel = 3, vendors = { 12 } }, [118] = { name = "Minor Healing Potion", requiredLevel = 1, vendors = {} } }
    local npcs = { [10] = { name = "Far Away", friendly = "AH", points = { { uiMapId = 1, x = 0.9, y = 0.9 } } },
      [11] = { name = "Near By", friendly = "H", points = { { uiMapId = 1, x = 0.5, y = 0.5 }, { uiMapId = 2, x = 0.1, y = 0.1 } } },
      [12] = { name = "Alliance Only", friendly = "A", points = { { uiMapId = 1, x = 0.4, y = 0.4 } } } }
    local env = { level = 22, faction = "Horde", here = { uiMapId = 1, x = 0.45, y = 0.45 },
      vendors = function(id) return items[id] end, npc = function(id) return npcs[id] end }
    local listed = "13446|3928|1710|929|858|118"
    expect(CS.BuyLine(listed, env)).to_equal("No healing potion in your bags: buy Healing Potion from Near By (50.0, 50.0).")
    env.here = { uiMapId = 3, x = 0.5, y = 0.5 }
    expect(CS.BuyLine(listed, env)).to_equal("No healing potion in your bags: buy Healing Potion; no vendor on this map sells it.")
    -- Its only vendor is Alliance.
    env.level = 5
    expect(CS.BuyLine(listed, env)).to_equal("No healing potion in your bags: buy Lesser Healing Potion; no vendor in the data sells it (alchemists make it).")
    env.level = 2
    expect(CS.BuyLine(listed, env)).to_equal("No healing potion in your bags: buy Minor Healing Potion; no vendor in the data sells it (alchemists make it).")
    env.vendors = nil
    expect(CS.BuyLine(listed, env)).to_equal("No healing potion in your bags: buy one; QuestieDB is not loaded, so no vendor is named.")
  end)

  it("casts a self-only buff on you alone, the group buff on your party, and shows the icon of the buff it casts", function()
    local names = { [1243] = "Power Word: Fortitude", [588] = "Inner Fire" }
    local wears = { player = { ["Power Word: Fortitude"] = true }, party1 = {} }
    local env = { known = function(id) return names[id] ~= nil end, spellName = function(id) return names[id] end,
      units = function() return { "player", "party1" } end,
      hasAura = function(unit, list) return wears[unit][list[1]] == true end }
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
    local wanted = CS.Wanted({ buff }, { level = 12, known = env.known, spellName = env.spellName,
      buff = { line = "[@player] Inner Fire", id = 588 }, spellIcon = function(spell) return spell == 588 and 135926 or 134400 end })
    expect(wanted[1].body).to_equal("/cast [@player] Inner Fire")
    expect(wanted[1].icon).to_equal(135926)
    wanted = CS.Wanted({ buff }, { level = 12, known = env.known, spellName = env.spellName,
      buff = { line = "[@player] Inner Fire", id = 588 }, spellIcon = function() return 134400 end })
    expect(wanted[1].icon).to_equal("Spell_Nature_Regeneration")
  end)
end)

describe("First setup on Turok", function()
  it("offers, after the wizard, the macros, their buttons and mouse buttons, saying what each slot holds now; nothing changes yet", function()
    game.slots[61], game.slots[1], game.slots[2] = "Attack", "Claw", "Rake"
    game.bindings.BUTTON5 = "TOGGLEAUTORUN"
    CS:Offer("login")
    expect(setupDialog().shown).to_equal(true)
    expect(game.writes).to_equal(0)
    local text = ns.CombatSetupConfirm.body.text
    expect(text:find("Main bar 1: Claw -> TAUR_Builder (Claw moves to Bar 2 button 2)", 1, true) ~= nil).to_equal(true)
    expect(text:find("Cat Form bar 1: empty -> TAUR_Builder", 1, true) ~= nil).to_equal(true)
    expect(text:find("Main bar 2: Rake -> TAUR_Finisher (Rake moves to Bar 2 button 3)", 1, true) ~= nil).to_equal(true)
    expect(text:find("Side mouse button 5: TAUR_Finisher (was TOGGLEAUTORUN)", 1, true) ~= nil).to_equal(true)
    expect(text:find("Middle mouse button: Interact", 1, true) ~= nil).to_equal(true)
    expect(text:find("account-wide: the mouse buttons change on every character", 1, true) ~= nil).to_equal(true)
  end)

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
    lootDialog():Hide()
    setupDialog():Hide()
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
  ns.Facade:Register("Window", { Report = function(_, tab, title, lines) reports[#reports + 1] = { tab = tab, title = title, lines = lines } end })

  it("offers a binding that differs even when every macro exists and is placed", function()
    click("TauracleCombatSetup", "Set up")
    lootDialog():Hide()
    expect(game.slots[64]).to_equal("TAUR_CatDash")
    expect(game.icons.TAUR_CatDash).to_equal("Ability_Druid_Dash")
    game.bindings.BUTTON5 = "MOVEFORWARD"
    CS:Offer("again")
    expect(setupDialog().shown).to_equal(true)
    local text = ns.CombatSetupConfirm.body.text
    expect(text:find("TAUR_Builder", 1, true) ~= nil).to_equal(true)
    expect(text:find("Side mouse button 5: TAUR_Finisher (was MOVEFORWARD)", 1, true) ~= nil).to_equal(true)
    click("TauracleCombatSetup", "Set up")
    lootDialog():Hide()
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
    expect(reports[#reports].lines[1]:find("off", 1, true) ~= nil).to_equal(true)
    ns.Features:Set("combatSetup", true)
    setupDialog():Hide()
    lootDialog():Hide()
  end)

  it("deletes the Tauracle macros the plan no longer names, keeps TAUR_Target and puts it on a free main-bar slot", function()
    setupDialog():Hide()
    game.macros.TAUR_Old, game.macros.TAUR_Target, game.slots[5] = "/cast Old", "/targetexact Kobold", "TAUR_Old"
    CS:Offer("again")
    local text = ns.CombatSetupConfirm.body.text
    expect(text:find("Delete unused macros: TAUR_Old", 1, true) ~= nil).to_equal(true)
    expect(text:find("Main bar 4: empty -> TAUR_Target", 1, true) ~= nil).to_equal(true)
    click("TauracleCombatSetup", "Set up")
    lootDialog():Hide()
    expect(game.macros.TAUR_Old).to_be_nil()
    expect(game.slots[5]).to_be_nil()
    expect(game.macros.TAUR_Target).to_equal("/targetexact Kobold")
    expect(game.slots[4]).to_equal("TAUR_Target")
    expect(last("combat-setup").data.deleted).to_equal("TAUR_Old")
  end)

  it("moves a bar macro off a slot it no longer belongs on", function()
    game.slots[1], game.slots[40] = nil, "TAUR_Builder"
    CS:Offer("again")
    local text = ns.CombatSetupConfirm.body.text
    expect(text:find("Main bar 1: empty -> TAUR_Builder", 1, true) ~= nil).to_equal(true)
    expect(text:find("Bar 5 button 4: TAUR_Builder -> empty", 1, true) ~= nil).to_equal(true)
    click("TauracleCombatSetup", "Set up")
    lootDialog():Hide()
    expect(game.slots[1]).to_equal("TAUR_Builder")
    expect(game.slots[40]).to_be_nil()
  end)

  it("a failure closing the settings window cannot abort the offer", function()
    game.bindings.BUTTON5 = "TOGGLEAUTORUN"
    local close, tried = api.CloseOptions, 0
    api.CloseOptions = function() tried = tried + 1 error("boom") end
    CS:Again()
    api.CloseOptions = close
    expect(tried).to_equal(1)
    expect(setupDialog().shown).to_equal(true)
    click("TauracleCombatSetup", "Not now")
    lootDialog():Hide()
  end)
end)

describe("Each macro's mouse button", function()
  local function text() return ns.CombatSetupConfirm.body.text end
  local function setUp()
    click("TauracleCombatSetup", "Set up")
    lootDialog():Hide()
  end

  it("is a per-character setting, the plan's key by default, offering the side and middle mouse buttons or none", function()
    ns.CombatSetupKeys(MACROS)
    local o = ns.Settings:Option("macroKeyTAUR_Finisher")
    expect(o.default).to_equal("BUTTON5")
    expect(o.perCharacter).to_equal(true)
    expect(o.kind).to_equal("choice")
    local values = {}
    for i, c in ipairs(o.choices()) do values[i] = c.value end
    expect(values).to_equal({ "none", "BUTTON3", "BUTTON4", "BUTTON5" })
    expect(ns.Settings:Option("macroKeyTAUR_Builder").default).to_equal("none")
    -- The menu lists a macro's key only for a plan that has the macro.
    ns.CombatSetupKeys({ { name = "TAUR_Other", key = "BUTTON4" } })
    expect(o.shown()).to_equal(true)
    expect(ns.Settings:Option("macroKeyTAUR_Other").shown()).to_equal(false)
  end)

  -- cant-fail-ok: the help text under the setting is what the player reads in Settings > Combat.
  it("explains the setting in words that read right whether the choice is a button or None", function()
    ns.CombatSetupKeys(MACROS)
    expect(ns.Settings:Option("macroKeyTAUR_Builder").description).to_equal("The mouse button that runs TAUR_Builder on this "
      .. "character, or None to leave it unbound. Combat setup offers to move the binding when you choose another, after you confirm.")
  end)

  it("a new key offers to move the binding there, clearing the old key, and remembers which key it bound", function()
    game.bindings.BUTTON5, game.bindings.BUTTON4 = "MACRO TAUR_Finisher", "MOVEFORWARD"
    setupDialog():Hide()
    ns.Settings:Set("macroKeyTAUR_Finisher", "BUTTON4")
    expect(setupDialog().shown).to_equal(true)
    expect(text():find("Side mouse button 4: TAUR_Finisher (was MOVEFORWARD)", 1, true) ~= nil).to_equal(true)
    expect(text():find("Side mouse button 5: nothing (was TAUR_Finisher)", 1, true) ~= nil).to_equal(true)
    setUp()
    expect(game.bindings.BUTTON4).to_equal("MACRO TAUR_Finisher")
    expect(game.bindings.BUTTON5).to_be_nil()
    expect(TauracleCharacter.combatSetup.bound.TAUR_Finisher).to_equal("BUTTON4")
  end)

  it("Set up again leaves a macro you bound to another key yourself", function()
    game.bindings.BUTTON4, game.bindings["CTRL-F"] = "MOVEFORWARD", "MACRO TAUR_Finisher"
    setupDialog():Hide()
    CS:Offer("again")
    expect(setupDialog().shown and text():find("TAUR_Finisher (was", 1, true) ~= nil).to_equal(false)
    setupDialog():Hide()
    expect(game.bindings.BUTTON4).to_equal("MOVEFORWARD")
    expect(game.bindings["CTRL-F"]).to_equal("MACRO TAUR_Finisher")
  end)

  it("a macro on the middle button takes it from Interact, which is then not offered back; none gives it back", function()
    ns.Settings:Set("macroKeyTAUR_Builder", "BUTTON3")
    expect(text():find("Middle mouse button: TAUR_Builder (was INTERACTTARGET)", 1, true) ~= nil).to_equal(true)
    setUp()
    expect(game.bindings.BUTTON3).to_equal("MACRO TAUR_Builder")
    CS:Offer("again")
    expect(setupDialog().shown and text():find("Interact", 1, true) ~= nil).to_equal(false)
    setupDialog():Hide()
    ns.Settings:Set("macroKeyTAUR_Builder", "none")
    expect(text():find("Middle mouse button: nothing (was TAUR_Builder)", 1, true) ~= nil).to_equal(true)
    setUp()
    expect(game.bindings.BUTTON3).to_be_nil()
    expect(TauracleCharacter.combatSetup.bound.TAUR_Builder).to_be_nil()
    CS:Offer("again")
    expect(text():find("Middle mouse button: Interact", 1, true) ~= nil).to_equal(true)
    setUp()
    expect(game.bindings.BUTTON3).to_equal("INTERACTTARGET")
    game.bindings["CTRL-F"] = nil
    ns.Settings:Set("macroKeyTAUR_Finisher", "BUTTON5")
    expect(text():find("Side mouse button 5: TAUR_Finisher", 1, true) ~= nil).to_equal(true)
    setUp()
    expect(game.bindings.BUTTON5).to_equal("MACRO TAUR_Finisher")
    expect(TauracleCharacter.combatSetup.bound.TAUR_Finisher).to_equal("BUTTON5")
  end)
end)

describe("The bar layout's slots for each macro", function()
  it("keep a macro on a slot only the layout gives it (Setup.lua passes BarLayout.MacroSlots to Layout)", function()
    local asked
    ns.Facade:Register("BarLayout", { MacroSlots = function(roles, class, macros)
      asked = { roles = roles, class = class, count = #macros }
      return { TAUR_Builder = { 1, 73, 97 } }
    end })
    local generated = ns.GeneratedPlan
    ns.GeneratedPlan = { barRoles = { classes = {} } }
    local playerClass = api.PlayerClass
    api.PlayerClass = function() return "DRUID" end
    setupDialog():Hide()
    game.slots[97] = "TAUR_Builder"
    CS:Offer("again")
    expect(asked.class).to_equal("DRUID")
    expect(asked.roles).to_equal(ns.GeneratedPlan.barRoles)
    expect(asked.count).to_equal(#MACROS)
    if setupDialog().shown then
      expect(ns.CombatSetupConfirm.body.text:find("TAUR_Builder -> empty", 1, true)).to_equal(nil)
      click("TauracleCombatSetup", "Set up")
      lootDialog():Hide()
    end
    expect(game.slots[97]).to_equal("TAUR_Builder")
    game.slots[97], ns.GeneratedPlan, api.PlayerClass = nil, generated, playerClass
    rawset(ns.Facade, "BarLayout", nil)
  end)
end)

-- The extra pages a macro marked `forms` also takes: the class's macroPages in the plan's bar roles, each kept while
-- the character knows one of that page's spells. The rogue's stealth entry is a fixture: the real data lists none.
local function withMacroPages(class, keys)
  local entry = {}
  for k, v in pairs(__roles.classes[class]) do entry[k] = v end
  entry.macroPages = keys
  return { classes = { [class] = entry } }
end
local ROGUE_STEALTH = withMacroPages("ROGUE", { "stealth" })
describe("The form pages a forms macro also takes", function()
  for _, case in ipairs({
    { what = "a druid knowing Cat Form", class = "DRUID", known = { 768 }, pages = { 7 } },
    { what = "a druid knowing Cat Form and Prowl", class = "DRUID", known = { 768, 5215 }, pages = { 7, 8 } },
    { what = "a druid knowing neither", class = "DRUID", known = {}, pages = {} },
    { what = "a druid knowing Bear Form only (not one of its macro pages)", class = "DRUID", known = { 5487 }, pages = {} },
    { what = "a rogue whose roles list stealth, knowing Stealth", class = "ROGUE", roles = ROGUE_STEALTH, known = { 1784 }, pages = { 7 } },
    { what = "a rogue whose roles list stealth, not knowing Stealth", class = "ROGUE", roles = ROGUE_STEALTH, known = {}, pages = {} },
    { what = "a rogue whose roles list no macro pages", class = "ROGUE", known = { 1784 }, pages = {} },
    { what = "a warrior (no macro pages) knowing its stances and the druid's form spells", class = "WARRIOR",
      known = { 2457, 71, 768, 5215 }, pages = {} },
    { what = "a class the roles do not list", class = "UNLISTED", known = { 768, 5215 }, pages = {} },
  }) do
    it("are the known macro pages for " .. case.what, function()
      local seen
      local layout, generated, playerClass, known = CS.Layout, ns.GeneratedPlan, api.PlayerClass, game.known
      CS.Layout = function(list, env)
        seen = env.formPages
        return layout(list, env)
      end
      ns.GeneratedPlan = { barRoles = case.roles or __roles }
      api.PlayerClass = function() return case.class end
      game.known = {}
      for _, id in ipairs(case.known) do game.known[id] = true end
      setupDialog():Hide()
      CS:Offer("again")
      CS.Layout, ns.GeneratedPlan, api.PlayerClass, game.known = layout, generated, playerClass, known
      setupDialog():Hide()
      expect(seen).to_equal(case.pages)
    end)
  end
end)

describe("TAUR_EatDrink follows health and mana", function()
  local EAT = { name = "TAUR_EatDrink", was = "TAUR_Eat", role = "utility", learnedAt = 1, bar = 12, icon = "INV_Misc_Food_11",
    doneIcon = "Spell_Holy_Renew", body = "/use [nocombat] {?food:4540}\n/use [nocombat] {?drink:159}" }
  local FOOD, DRINK = "/use [nocombat] Tough Hunk of Bread", "/use [nocombat] Refreshing Spring Water"
  local NOTHING = "# Tauracle: nothing to eat or drink now"
  -- Its own clock and timers: a timer runs when tick() passes its time, as C_Timer would.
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
    ns.Plan:Use({ sourcePriority = {}, macros = { MACROS[1], MACROS[2], MACROS[3], MACROS[4], EAT }, comboPoints = { finisherAt = 5 } })
    game.bags = { { id = 4540, name = "Tough Hunk of Bread", minLevel = 1, spell = "Food" },
      { id = 159, name = "Refreshing Spring Water", minLevel = 1, spell = "Drink" } }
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
    api.Macros = function() reads = reads + 1 return macros() end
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

  it("while the game hides health (Forever, out of combat too), eats while health still changes and stops once it holds still", function()
    local health = api.PlayerHealth
    api.PlayerHealth = function() return nil, nil, true end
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
    api.PlayerHealth = health
  end)

  it("ends in the sync that finds health still even when its timer runs early (time() counts whole seconds)", function()
    local health, now, early = api.PlayerHealth, api.Now, api.After
    api.PlayerHealth = function() return nil, nil, true end
    api.Now = function() return math.floor(clock) end
    api.After = function(seconds, fn) timers[#timers + 1] = { at = clock + seconds - 0.5, fn = fn } end
    ns.Events:Dispatch("UNIT_HEALTH", "player")
    tick(1)
    expect(game.macros.TAUR_EatDrink).to_equal(FOOD)
    tick(20)
    expect(game.macros.TAUR_EatDrink).to_equal(NOTHING)
    api.PlayerHealth, api.Now, api.After = health, now, early
  end)

  it("tries again at the next sync when the edit to stop eating did not take", function()
    local health, edit = api.PlayerHealth, api.EditMacro
    api.PlayerHealth = function() return nil, nil, true end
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
    api.PlayerHealth = health
  end)

  it("journals a vitals probe at most once a minute while the body eats or drinks, with the last minute's events", function()
    local health = api.PlayerHealth
    api.PlayerHealth = function() return nil, nil, true end
    local function probes()
      local list = {}
      for _, e in ipairs(TauracleJournal.entries) do if e.kind == "vitals-probe" then list[#list + 1] = e end end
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
    api.PlayerHealth = health
  end)

  it("while health is hidden, eats from the first health change and stops 8 s after the last of a regeneration's events", function()
    local health = api.PlayerHealth
    api.PlayerHealth = function() return nil, nil, true end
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
    api.PlayerHealth = health
  end)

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
    ns.Plan:Use({ sourcePriority = {}, macros = MACROS, comboPoints = { finisherAt = 5 } })
  end)
end)

describe("TAUR_Buff casts the next missing buff", function()
  local BUFF = { name = "TAUR_Buff", role = "utility", learnedAt = 1, bar = 11, icon = "Spell_Nature_Regeneration",
    doneIcon = "Achievement_GuildPerk_EverybodysFriend", body = "/cancelform [form]\n/cast {buff}" }
  local BUFFS = { { spells = { 1126, 5232 }, names = { 1126, 21849 } }, { spells = { 467, 782 }, names = { 467 } } }
  -- Who is near and what they wear: units in order, auras by unit (name -> true), `hidden` units read nil.
  local units, auras, hidden = { "player" }, { player = {} }, {}
  api.BuffUnits = function() return units end
  api.UnitHasAura = function(unit, names)
    if hidden[unit] then return nil end
    for _, name in ipairs(names) do if auras[unit] and auras[unit][name] then return true end end
    return false
  end
  local spellNames = { [1126] = "Mark of the Wild", [5232] = "Mark of the Wild", [21849] = "Gift of the Wild", [467] = "Thorns", [782] = "Thorns" }
  local spellName, after = api.SpellName, api.After
  local function aura(unit)
    ns.Events:Dispatch("UNIT_AURA", unit)
  end

  it("casts Mark of the Wild on you while you lack it, leaving the form first", function()
    api.SpellName = function(id) return spellNames[id] or spellName(id) end
    api.After = function(_, fn) fn() end
    game.known[1126], game.known[5232], game.known[467] = true, true, true
    ns.Plan:Use({ sourcePriority = {}, macros = { MACROS[1], MACROS[2], MACROS[3], MACROS[4], BUFF }, buffs = BUFFS, comboPoints = { finisherAt = 5 } })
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
    ns.Plan:Use({ sourcePriority = {}, macros = MACROS, comboPoints = { finisherAt = 5 } })
  end)
end)

describe("TAUR_Panic follows the bags", function()
  local PANIC = { name = "TAUR_Panic", role = "utility", learnedAt = 1, bar = false, key = "BUTTON5", icon = "INV_Potion_54",
    doneIcon = "INV_Misc_Coin_02", body = "/use [mod:shift] {?mpotion:3385|2455}\n/use [nomod:shift] {?hpotion:929|858|118}" }
  local HEAL = { id = 118, name = "Minor Healing Potion", minLevel = 1, text = "Use: Restores 70 to 90 health." }
  local MANA = { id = 2455, name = "Minor Mana Potion", minLevel = 1, text = "Use: Restores 140 to 180 mana." }
  local after, sections = api.After, nil
  local function bags(list)
    game.bags = list
    ns.Events:Dispatch("BAG_UPDATE_DELAYED")
  end

  it("is created with a do-nothing line and the coin while the bags hold no potion", function()
    api.After = function(_, fn) fn() end
    ns.Plan:Use({ sourcePriority = {}, macros = { MACROS[1], MACROS[2], MACROS[3], MACROS[4], PANIC }, comboPoints = { finisherAt = 5 } })
    bags({})
    expect(setupDialog().shown).to_equal(true)
    click("TauracleCombatSetup", "Set up")
    expect(game.macros.TAUR_Panic).to_equal(CS.NO_POTION)
    expect(game.icons.TAUR_Panic).to_equal("INV_Misc_Coin_02")
  end)

  it("uses the healing potion, shift the mana potion, as soon as the bags hold them, out of combat", function()
    game.itemIcons = { [118] = 4001, [2455] = 4002 }
    bags({ HEAL, MANA })
    expect(game.macros.TAUR_Panic).to_equal("/use [mod:shift] Minor Mana Potion\n/use [nomod:shift] Minor Healing Potion")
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
    window.Extend = function(_, tab, fn) if tab == "now" then sections = fn end end
    ns.Events:Dispatch("PLAYER_LOGIN")
    expect(#sections()).to_equal(0)
    bags({})
    expect(game.macros.TAUR_Panic).to_equal(CS.NO_POTION)
    expect(game.icons.TAUR_Panic).to_equal("INV_Misc_Coin_02")
    local shown = sections()
    expect(shown[1].title).to_equal("Potions")
    expect(shown[1].lines[1]).to_equal("No healing potion in your bags: buy one; QuestieDB is not loaded, so no vendor is named.")
    api.After = after
    game.macros.TAUR_Panic, game.free, game.bags, game.itemIcons = nil, game.free + 1, nil, nil
    ns.Plan:Use({ sourcePriority = {}, macros = MACROS, comboPoints = { finisherAt = 5 } })
    expect(#sections()).to_equal(0)
  end)
end)

describe("Login sync", function()
  local after, timers = api.After, {}
  -- Runs the timers due within `seconds`; the rest wait.
  local function run(seconds)
    local list, due = timers, {}
    timers = {}
    for _, t in ipairs(list) do if t.s <= seconds then due[#due + 1] = t.fn else timers[#timers + 1] = t end end
    for _, fn in ipairs(due) do fn() end
  end

  it("names the macros it edits, and compares bodies as the game returns them (a trailing newline, CRLF)", function()
    setupDialog():Hide()
    lootDialog():Hide()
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
    local PANIC = { name = "TAUR_Finisher", role = "finisher", learnedAt = 20, bar = 2, key = "BUTTON5",
      body = "#showtooltip\n/startattack\n/cast {1079}\n/cast [combat] {?20549}" }
    game.known[20549] = true
    ns.Plan:Use({ sourcePriority = {}, macros = { MACROS[1], PANIC, MACROS[3], MACROS[4] }, comboPoints = { finisherAt = 5 } })
    local writes = game.writes
    CS:Offer("login")
    expect(game.writes).to_equal(writes)
    expect(last("combat-setup").data.skipped:find("TAUR_Finisher:not loaded 20549", 1, true) ~= nil).to_equal(true)
    api.SpellName = function(id) return id == 20549 and "War Stomp" or spellName(id) end
    CS:Offer("login")
    expect(game.macros.TAUR_Finisher).to_equal("#showtooltip\n/startattack\n/cast Rip\n/cast [combat] War Stomp")
    api.SpellName, game.known[20549] = spellName, nil
    ns.Plan:Use({ sourcePriority = {}, macros = MACROS, comboPoints = { finisherAt = 5 } })
    CS:Offer("login")
  end)

  it("a bag change with only an edit due reads no bar slot", function()
    local actionAt, reads = api.ActionAt, 0
    api.ActionAt = function(slot) reads = reads + 1 return actionAt(slot) end
    game.macros.TAUR_Finisher = "/cast Old"
    CS:Offer("bags")
    api.ActionAt = actionAt
    expect(game.macros.TAUR_Finisher).to_equal("#showtooltip\n/startattack\n/cast Rip")
    expect(reads).to_equal(0)
  end)

  it("at login waits for the macros and spells to load (UPDATE_MACROS, SPELLS_CHANGED) before it syncs", function()
    api.After = function(s, fn) timers[#timers + 1] = { s = s, fn = fn } end
    -- The combat-setup entries only: the login also journals the bars and a vitals probe.
    local function syncs()
      local n = 0
      for _, e in ipairs(TauracleJournal.entries) do if e.kind == "combat-setup" then n = n + 1 end end
      return n
    end
    local count, all = syncs(), #TauracleJournal.entries
    ns.Events:Dispatch("PLAYER_ENTERING_WORLD", true, false)
    ns.Events:Dispatch("UPDATE_MACROS")
    run(5)
    expect(#TauracleJournal.entries).to_equal(all)
    ns.Events:Dispatch("SPELLS_CHANGED")
    run(5)
    expect(last("combat-setup").subject).to_equal("sync")
    expect(syncs()).to_equal(count + 1)
    run(60)
    expect(syncs()).to_equal(count + 1)
    api.After = after
  end)
end)

describe("The bars stay yours", function()
  local reports = {}
  ns.Facade.Window.Report = function(_, _, _, lines) reports[#reports + 1] = lines end
  api.PlaceSaved = function(action, slot)
    if game.inCombat or game.slots[slot] or (action.kind == "macro" and not game.macros[action.name]) then return false end
    write()
    game.slots[slot] = action.name
    return true
  end
  local function has(text, line) return string.find(text, line, 1, true) ~= nil end

  local movedTo
  it("keeps a button for a spell a placed macro casts, on the main bar and the form page it sits on", function()
    setupDialog():Hide()
    lootDialog():Hide()
    game.slots[7], game.slots[76], game.slots[80], game.slots[73] = "Rip", "Rip", "Claw", "Wrath"
    CS:Offer("again")
    local text = ns.CombatSetupConfirm.body.text
    expect(has(text, "Rip -> empty")).to_equal(false)
    expect(has(text, "Claw -> empty")).to_equal(false)
    expect(has(text, "Cat Form bar 1: Wrath -> TAUR_Builder (Wrath moves to")).to_equal(true)
    click("TauracleCombatSetup", "Set up")
    lootDialog():Hide()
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
    click("TauracleCombatSetup", "Set up")
    lootDialog():Hide()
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
    -- Set up again, then bind a key yourself: Undo leaves it and says so.
    CS:Offer("again")
    click("TauracleCombatSetup", "Set up")
    lootDialog():Hide()
    game.bindings.BUTTON5 = "TOGGLEAUTORUN"
    CS:Undo()
    expect(game.bindings.BUTTON5).to_equal("TOGGLEAUTORUN")
    expect(game.bindings.BUTTON3).to_be_nil()
    expect(last("combat-setup").data.bindingsChanged).to_equal("BUTTON5")
    local lines = reports[#reports]
    expect(lines[#lines]).to_equal("Key bindings left as you changed them since: Side mouse button 5")
  end)

  it("journals every bar slot at login, only when the bars changed", function()
    local function entries(kind)
      local n = 0
      for _, e in ipairs(TauracleJournal.entries) do if e.kind == kind then n = n + 1 end end
      return n
    end
    local function login()
      ns.Events:Dispatch("PLAYER_ENTERING_WORLD", true, false)
      ns.Events:Dispatch("UPDATE_MACROS")
      ns.Events:Dispatch("SPELLS_CHANGED")
    end
    login()
    setupDialog():Hide()
    lootDialog():Hide()
    local e = last("bars")
    expect(e.subject).to_equal("login")
    expect(has(e.data.slots, "1=macro:TAUR_Builder")).to_equal(true)
    expect(has(e.data.slots, "7=spell:Rip")).to_equal(true)
    expect(last("vitals-probe").subject).to_equal("login")
    local count = entries("bars")
    login()
    expect(entries("bars")).to_equal(count)
    game.slots[11] = "Wrath"
    login()
    expect(entries("bars")).to_equal(count + 1)
    expect(has(last("bars").data.slots, "11=spell:Wrath")).to_equal(true)
    game.slots[11] = nil
    setupDialog():Hide()
    lootDialog():Hide()
  end)

  -- Set up again (the bars too when they differ), answering the loot confirm when it shows.
  local function setUp(loot)
    setupDialog():Hide()
    lootDialog():Hide()
    CS:Offer("again")
    if setupDialog().shown then click("TauracleCombatSetup", "Set up") end
    if lootDialog().shown then click("TauracleLootSettings", loot) end
  end
  -- A /reload: the saved character table comes back as a copy, nothing else of this session.
  local function reload()
    local function copy(t)
      if type(t) ~= "table" then return t end
      local out = {}
      for k, v in pairs(t) do out[k] = copy(v) end
      return out
    end
    TauracleCharacter = copy(TauracleCharacter)
  end

  -- Which CVar the player changes after the setup (to SoftTargetInteract 2, autoLootDefault 0), x a reload between.
  for _, since in ipairs({ "none", "autoLootDefault", "SoftTargetInteract" }) do
    for _, reloaded in ipairs({ false, true }) do
      it(string.format("Undo puts back the loot settings the setup turned on (player changed %s since, reload %s)", since, tostring(reloaded)), function()
        game.cvars.autoLootDefault, game.cvars.SoftTargetInteract = "0", "1"
        setUp("Turn on")
        expect(game.cvars.autoLootDefault).to_equal("1")
        expect(game.cvars.SoftTargetInteract).to_equal("3")
        if reloaded then reload() end
        local mine = { autoLootDefault = "0", SoftTargetInteract = "2" }
        if since ~= "none" then game.cvars[since] = mine[since] end
        CS:Undo()
        expect(game.cvars.autoLootDefault).to_equal("0")
        expect(game.cvars.SoftTargetInteract).to_equal(since == "SoftTargetInteract" and "2" or "1")
        local data, lines = last("combat-setup").data, reports[#reports]
        expect(data.cvars).to_equal(({ none = "autoLootDefault:0,SoftTargetInteract:1", autoLootDefault = "SoftTargetInteract:1",
          SoftTargetInteract = "autoLootDefault:0" })[since])
        expect(data.cvarsChanged).to_equal(since == "none" and "" or since)
        local put = { none = "Loot settings put back: Auto loot (autoLootDefault 0), Interact key (SoftTargetInteract 1)",
          autoLootDefault = "Loot settings put back: Interact key (SoftTargetInteract 1)",
          SoftTargetInteract = "Loot settings put back: Auto loot (autoLootDefault 0)" }
        expect(table.concat(lines, "\n"):find(put[since], 1, true) ~= nil).to_equal(true)
        if since ~= "none" then
          expect(lines[#lines]).to_equal("Loot settings left as you changed them since: "
            .. (since == "autoLootDefault" and "Auto loot" or "Interact key"))
        end
        -- Undone once: a second Undo has nothing left.
        CS:Undo()
        expect(reports[#reports][1]).to_equal("No setup to undo.")
      end)
    end
  end

  it("Undo puts back only the loot setting the setup changed", function()
    game.cvars.autoLootDefault, game.cvars.SoftTargetInteract = "1", "1"
    setUp("Turn on")
    expect(game.cvars.SoftTargetInteract).to_equal("3")
    CS:Undo()
    expect(game.cvars.autoLootDefault).to_equal("1")
    expect(game.cvars.SoftTargetInteract).to_equal("1")
    expect(last("combat-setup").data.cvars).to_equal("SoftTargetInteract:1")
  end)

  it("a setup that changed no loot setting leaves them on Undo, even after an earlier setup that did", function()
    game.cvars.autoLootDefault, game.cvars.SoftTargetInteract = "0", "1"
    setUp("Turn on")
    game.slots[1] = nil
    setUp("Turn on")
    expect(lootDialog().shown).to_equal(false)
    CS:Undo()
    expect(game.cvars.autoLootDefault).to_equal("1")
    expect(game.cvars.SoftTargetInteract).to_equal("3")
    expect(last("combat-setup").data.cvars).to_equal("")
    expect(table.concat(reports[#reports], "\n"):find("Loot settings", 1, true)).to_be_nil()
  end)

  it("declining the loot settings leaves nothing for Undo to put back", function()
    game.cvars.autoLootDefault, game.cvars.SoftTargetInteract = "0", "1"
    setUp("Not now")
    expect(game.cvars.autoLootDefault).to_equal("0")
    game.cvars.autoLootDefault = "1"
    CS:Undo()
    expect(game.cvars.autoLootDefault).to_equal("1")
    expect(last("combat-setup").data.cvars).to_equal("")
  end)
end)

describe("ClientApi writes", function()
  it("refuse in combat, and never call the game", function()
    local calls = 0
    local saved = {}
    for _, name in ipairs({ "CreateMacro", "EditMacro", "DeleteMacro", "PickupMacro", "PickupAction", "PlaceAction", "SetBinding", "SetBindingMacro", "SaveBindings", "InCombatLockdown" }) do
      saved[name] = _G[name]
      _G[name] = function() calls = calls + 1 return true end
    end
    _G.InCombatLockdown = function() return true end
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
    for name, fn in pairs(saved) do _G[name] = fn end
  end)

  it("put a saved spell, item or macro back on an empty slot, and refuse one the game cannot pick up", function()
    local names = { "InCombatLockdown", "HasAction", "GetCursorInfo", "PickupSpell", "PickupItem", "PickupMacro", "PlaceAction", "ClearCursor" }
    local saved, spell, item = {}, C_Spell, C_Item
    for _, name in ipairs(names) do saved[name] = _G[name] end
    local slots, cursor, macros = {}, nil, { TAUR_Builder = true }
    _G.InCombatLockdown = function() return false end
    _G.HasAction = function(slot) return slots[slot] ~= nil end
    _G.GetCursorInfo = function() return cursor end
    _G.PickupSpell = function(id) cursor = "spell:" .. id end
    _G.PickupItem = function(id) cursor = "item:" .. id end
    _G.PickupMacro = function(name) if macros[name] then cursor = "macro:" .. name end end
    _G.PlaceAction = function(slot) slots[slot], cursor = cursor, nil end
    _G.ClearCursor = function() cursor = nil end
    C_Spell, C_Item = nil, nil
    api.InCombat, api.HasAction = real.InCombat, real.HasAction
    expect(real.PlaceSaved({ kind = "spell", id = 1079 }, 7)).to_equal(true)
    expect(slots[7]).to_equal("spell:1079")
    expect(real.PlaceSaved({ kind = "item", id = 4540 }, 7)).to_equal(false)
    expect(real.PlaceSaved({ kind = "item", id = 4540 }, 8)).to_equal(true)
    expect(real.PlaceSaved({ kind = "macro", name = "TAUR_Gone" }, 9)).to_equal(false)
    expect(real.PlaceSaved({ kind = "macro", name = "TAUR_Builder" }, 9)).to_equal(true)
    expect(real.PlaceSaved({ kind = "flyout", id = 9 }, 10)).to_equal(false)
    for _, name in ipairs(names) do _G[name] = saved[name] end
    C_Spell, C_Item = spell, item
  end)
end)
