-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Settings/Options.lua
-- loads: addon/Tauracle/Kernel/Notices.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Features/CombatSetup/Service.lua
-- loads: addon/Tauracle/Features/BarLayout/Service.lua
-- loads: addon/Tauracle/Features/BarLayout/Preview.lua
-- json: data/research/bar-roles.json __roles
-- json: data/research/druid-feral.json __feral
-- json: data/research/shared-macros.json __shared

-- The druid's plan macros as tools/plan.mjs builds them: the spec's, then the shared ones and the druid's.
for _, list in ipairs({ __shared.macros, __shared.classes.DRUID.macros }) do
  for _, m in ipairs(list) do __feral.macros[#__feral.macros + 1] = m end
end

local ns = __addon_ns
local api = ns.ClientApi
TauracleJournal = nil
ns.Journal:Init()
ns.Settings:Use(ns.SettingsAdapters.Memory.New())
ns.GeneratedPlan = { barRoles = __roles }

local character = {}
ns.Plan.Get = function() return { macros = __feral.macros } end
ns.Plan.Character = function() return character end

local NAMES = { [768] = "Cat Form", [1082] = "Claw", [5221] = "Shred", [1079] = "Rip", [6603] = "Attack", [20549] = "War Stomp", [5185] = "Healing Touch" }
local book = { { name = "Attack", id = 6603 }, { name = "Cat Form", id = 768 }, { name = "Claw", id = 1082 },
  { name = "Healing Touch", id = 5187 }, { name = "War Stomp", id = 20549 } }
local slots = { [1] = { kind = "macro", name = "TAUR_Attack" }, [73] = { kind = "macro", name = "TAUR_Attack" },
  [5] = { kind = "spell", id = 5185, name = "Healing Touch" } }
local writes = 0
api.Now = function() return 100 end
api.After = function(_, fn) fn() end
api.PlayerClass = function() return "DRUID" end
api.SpecGroups = function() return 2, 2 end
api.TalentTabs = function() return { { name = "Balance", points = 0 }, { name = "Feral Combat", points = 11 } } end
api.ActionAt = function(slot) return slots[slot] end
api.Macros = function() return { list = { { name = "TAUR_Attack" }, { name = "TAUR_Panic" } }, free = 10 } end
api.SpellbookTop = function() return book end
api.KnownSpell = function(id) return id == 768 or id == 1082 or id == 20549 or id == 6603 or id == 5185 end
api.SpellName = function(id) return NAMES[id] end
api.SpellSubtext = function(id) return id == 5187 and "Rank 3" or "Rank 1" end
api.ItemCount = function(id) return id == 6948 and 1 or 0 end
api.ItemName = function() return "Hearthstone" end
api.BindingAction = function(key) return ({ BUTTON4 = "MACRO TAUR_Heal", BUTTON5 = "MACRO TAUR_Panic" })[key] or "" end
for _, name in ipairs({ "PlaceAction", "PickupAction", "ClearAction", "MoveAction", "PlaceMacro", "PlaceSaved" }) do
  api[name] = function() writes = writes + 1 end
end
local shown
ns.Facade.BarLayout.ShowText = function(text) shown = text end

local function last(kind)
  local entries = TauracleJournal.entries
  for i = #entries, 1, -1 do if entries[i].kind == kind then return entries[i] end end
end

describe("Bar layout preview in the game", function()
  it("shows the layout for the spec in use, the dual spec named, and journals the whole slot map; writes nothing", function()
    ns.Facade.BarLayout:Preview()
    expect(string.find(shown, "spec 2 of 2, Feral Combat (11 points)", 1, true) ~= nil).to_equal(true)
    expect(string.find(shown, "Healing Touch (Rank 1) -> Healing Touch (Rank 3) (highest rank)", 1, true) == nil).to_equal(true)
    expect(string.find(shown, "Healing Touch: also on Side mouse button 4 inside TAUR_Heal.", 1, true) ~= nil).to_equal(true)
    -- TAUR_Panic casts no spell (War Stomp is cast by hand): only potions.
    expect(string.find(shown, "inside TAUR_Panic", 1, true)).to_equal(nil)
    local e = last("bar-layout-preview")
    expect(e.data.spec).to_equal("spec 2 of 2, Feral Combat (11 points)")
    expect(string.find(e.data.slots, "78=spell:Claw:1082", 1, true) ~= nil).to_equal(true)
    expect(string.find(e.data.slots, "5=spell:Healing Touch:5185", 1, true) ~= nil).to_equal(true)
    expect(string.find(e.data.slots, "Hearthstone", 1, true)).to_equal(nil)
    expect(writes).to_equal(0)
  end)

  it("says in a notice, once, what a new spell or rank brings, and lists it first in the next preview", function()
    book[#book + 1] = { name = "Rake", id = 1822 }
    book[4] = { name = "Healing Touch", id = 5188 }
    local before = #ns.Notices:Recent()
    ns.Events:Dispatch("SPELLS_CHANGED")
    expect(#ns.Notices:Recent()).to_equal(before + 1)
    expect(ns.Notices:Recent()[1].text).to_equal("Tauracle: new for your bars: Healing Touch, Rake. Tools tab, Preview bar layout, shows where each goes.")
    ns.Events:Dispatch("LEARNED_SPELL_IN_SKILL_LINE")
    expect(#ns.Notices:Recent()).to_equal(before + 1)
    ns.Facade.BarLayout:Preview()
    expect(string.match(shown, "\n([^\n]*)")).to_equal("New since last layout: Healing Touch (new rank), Rake")
    ns.Events:Dispatch("SPELLS_CHANGED")
    expect(#ns.Notices:Recent()).to_equal(before + 1)
  end)

  it("names the mouse button the player chose for a macro, not the plan's", function()
    ns.Settings:Define({ key = "macroKeyTAUR_Heal", kind = "choice", group = "Combat", label = "TAUR_Heal mouse button",
      description = "test", default = "BUTTON4", perCharacter = true,
      recommended = { fast = "BUTTON4", safe = "BUTTON4", complete = "BUTTON4" } })
    local bindings = { BUTTON3 = "MACRO TAUR_Heal", BUTTON5 = "MACRO TAUR_Panic" }
    api.BindingAction = function(key) return bindings[key] or "" end
    ns.Settings:Set("macroKeyTAUR_Heal", "BUTTON3")
    ns.Facade.BarLayout:Preview()
    expect(string.find(shown, "Healing Touch: also on Middle mouse button inside TAUR_Heal.", 1, true) ~= nil).to_equal(true)
    ns.Settings:Set("macroKeyTAUR_Heal", "none")
    ns.Facade.BarLayout:Preview()
    expect(string.find(shown, "inside TAUR_Heal", 1, true)).to_equal(nil)
  end)

  it("says in the Tools tab when the plan has no bar roles", function()
    local reported
    ns.Facade:Register("Window", { Report = function(_, tab, title, lines) reported = lines[1] end })
    ns.GeneratedPlan = {}
    ns.Facade.BarLayout:Preview()
    expect(reported).to_equal("No bar roles in the plan: run node tools/plan.mjs, then /reload.")
    ns.GeneratedPlan = { barRoles = __roles }
  end)
end)
