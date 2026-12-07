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

-- The Feral (Damage) plan macros as tools/plan.mjs builds them: the shared ones, then the druid's that name the spec.
__feral.macros = {}
for _, list in ipairs({ __shared.macros, __shared.classes.DRUID.macros }) do
  for _, m in ipairs(list) do
    local mine = m.specs == nil
    for _, s in ipairs(m.specs or {}) do if s == __feral.spec then mine = true end end
    if mine then __feral.macros[#__feral.macros + 1] = m end
  end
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
api.KnowsSpell = function(id) return id == 768 or id == 1082 or id == 20549 or id == 6603 or id == 5185 end
api.SpellName = function(id) return NAMES[id] end
api.FormIndex = function(id) return id == 768 and 1 or nil end
api.StanceSpells = function() return { { id = 768, name = "Cat Form" } } end
api.SpellSubtext = function(id) return id == 5187 and "Rank 3" or "Rank 1" end
api.ItemCount = function(id) return id == 6948 and 1 or 0 end
api.ItemName = function() return "Hearthstone" end
local bag, mounts = {}, {}
api.BagUsables = function() return bag end
api.KnownMounts = function() return mounts end
api.PlayerLevel = function() return 24 end
api.PlayerFaction = function() return "Horde" end
api.BindingAction = function(key) return ({ BUTTON4 = "MACRO TAUR_Heal", BUTTON5 = "MACRO TAUR_Panic" })[key] or "" end
for _, name in ipairs({ "PlaceAction", "PickupAction", "ClearAction", "MoveAction", "PlaceMacro", "PlaceSaved" }) do
  api[name] = function() writes = writes + 1 end
end
local shown
ns.Facade.BarLayout.ShowText = function(text) shown = text end
local offers = {}
ns.Facade.BarLayout.OfferPreview = function(text, open) offers[#offers + 1] = { text = text, open = open } end

local function last(kind)
  local entries = TauracleJournal.entries
  for i = #entries, 1, -1 do if entries[i].kind == kind then return entries[i] end end
end

describe("Bar layout preview in the game", function()
  it("shows the layout for the spec in use, the dual spec named, the highest rank known, and journals the whole slot map; writes nothing", function()
    ns.Facade.BarLayout:Preview()
    expect(string.find(shown, "spec 2 of 2, Feral Combat (11 points)", 1, true) ~= nil).to_equal(true)
    expect(string.find(shown, "Healing Touch (Rank 1) -> Healing Touch (Rank 3) (highest rank)", 1, true) ~= nil).to_equal(true)
    expect(string.find(shown, "Healing Touch: also on Side mouse button 4 inside TAUR_Heal.", 1, true) ~= nil).to_equal(true)
    -- TAUR_Panic casts no spell (War Stomp is cast by hand): only potions.
    expect(string.find(shown, "inside TAUR_Panic", 1, true)).to_equal(nil)
    local e = last("bar-layout-preview")
    expect(e.data.spec).to_equal("spec 2 of 2, Feral Combat (11 points)")
    expect(string.find(e.data.slots, "78=spell:Claw:1082", 1, true) ~= nil).to_equal(true)
    expect(string.find(e.data.slots, "5=spell:Healing Touch:5187", 1, true) ~= nil).to_equal(true)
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

  it("offers the preview once a spell is learned or a level gained, and writes nothing until the player applies it", function()
    offers = {}
    ns.Facade.BarLayout:Preview()
    ns.Events:Dispatch("LEARNED_SPELL_IN_SKILL_LINE")
    expect(#offers).to_equal(0)
    book[#book + 1] = { name = "Cower", id = 8998 }
    ns.Events:Dispatch("LEARNED_SPELL_IN_SKILL_LINE")
    expect(#offers).to_equal(1)
    expect(offers[1].text).to_equal("New for your bars: Cower. See where each goes in the bar layout preview? Your bars change only when you click Apply this layout there.")
    expect(writes).to_equal(0)
    shown = nil
    offers[1].open()
    expect(string.match(shown, "\n([^\n]*)")).to_equal("New since last layout: Cower")
    expect(string.find(shown, "Cat Form bar 7: empty -> Cower", 1, true) ~= nil).to_equal(true)
    expect(writes).to_equal(0)
    book[#book + 1] = { name = "Challenging Roar", id = 5209 }
    ns.Events:Dispatch("PLAYER_LEVEL_UP", 28)
    expect(#offers).to_equal(2)
    expect(writes).to_equal(0)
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

  it("steps the play profile with the preview's Profile button and shows the preview again for it, writing nothing", function()
    expect(ns.Settings:Get("playProfile")).to_equal("auto")
    expect(ns.Settings:Option("playProfile").shown()).to_equal(true)
    local before = writes
    shown = nil
    ns.Facade.BarLayout:NextProfile()
    expect(ns.Settings:Get("playProfile")).to_equal("tank")
    expect(ns.Plan:Profile()).to_equal("tank")
    expect(string.find(shown, "Play profile: Tank. Change it with the Profile button or in Settings, Combat.", 1, true) ~= nil).to_equal(true)
    expect(last("bar-layout").data.profile).to_equal("tank")
    ns.Facade.BarLayout:NextProfile()
    expect(ns.Settings:Get("playProfile")).to_equal("healer")
    ns.Facade.BarLayout:NextProfile()
    expect(ns.Settings:Get("playProfile")).to_equal("auto")
    expect(ns.Plan:Profile()).to_equal(nil)
    expect(string.find(shown, "Play profile: Auto (solo or group).", 1, true) ~= nil).to_equal(true)
    expect(writes).to_equal(before)
  end)

  it("offers no profile to a class the bar roles give none", function()
    api.PlayerClass = function() return "WARRIOR" end
    expect(ns.Settings:Option("playProfile").shown()).to_equal(false)
    api.PlayerClass = function() return "DRUID" end
  end)

  it("says on the Now tab how to leave the form while in one, and nothing out of form", function()
    local inForm = false
    api.InForm = function() return inForm end
    expect(ns.Facade.BarLayout:FormSections()).to_equal({})
    inForm = true
    local sections = ns.Facade.BarLayout:FormSections()
    expect(sections[1].title).to_equal("Form")
    expect(string.find(sections[1].lines[1], "Leave a form: Ctrl with key 1 (TAUR_Attack)", 1, true) ~= nil).to_equal(true)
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

describe("Bar layout apply and undo in the game", function()
  local Layout = ns.Facade.BarLayout
  local held, fighting, reported = false, false, nil
  ns.Facade.Window.Report = function(_, _, _, lines) reported = lines end
  api.ModifierHeld = function() return held end
  api.InCombat = function() return fighting end
  -- The game's rules for each write: never in combat, never onto a slot holding something.
  api.MoveAction = function(from, to)
    if fighting or slots[to] or not slots[from] then return false end
    slots[to], slots[from] = slots[from], nil
    return true
  end
  api.ClearAction = function(slot)
    if fighting then return false end
    slots[slot] = nil
    return true
  end
  api.PlaceSaved = function(a, slot)
    if fighting or slots[slot] or (a.kind == "spell" and not a.id) then return false end
    slots[slot] = { kind = a.kind, id = a.id, name = a.name }
    return true
  end

  local function bars()
    local copy = {}
    for slot = 1, 120 do copy[slot] = slots[slot] end
    return copy
  end
  local function unchanged(before)
    for slot = 1, 120 do if not Layout.Same(slots[slot], before[slot]) then return "slot " .. slot end end
    return "unchanged"
  end

  it("writes nothing while Ctrl is held, in combat, or with the setting off", function()
    Layout:Preview()
    local before = bars()
    held = true
    Layout:Apply()
    expect(reported[1]).to_equal("Ctrl is held: nothing changed.")
    held, fighting = false, true
    Layout:Apply()
    expect(reported[1]).to_equal("In combat: apply or undo the bar layout after the fight. Nothing changed.")
    fighting = false
    ns.Settings:Set("barLayoutApply", false)
    Layout:Apply()
    expect(reported[1]).to_equal("Bar layout apply is off: turn it on in Settings, Combat.")
    ns.Settings:Set("barLayoutApply", true)
    expect(unchanged(before)).to_equal("unchanged")
  end)

  it("writes nothing when the bars changed since the preview, and shows them as they are", function()
    Layout:Preview()
    -- Cat Form key 3, which the preview gives Rake.
    slots[75] = { kind = "spell", id = 774, name = "Rejuvenation" }
    local before = bars()
    shown = nil
    Layout:Apply()
    expect(unchanged(before)).to_equal("unchanged")
    expect(string.find(reported[1], "nothing changed", 1, true) ~= nil).to_equal(true)
    expect(shown ~= nil).to_equal(true)
    slots[75] = nil
  end)

  it("makes exactly the preview's changes, saves each listed slot for Undo, and journals what it did", function()
    Layout:Preview()
    local before = bars()
    local result = Layout.Propose(Layout:Read())
    expect(#result.changes > 0).to_equal(true)
    Layout:Apply()
    local listed = {}
    for _, c in ipairs(result.changes) do
      listed[c.slot] = true
      expect(Layout.Same(slots[c.slot], c.to)).to_equal(true)
    end
    for slot = 1, 120 do
      if not listed[slot] then expect(Layout.Same(slots[slot], before[slot])).to_equal(true) end
    end
    local undo = character.barLayout.undo
    expect(#undo.slots).to_equal(#result.changes)
    for _, slot in ipairs(undo.slots) do expect(Layout.Same(undo.before[slot], before[slot])).to_equal(true) end
    local e = last("bar-layout")
    expect(e.subject).to_equal("apply")
    expect(e.data.changes).to_equal(#result.changes)
    expect(e.data.failed).to_equal("")
    expect(string.find(e.data.placed, "78=Claw", 1, true) ~= nil).to_equal(true)
    expect(#Layout.Propose(Layout:Read()).changes).to_equal(0)
  end)

  it("Undo puts every slot back and forgets the apply", function()
    local applied = character.barLayout.undo
    local before = {}
    for slot = 1, 120 do before[slot] = slots[slot] end
    for _, slot in ipairs(applied.slots) do before[slot] = applied.before[slot] end
    Layout:Undo()
    expect(unchanged(before)).to_equal("unchanged")
    expect(character.barLayout.undo).to_equal(nil)
    local e = last("bar-layout")
    expect(e.subject).to_equal("undo")
    expect(e.data.failed).to_equal("")
    expect(e.data.changed).to_equal("")
    Layout:Undo()
    expect(reported[1]).to_equal("No bar layout to undo.")
  end)

  it("Undo leaves a slot you changed since and says so", function()
    Layout:Preview()
    Layout:Apply()
    slots[78] = { kind = "spell", id = 5185, name = "Healing Touch" }
    Layout:Undo()
    expect(slots[78].name).to_equal("Healing Touch")
    expect(last("bar-layout").data.changed).to_equal("78")
    expect(reported[#reported]).to_equal("Left as you changed them since: Cat Form bar 6")
  end)

  -- Moonfire learned between two applies: the second apply places it, the first apply's changes stay undoable.
  local function learnMoonfire()
    book[#book + 1] = { name = "Moonfire", id = 8921 }
    NAMES[8921] = "Moonfire"
  end

  it("Undo after a second apply puts the bars back as they were before the first", function()
    for slot = 1, 120 do slots[slot] = nil end
    slots[1], slots[73], slots[5] = { kind = "macro", name = "TAUR_Attack" }, { kind = "macro", name = "TAUR_Attack" },
      { kind = "spell", id = 5185, name = "Healing Touch" }
    local first = bars()
    Layout:Preview()
    Layout:Apply()
    learnMoonfire()
    local second = Layout.Propose(Layout:Read())
    expect(#second.changes > 0).to_equal(true)
    Layout:Preview()
    Layout:Apply()
    expect(last("bar-layout").data.failed).to_equal("")
    Layout:Undo()
    expect(unchanged(first)).to_equal("unchanged")
    expect(last("bar-layout").data.changed).to_equal("")
  end)

  it("Undo after a second apply leaves a slot of the first you changed between them, and names it", function()
    -- The Hearthstone on Cat Form key 3, which the first apply moves for Rake.
    slots[75] = { kind = "item", id = 6948, name = "Hearthstone" }
    local first = bars()
    Layout:Preview()
    Layout:Apply()
    local hearthAt
    for slot = 76, 84 do if slots[slot] and slots[slot].name == "Hearthstone" then hearthAt = slot end end
    expect(hearthAt ~= nil).to_equal(true)
    slots[hearthAt] = { kind = "spell", id = 774, name = "Rejuvenation" }
    book[#book + 1] = { name = "Faerie Fire", id = 770 }
    NAMES[770] = "Faerie Fire"
    expect(#Layout.Propose(Layout:Read()).changes > 0).to_equal(true)
    Layout:Preview()
    Layout:Apply()
    Layout:Undo()
    expect(slots[hearthAt].name).to_equal("Rejuvenation")
    expect(last("bar-layout").data.changed).to_equal(tostring(hearthAt))
    expect(slots[75].name).to_equal("Hearthstone")
    for slot = 1, 120 do
      if slot ~= hearthAt then expect(Layout.Same(slots[slot], first[slot])).to_equal(true) end
    end
  end)

  it("a write that throws stops the apply, is reported, and the journal counts no write as taken", function()
    for slot = 1, 120 do slots[slot] = nil end
    slots[1], slots[73] = { kind = "macro", name = "TAUR_Attack" }, { kind = "macro", name = "TAUR_Attack" }
    Layout:Preview()
    local saved = { api.MoveAction, api.ClearAction, api.PlaceSaved, api.OnError }
    local errors = {}
    api.OnError = function(where, message) errors[#errors + 1] = where .. ": " .. message end
    local function locked() error("action bars locked", 0) end
    api.MoveAction, api.ClearAction, api.PlaceSaved = locked, locked, locked
    Layout:Apply()
    api.MoveAction, api.ClearAction, api.PlaceSaved, api.OnError = saved[1], saved[2], saved[3], saved[4]
    expect(errors).to_equal({ "BarLayout write: action bars locked" })
    expect(string.sub(last("bar-layout").data.writes, 1, 2)).to_equal("0/")
  end)
end)

describe("Bar layout side-bar items in the game", function()
  local Layout = ns.Facade.BarLayout
  local function reset()
    for slot = 1, 120 do slots[slot] = nil end
    slots[1], slots[73] = { kind = "macro", name = "TAUR_Attack" }, { kind = "macro", name = "TAUR_Attack" }
    bag[1] = { id = 6948, name = "Hearthstone", minLevel = 0 }
    bag[2] = { id = 1251, name = "Linen Bandage", minLevel = 0 }
    bag[3] = { id = 13446, name = "Major Healing Potion", minLevel = 45 }
    bag[4] = { id = 858, name = "Lesser Healing Potion", minLevel = 3 }
    mounts[1] = { id = 71, name = "Gray Kodo", faction = "Horde", usable = true }
  end

  it("previews each item on an empty side-bar slot, the potion left to TAUR_Panic, and Apply places them", function()
    reset()
    Layout:Preview()
    expect(string.find(shown, "  Bar 4 button 1: empty -> Hearthstone (item)", 1, true) ~= nil).to_equal(true)
    expect(string.find(shown, "  Bar 4 button 2: empty -> Gray Kodo (mount)", 1, true) ~= nil).to_equal(true)
    expect(string.find(shown, "  Bar 3 button 1: empty -> Linen Bandage (item)", 1, true) ~= nil).to_equal(true)
    expect(string.find(shown, "Left to the TAUR macro that uses it: Lesser Healing Potion (TAUR_Panic)", 1, true) ~= nil).to_equal(true)
    expect(string.find(shown, "Major Healing Potion", 1, true)).to_equal(nil)
    Layout:Apply()
    expect(slots[25]).to_equal({ kind = "item", id = 6948, name = "Hearthstone" })
    expect(slots[26]).to_equal({ kind = "summonmount", id = 71, name = "Gray Kodo" })
    expect(slots[49]).to_equal({ kind = "item", id = 1251, name = "Linen Bandage" })
    expect(#Layout.Propose(Layout:Read()).changes).to_equal(0)
  end)

  it("Undo takes the items off, the slots empty again", function()
    Layout:Undo()
    for _, slot in ipairs({ 25, 26, 49 }) do expect(slots[slot]).to_equal(nil) end
    expect(last("bar-layout").data.failed).to_equal("")
  end)

  it("proposes no item with the setting off", function()
    reset()
    ns.Settings:Set("barLayoutItems", false)
    Layout:Preview()
    expect(string.find(shown, "(item)", 1, true)).to_equal(nil)
    expect(string.find(shown, "(mount)", 1, true)).to_equal(nil)
    ns.Settings:Set("barLayoutItems", true)
  end)
  it("catches up a known spell no button of its page shows, but never offers again one an Apply placed and the player took off", function()
    for slot = 1, 120 do slots[slot] = nil end
    slots[1], slots[73] = { kind = "macro", name = "TAUR_Attack" }, { kind = "macro", name = "TAUR_Attack" }
    book[#book + 1] = { name = "Tiger's Fury", id = 1312152 }
    local function furySlots(result)
      local list = {}
      for _, c in ipairs(result.changes) do if c.to and c.to.name == "Tiger's Fury" then list[#list + 1] = c.slot end end
      return list
    end
    expect(#furySlots(Layout.Propose(Layout:Read()))).to_equal(1)
    Layout:Preview()
    Layout:Apply()
    local at
    for slot = 73, 84 do if slots[slot] and slots[slot].name == "Tiger's Fury" then at = slot end end
    expect(at ~= nil).to_equal(true)
    slots[at] = nil
    expect(furySlots(Layout.Propose(Layout:Read()))).to_equal({})
  end)
end)
