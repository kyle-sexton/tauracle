-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Features/CombatSetup/Service.lua
-- loads: addon/Tauracle/Features/BarLayout/Service.lua
-- json: data/research/bar-roles.json __roles
-- json: data/research/druid-feral.json __feral
-- json: data/research/shared-macros.json __shared
-- json: data/research/druid-balance.json __class_druid_balance
-- json: data/research/druid-feral-tank.json __class_druid_feral_tank
-- json: data/research/druid-feral.json __class_druid_feral
-- json: data/research/druid-restoration.json __class_druid_restoration
-- json: data/research/hunter-beast-mastery.json __class_hunter_beast_mastery
-- json: data/research/hunter-marksmanship.json __class_hunter_marksmanship
-- json: data/research/hunter-survival.json __class_hunter_survival
-- json: data/research/mage-arcane.json __class_mage_arcane
-- json: data/research/mage-fire.json __class_mage_fire
-- json: data/research/mage-frost.json __class_mage_frost
-- json: data/research/paladin-holy.json __class_paladin_holy
-- json: data/research/paladin-protection.json __class_paladin_protection
-- json: data/research/paladin-retribution.json __class_paladin_retribution
-- json: data/research/priest-discipline.json __class_priest_discipline
-- json: data/research/priest-holy.json __class_priest_holy
-- json: data/research/priest-shadow.json __class_priest_shadow
-- json: data/research/rogue-assassination.json __class_rogue_assassination
-- json: data/research/rogue-combat.json __class_rogue_combat
-- json: data/research/rogue-subtlety.json __class_rogue_subtlety
-- json: data/research/shaman-elemental.json __class_shaman_elemental
-- json: data/research/shaman-enhancement.json __class_shaman_enhancement
-- json: data/research/shaman-restoration.json __class_shaman_restoration
-- json: data/research/warlock-affliction.json __class_warlock_affliction
-- json: data/research/warlock-demonology.json __class_warlock_demonology
-- json: data/research/warlock-destruction.json __class_warlock_destruction
-- json: data/research/warrior-arms.json __class_warrior_arms
-- json: data/research/warrior-fury.json __class_warrior_fury
-- json: data/research/warrior-protection.json __class_warrior_protection

local function forSpec(m, spec)
  if m.specs == nil then return true end
  for _, s in ipairs(m.specs) do if s == spec then return true end end
  return false
end

__feral.macros = {}
for _, list in ipairs({ __shared.macros, __shared.classes.DRUID.macros }) do
  for _, m in ipairs(list) do if forSpec(m, __feral.spec) then __feral.macros[#__feral.macros + 1] = m end end
end

local ns = __addon_ns
local Layout = ns.Facade.BarLayout

-- The owner's bars, as the `bars` journal entry of 2026-11-21 has them (slot=kind:name). Every side-bar slot of
-- Turok's preview lines of 2026-11-22 holds what those lines show before the arrow.
local OWNER = "1=macro:TAUR_Attack,2=macro:TAUR_Finisher,3=spell:Moonfire,4=spell:Starfire,5=spell:Faerie Fire,6=spell:Entangling Roots,7=spell:Nature's Grasp,8=spell:Healing Touch,9=spell:Rejuvenation,10=spell:Regrowth,11=macro:TAUR_Buff,12=macro:TAUR_EatDrink,25=spell:First Aid,26=spell:Cooking,27=spell:Fishing,28=spell:Bait and Tackle,37=item:First Aid Kit,45=spell:Find Herbs,46=spell:Cultivation,47=spell:Gardening,48=spell:Alchemy,50=macro:TAUR_Target,51=macro:TAUR_Panic,61=spell:Thorns,62=spell:Mark of the Wild,66=spell:Wrath,67=spell:Hibernate,68=spell:Soothe Animal,70=spell:Revive,71=spell:Rebirth,72=spell:Teleport: Moonglade,73=macro:TAUR_Attack,74=macro:TAUR_Finisher,75=spell:Shred,76=spell:Rip,77=spell:Prowl,85=macro:TAUR_Attack,86=macro:TAUR_Finisher,97=spell:Attack,98=spell:Maul,99=spell:Swipe,100=spell:Bash,101=spell:Demoralizing Roar,102=spell:Enrage,103=spell:Growl,109=spell:Attack"

local function parse(line)
  local actions = {}
  for part in string.gmatch(line, "[^,]+") do
    local slot, kind, name = string.match(part, "^(%d+)=(%a+):(.+)$")
    actions[tonumber(slot)] = { kind = kind, name = name }
  end
  return actions
end

local NAMES = { [768] = "Cat Form", [5221] = "Shred", [1082] = "Claw", [1328618] = "Ferocious Bite", [1079] = "Rip",
  [6603] = "Attack", [8936] = "Regrowth", [774] = "Rejuvenation", [5185] = "Healing Touch", [20549] = "War Stomp",
  [5215] = "Prowl", [5487] = "Bear Form", [2457] = "Battle Stance", [71] = "Defensive Stance", [1822] = "Rake",
  [2782] = "Remove Curse", [9634] = "Dire Bear Form", [779] = "Swipe", [1328617] = "Lacerate", [6807] = "Maul",
  [6785] = "Ravage", [407995] = "Primal Bite", [99] = "Demoralizing Roar", [5211] = "Bash" }

-- A Tauren druid. Known: every spell on a bar, what the existing TAUR_Attack requires (Cat Form, Claw), Bear Form
-- (the bear page holds Maul) and War Stomp; TAUR_Panic is on side mouse button 5. The Hearthstone is in the bags.
-- learn: { [id] = true | false }, spells learned since (true) or not yet (false).
local function druid(actions, learn)
  local known, knownIds = {}, { [768] = true, [1082] = true, [5215] = true, [5487] = true, [5221] = true, [1079] = true,
    [6603] = true, [8936] = true, [774] = true, [5185] = true }
  local seen = { ["Cat Form"] = true, Claw = true, ["Bear Form"] = true, ["War Stomp"] = true }
  for id, on in pairs(learn or {}) do
    knownIds[id] = on
    if on then seen[NAMES[id]] = true end
  end
  for slot = 1, 120 do
    local a = actions[slot]
    if a and a.kind == "spell" then seen[a.name] = true end
  end
  for id, name in pairs(NAMES) do if seen[name] and (learn or {})[id] == nil then knownIds[id] = true end end
  for name in pairs(seen) do known[#known + 1] = name end
  table.sort(known)
  local macros = { TAUR_Attack = true, TAUR_Finisher = true, TAUR_Buff = true, TAUR_EatDrink = true, TAUR_Target = true,
    TAUR_Panic = true }
  knownIds[20549] = true
  local env = { known = function(id) return knownIds[id] == true end, spellName = function(id) return NAMES[id] end }
  local casts, order, names = Layout.Casts(__feral.macros, env)
  return { roles = __roles, class = "DRUID", spec = "Feral Combat", actions = actions, known = known,
    knownId = env.known, bags = { { id = 6948, name = "Hearthstone" } }, macros = macros, plan = __feral.macros,
    casts = casts, castOrder = order, castNames = names, bound = { TAUR_Panic = "Side mouse button 5", TAUR_Heal = "Side mouse button 4" } }
end

local function at(result, slot)
  local a = result.proposed[slot]
  return a and a.name
end

-- The proposal applied: the bars as the next run would read them.
local function applied(input, result)
  local actions = {}
  for slot = 1, 120 do actions[slot] = input.actions[slot] end
  for _, slot in ipairs(result.slots) do actions[slot] = result.proposed[slot] end
  local again = {}
  for k, v in pairs(input) do again[k] = v end
  again.actions = actions
  return again
end

local function has(list, fn)
  for _, x in ipairs(list) do if fn(x) then return true end end
  return false
end

local function contains(text, s) return string.find(text, s, 1, true) ~= nil end

local function changed(result, slot)
  return has(result.changes, function(c) return c.slot == slot end)
end

-- Every change the proposal makes has its row in the preview: nothing moves or clears unshown.
local function shown(result, text)
  for _, c in ipairs(result.changes) do
    if not contains(text, "  " .. Layout.Label(result.state, c.slot) .. ": ") then return "slot " .. c.slot .. " not shown" end
  end
  return "shown"
end

local function bar(result, first)
  local list = {}
  for slot = first, first + 11 do list[#list + 1] = at(result, slot) or "-" end
  return table.concat(list, ",")
end

describe("bar layout: Turok's bars (druid, level 24) move role spells only", function()
  local input = druid(parse(OWNER), { [1328618] = true })
  input.known[#input.known + 1] = "Remove Curse"
  local result = Layout.Propose(input)
  local text = Layout.PreviewText(result, "Feral Combat (14 points)")

  it("changes nothing on the side bars: Panic, Target, Revive, Rebirth, the teleport, professions and Wrath stay", function()
    for slot = 25, 72 do expect(changed(result, slot)).to_equal(false) end
    for _, line in ipairs({ "Bar 2 button 11: Rebirth -> TAUR_Target", "Bar 2 button 12: Teleport: Moonglade -> TAUR_Panic",
      "Bar 3 button 2: TAUR_Target -> Wrath", "Bar 3 button 3: TAUR_Panic -> Starfire", "Bar 3 button 1: empty -> War Stomp",
      "Bar 4 button 1: First Aid -> Hearthstone", "Bar 4 button 2: Cooking -> Teleport: Moonglade",
      "Bar 4 button 3: Fishing -> Revive", "Bar 4 button 4: Bait and Tackle -> Rebirth", "Bar 5 button 2: empty -> First Aid",
      "Bar 5 button 3: empty -> Cooking", "Bar 5 button 4: empty -> Fishing", "Bar 5 button 5: empty -> Bait and Tackle",
      "Bar 2 button 6: Wrath -> Remove Curse", "Bar 2 button 10: Revive -> empty" }) do
      expect(contains(text, line) and line or "absent").to_equal("absent")
    end
    expect(contains(text, "Bar 2 button 11: Rebirth (keeps)")).to_equal(true)
    expect(contains(text, "Bar 3 button 3: TAUR_Panic (keeps)")).to_equal(true)
    expect(contains(text, "Bar 2 button 6: Wrath (keeps)")).to_equal(true)
  end)

  it("puts Faerie Fire on main key 4 and moves Starfire, which held it, to the nearest empty main-bar slot", function()
    expect(bar(result, 1)).to_equal("TAUR_Attack,TAUR_Finisher,Moonfire,Faerie Fire,Entangling Roots,Starfire,Nature's Grasp,Healing Touch,Rejuvenation,Regrowth,TAUR_Buff,TAUR_EatDrink")
    expect(contains(text, "Main bar 4: Starfire -> Faerie Fire (Starfire moves to Main bar 6)")).to_equal(true)
  end)

  it("gives Cat Form keys 6 to 10 what TAUR_Attack and TAUR_Finisher cast in body order (Rip in a group, Ferocious Bite solo), Rip off key 4 for Faerie Fire", function()
    expect(bar(result, 73)).to_equal("TAUR_Attack,TAUR_Finisher,-,Faerie Fire,Prowl,Shred,Claw,Rip,Ferocious Bite,-,-,-")
    expect(contains(text, "Cat Form bar 4: Rip -> Faerie Fire (Rip moves to Cat Form bar 8)")).to_equal(true)
    expect(bar(result, 85)).to_equal("TAUR_Attack,TAUR_Finisher,-,-,-,Shred,Claw,Rip,Ferocious Bite,Prowl,-,-")
    expect(contains(text, "TAUR_Finisher casts: Attack (")).to_equal(true)
    expect(contains(text, "Ferocious Bite (Cat Form bar 9, Prowl bar 9)")).to_equal(true)
    expect(string.match(text, "TAUR_Finisher casts:[^\n]*Rip") ~= nil).to_equal(true)
  end)

  it("shows every change it makes, removes nothing, and proposes no change on its own proposal", function()
    expect(shown(result, text)).to_equal("shown")
    for _, c in ipairs(result.changes) do
      if c.from then expect(result.placedAt[c.from.name] ~= nil).to_equal(true) end
    end
    expect(#Layout.Propose(applied(input, result)).changes).to_equal(0)
  end)
end)

describe("bar layout: the owner's druid bars", function()
  local input = druid(parse(OWNER))
  local result = Layout.Propose(input)

  it("lays out the caster page by key role, the macros on their plan keys, the rest staying", function()
    expect(bar(result, 1)).to_equal("TAUR_Attack,TAUR_Finisher,Moonfire,Faerie Fire,Entangling Roots,Starfire,Nature's Grasp,Healing Touch,Rejuvenation,Regrowth,TAUR_Buff,TAUR_EatDrink")
  end)

  it("puts the spells the page's macros cast on keys 6 to 10 in the order they cast them; Prowl stays on key 5", function()
    expect(bar(result, 73)).to_equal("TAUR_Attack,TAUR_Finisher,-,Faerie Fire,Prowl,Shred,Claw,Rip,-,-,-,-")
    expect(bar(result, 85)).to_equal("TAUR_Attack,TAUR_Finisher,-,-,-,Shred,Claw,Rip,Prowl,-,-,-")
    expect(contains(Layout.PreviewText(result, "Feral Combat"), "Cat Form bar 3: Shred -> empty (Shred moves to Cat Form bar 6)")).to_equal(true)
  end)

  it("puts a newly learned opener on key 3 and moves nothing else", function()
    local again = druid(applied(input, result).actions, { [1822] = true })
    local next = Layout.Propose(again)
    expect(#next.changes).to_equal(1)
    expect(next.changes[1].slot).to_equal(75)
    expect(at(next, 75)).to_equal("Rake")
  end)

  it("gives a macro's spell learned later the next free key of 6 to 10, moving none already there", function()
    local before = parse(OWNER)
    before[75] = nil
    local first = druid(before, { [5221] = false })
    local r = Layout.Propose(first)
    expect(at(r, 78)).to_equal("Claw")
    expect(at(r, 79)).to_equal("Rip")
    expect(at(r, 80)).to_equal(nil)
    local later = Layout.Propose(druid(applied(first, r).actions, { [5221] = true }))
    local slots = {}
    for i, c in ipairs(later.changes) do slots[i] = c.slot end
    expect(slots).to_equal({ 80, 93 })
    expect(at(later, 80)).to_equal("Shred")
  end)

  it("lists for each macro the spells it casts and where their own buttons are", function()
    local text = Layout.PreviewText(result, "Feral Combat")
    expect(contains(text, "TAUR_Finisher casts: Attack (Bear Form bar 11, ")).to_equal(true)
    expect(contains(text, "Rip (Cat Form bar 8, Prowl bar 8)")).to_equal(true)
    expect(contains(text, "Healing Touch: also on Side mouse button 4 inside TAUR_Heal.")).to_equal(true)
    -- TAUR_Panic casts no spell (War Stomp is cast by hand): only potions.
    expect(contains(text, "inside TAUR_Panic")).to_equal(false)
  end)

  it("gives the Bear Form page TAUR_Attack and TAUR_Finisher on keys 1 and 2, what they cast on keys 6 to 10, Faerie Fire and Bash on 4 and 5", function()
    expect(bar(result, 97)).to_equal("TAUR_Attack,TAUR_Finisher,-,Faerie Fire,Bash,Enrage,Growl,Swipe,Maul,Demoralizing Roar,Attack,-")
    local text = Layout.PreviewText(result, "Feral Combat")
    expect(contains(text, "Bear Form bar 1: Attack -> TAUR_Attack (Attack moves to Bear Form bar 11)")).to_equal(true)
    expect(contains(text, "Bear Form bar 5: Demoralizing Roar -> Bash (Demoralizing Roar moves to Bear Form bar 10)")).to_equal(true)
  end)

  it("leaves the side bars and the pages it does not lay out as they are", function()
    for slot = 25, 72 do expect(changed(result, slot)).to_equal(false) end
    expect(at(result, 49)).to_equal(nil)
    expect(at(result, 72)).to_equal("Teleport: Moonglade")
    expect(has(result.left, function(l) return l.slot == 109 and l.untouched end)).to_equal(true)
    expect(changed(result, 109)).to_equal(false)
  end)

  it("shows every change, removes nothing, and proposes no change on its own proposal", function()
    local text = Layout.PreviewText(result, "Feral Combat (11 points)")
    expect(shown(result, text)).to_equal("shown")
    for _, c in ipairs(result.changes) do
      if c.from then expect(result.placedAt[c.from.name] ~= nil).to_equal(true) end
    end
    local again = Layout.Propose(applied(input, result))
    expect(#again.changes).to_equal(0)
    expect(#again.notPlaced).to_equal(#result.notPlaced)
  end)

  it("writes the whole proposed map for the journal", function()
    local map = Layout.SlotMap(result)
    expect(contains(map, "1=macro:TAUR_Attack")).to_equal(true)
    expect(contains(map, "78=spell:Shred")).to_equal(true)
  end)

  it("labels each change by bar and button in the preview, keeps said", function()
    local text = Layout.PreviewText(result, "Feral Combat (11 points)")
    expect(contains(text, "Feral Combat (11 points)")).to_equal(true)
    expect(contains(text, "Main bar 3: Moonfire (keeps)")).to_equal(true)
    expect(contains(text, "Left where it is (bar not laid out): ")).to_equal(true)
  end)
end)

describe("bar layout: an Orc warrior's stances", function()
  local actions = parse("73=spell:Heroic Strike,74=spell:Charge,75=spell:Rend,76=spell:Thunder Clap,77=spell:Hamstring,78=spell:Bloodrage,85=spell:Heroic Strike,86=spell:Taunt,87=spell:Sunder Armor,61=spell:Battle Shout,62=macro:My Macro")
  local known = { "Battle Shout", "Battle Stance", "Blood Fury", "Bloodrage", "Charge", "Defensive Stance", "Hamstring", "Heroic Strike",
    "Rend", "Sunder Armor", "Taunt", "Thunder Clap" }
  local stances = { [2457] = true, [71] = true }
  local input = { roles = __roles, class = "WARRIOR", spec = "Arms", actions = actions, known = known,
    knownId = function(id) return stances[id] == true end, macros = {}, plan = {}, casts = {} }
  local result = Layout.Propose(input)

  it("lays out the Battle and Defensive Stance pages only, the same key the same role on each", function()
    expect(bar(result, 73)).to_equal("Heroic Strike,Charge,Rend,Thunder Clap,Hamstring,Bloodrage,Sunder Armor,-,-,-,-,-")
    expect(bar(result, 85)).to_equal("Heroic Strike,Taunt,Rend,Thunder Clap,-,Sunder Armor,Bloodrage,-,-,-,-,-")
    for slot = 97, 108 do expect(result.proposed[slot]).to_equal(nil) end
    for slot = 1, 12 do expect(result.proposed[slot]).to_equal(nil) end
  end)

  it("names a stance page it does not lay out by the warrior's own page, and a page the class has none of neutrally", function()
    expect(Layout.Label(result.state, 97)).to_equal("Berserker Stance bar 1")
    expect(Layout.Label(result.state, 120)).to_equal("Bar page 10 button 12")
    expect(Layout.Label(result.state, 73)).to_equal("Battle Stance bar 1")
  end)

  it("places no racial and leaves the buff and the player's macro where they are", function()
    for slot = 25, 72 do expect(changed(result, slot)).to_equal(false) end
    expect(at(result, 49)).to_equal(nil)
    expect(at(result, 61)).to_equal("Battle Shout")
    expect(at(result, 62)).to_equal("My Macro")
  end)

  it("proposes no change when run on its own proposal", function()
    expect(#Layout.Propose(applied(input, result)).changes).to_equal(0)
  end)
end)

describe("bar layout: a role spell needing a slot moves only what holds it", function()
  local function warrior(known, bars)
    local input = { roles = __roles, class = "WARRIOR", spec = "Arms", actions = parse(bars), known = known,
      knownId = function(id) return id == 2457 or id == 71 end, macros = {}, plan = {}, casts = {} }
    return input, Layout.Propose(input)
  end

  it("moves Battle Shout off Battle Stance key 1 to the nearest empty slot for Heroic Strike; the item and macro stay", function()
    local input, result = warrior({ "Battle Shout", "Battle Stance", "Defensive Stance", "Heroic Strike" },
      "73=spell:Battle Shout,74=spell:Heroic Strike,79=item:Hearthstone,80=macro:My Macro")
    expect(bar(result, 73)).to_equal("Heroic Strike,-,-,-,-,Battle Shout,Hearthstone,My Macro,-,-,-,-")
    local text = Layout.PreviewText(result, "Arms")
    expect(contains(text, "Battle Stance bar 1: Battle Shout -> Heroic Strike (Battle Shout moves to Battle Stance bar 6)")).to_equal(true)
    expect(contains(text, "Battle Stance bar 2: Heroic Strike -> empty (Heroic Strike moves to Battle Stance bar 1)")).to_equal(true)
    expect(shown(result, text)).to_equal("shown")
    expect(#Layout.Propose(applied(input, result)).changes).to_equal(0)
  end)

  it("does not place a role spell when its bar has no empty slot for what holds its key", function()
    local full = {}
    for k = 1, 12 do full[k] = (72 + k) .. "=macro:M" .. k end
    local _, result = warrior({ "Battle Stance", "Defensive Stance", "Heroic Strike" }, table.concat(full, ","))
    expect(at(result, 73)).to_equal("M1")
    expect(at(result, 85)).to_equal("Heroic Strike")
    expect(has(result.notPlaced, function(n) return n.name == "Heroic Strike" end)).to_equal(true)
    expect(contains(Layout.PreviewText(result, "Arms"), "Not placed: Heroic Strike (Battle Stance bar 1 holds M1 and its bar has no empty slot to move it to)")).to_equal(true)
  end)

  it("gives key 1 of each stance page to Heroic Strike and leaves Attack's other button", function()
    local input, result = warrior({ "Attack", "Battle Stance", "Defensive Stance", "Heroic Strike" },
      "73=spell:Attack,74=spell:Heroic Strike,85=spell:Attack")
    expect(bar(result, 73)).to_equal("Heroic Strike,-,-,-,-,Attack,-,-,-,-,-,-")
    expect(bar(result, 85)).to_equal("Heroic Strike,-,-,-,-,Attack,-,-,-,-,-,-")
    expect(#Layout.Propose(applied(input, result)).changes).to_equal(0)
  end)

  it("leaves Attack on key 1 when the page has no attack of its own", function()
    local _, result = warrior({ "Attack", "Battle Stance", "Defensive Stance" }, "73=spell:Attack,85=spell:Attack")
    expect(at(result, 73)).to_equal("Attack")
    expect(at(result, 85)).to_equal("Attack")
  end)
end)

-- A one-page class for the placement mechanics, independent of the Forever rows: each spec's main nuke on key 1 and
-- the other nuke on key 3 by a spec override.
local MAGE_FIXTURE = { shared = __roles.shared, classes = { MAGE = { pages = { { key = "none", page = 1, label = "Main bar" } },
  defaultPages = { "none" }, roles = {
    attack = { spells = { { name = "Frostbolt", spec = { Fire = "opener" } }, { name = "Fireball", spec = { Frost = "opener" } } } },
    finisher = { spells = { "Fire Blast" } }, area = { spells = { "Arcane Explosion" } }, control = { spells = { "Frost Nova" } },
    situational = { spells = { "Blink" } }, buff = { spells = { "Arcane Intellect", "Frost Armor" } },
    utility = { spells = { "Polymorph" } }, travel = { spells = { "Teleport: Stormwind" } } } } } }

describe("bar layout: a Gnome mage, no forms, by spec", function()
  local actions = parse("1=spell:Frostbolt,2=spell:Fireball,3=spell:Frost Nova,4=spell:Arcane Intellect,5=spell:Frost Armor,6=spell:Polymorph,7=spell:Teleport: Stormwind,8=spell:Fire Blast,9=spell:Arcane Explosion,10=spell:Blink,12=item:Hearthstone")
  local known = { "Arcane Explosion", "Arcane Intellect", "Blink", "Escape Artist", "Fire Blast", "Fireball", "Frost Armor", "Frost Nova",
    "Frostbolt", "Polymorph", "Teleport: Stormwind" }
  local function run(spec)
    local input = { roles = MAGE_FIXTURE, class = "MAGE", spec = spec, actions = actions, known = known,
      knownId = function() return false end, macros = {}, plan = {}, casts = {} }
    return Layout.Propose(input), input
  end

  it("gives key 1 to the spec's main nuke and key 3 to the other", function()
    local frost = run("Frost")
    expect(at(frost, 1)).to_equal("Frostbolt")
    expect(at(frost, 3)).to_equal("Fireball")
    local fire = run("Fire")
    expect(at(fire, 1)).to_equal("Fireball")
    expect(at(fire, 3)).to_equal("Frostbolt")
  end)

  it("puts the finisher, area and control on their keys and moves the buffs they displace to the nearest empty slots", function()
    local r = run("Frost")
    expect(bar(r, 1)).to_equal("Frostbolt,Fire Blast,Fireball,Arcane Explosion,Frost Nova,Polymorph,Teleport: Stormwind,Arcane Intellect,Frost Armor,Blink,-,Hearthstone")
    local text = Layout.PreviewText(r, "Frost")
    expect(contains(text, "Main bar 4: Arcane Intellect -> Arcane Explosion (Arcane Intellect moves to Main bar 8)")).to_equal(true)
    expect(shown(r, text)).to_equal("shown")
  end)

  it("places no racial on a side bar", function()
    local r = run("Frost")
    for slot = 25, 72 do expect(r.proposed[slot]).to_equal(nil) end
  end)

  it("proposes no change when run on its own proposal", function()
    local r, input = run("Frost")
    expect(#Layout.Propose(applied(input, r)).changes).to_equal(0)
  end)
end)

describe("bar layout: an Undead priest", function()
  local actions = parse("1=spell:Smite,2=spell:Lesser Heal,3=spell:Power Word: Fortitude,4=spell:Shoot")
  local known = { "Cannibalize", "Lesser Heal", "Power Word: Fortitude", "Shadow Word: Pain", "Shoot", "Smite", "Will of the Forsaken" }
  local input = { roles = __roles, class = "PRIEST", spec = "Holy", actions = actions, known = known,
    knownId = function() return false end, macros = {}, plan = {}, casts = {} }
  local result = Layout.Propose(input)

  it("puts Shadow Word: Pain on key 3, moving the buff there to key 6; the heal, Shoot and racials stay put", function()
    expect(bar(result, 1)).to_equal("Smite,Lesser Heal,Shadow Word: Pain,Shoot,-,Power Word: Fortitude,-,-,-,-,-,-")
    expect(at(result, 49)).to_equal(nil)
  end)

  it("proposes no change when run on its own proposal", function()
    expect(#Layout.Propose(applied(input, result)).changes).to_equal(0)
  end)
end)

describe("bar layout: new spells and ranks", function()
  local actions = { [3] = { kind = "spell", id = 8921, name = "Moonfire" }, [61] = { kind = "spell", id = 5185, name = "Healing Touch" } }
  local known = { { name = "Healing Touch", id = 5188 }, { name = "Moonfire", id = 8924 }, { name = "Rake", id = 1822 },
    { name = "Thorns", id = 467 } }
  local input = { roles = __roles, class = "DRUID", spec = "Feral Combat", actions = actions, known = known,
    knownId = function(id) return id == 768 end, macros = {}, plan = {}, casts = {},
    seen = { ["Healing Touch"] = 5188, Moonfire = 8921, Thorns = 467 } }
  local result = Layout.Propose(input)

  it("puts the highest rank known of every spell in its slot, a role spell's or another's, moving neither", function()
    expect(result.proposed[3].id).to_equal(8924)
    expect(result.proposed[61].id).to_equal(5188)
    local text = Layout.PreviewText(result, "Feral Combat", function(id) return ({ [8924] = "Rank 2", [5188] = "Rank 3" })[id] or "Rank 1" end)
    expect(contains(text, "Moonfire (Rank 1) -> Moonfire (Rank 2) (highest rank)")).to_equal(true)
    expect(contains(text, "Bar 2 button 1: Healing Touch (Rank 1) -> Healing Touch (Rank 3) (highest rank)")).to_equal(true)
  end)

  it("gives a newly learned spell the key of its role and lists what is new first", function()
    expect(at(result, 75)).to_equal("Rake")
    local text = Layout.PreviewText(result, "Feral Combat")
    expect(string.match(text, "\n([^\n]*)")).to_equal("New since last layout: Moonfire (new rank), Rake")
  end)
end)

describe("bar layout: not placed only when the page shows the spell nowhere", function()
  local ITEM = { kind = "item", id = 6948, name = "Hearthstone" }
  local CASES = {
    { class = "DRUID", spec = "Feral Combat", form = 5487, base = 96, label = "Bear Form bar", spell = "Maul", top = 6809, lower = 6807 },
    { class = "DRUID", spec = "Feral Combat", form = 768, base = 72, label = "Cat Form bar", spell = "Claw", top = 3029, lower = 1082 },
    { class = "WARRIOR", spec = "Arms", form = 2457, base = 72, label = "Battle Stance bar", spell = "Heroic Strike", top = 284, lower = 78 },
  }
  local function propose(c, onKey11)
    local actions = {}
    for k = 1, 12 do actions[c.base + k] = ITEM end
    if onKey11 then actions[c.base + 11] = { kind = "spell", id = onKey11, name = c.spell } end
    return Layout.Propose({ roles = __roles, class = c.class, spec = c.spec, actions = actions,
      known = { { name = c.spell, id = c.top } }, knownId = function(id) return id == c.form end, macros = {}, plan = {}, casts = {} })
  end
  local function listed(result, c)
    return has(result.notPlaced, function(n) return n.name == c.spell and string.sub(n.why, 1, #c.label) == c.label end)
  end
  for _, c in ipairs(CASES) do
    it(c.label .. ": " .. c.spell .. " on key 11 at the same rank is not listed as not placed", function()
      expect(listed(propose(c, c.top), c)).to_equal(false)
    end)
    it(c.label .. ": " .. c.spell .. " on key 11 at a lower rank is not listed as not placed", function()
      expect(listed(propose(c, c.lower), c)).to_equal(false)
    end)
    it(c.label .. ": " .. c.spell .. " nowhere on the page is listed as not placed", function()
      expect(listed(propose(c, nil), c)).to_equal(true)
    end)
  end
end)

describe("bar layout: a spell the stance bar shows is on every page", function()
  local CASES = {
    { class = "DRUID", spec = "Feral Combat", form = { name = "Cat Form", id = 768 }, spell = { name = "Aquatic Form", id = 1066 } },
    { class = "DRUID", spec = "Feral Combat", form = { name = "Cat Form", id = 768 }, spell = { name = "Travel Form", id = 783 } },
    { class = "ROGUE", spec = "Combat", spell = { name = "Stealth", id = 1784 } },
    { class = "PALADIN", spec = "Retribution", spell = { name = "Devotion Aura", id = 465 } },
    { class = "PRIEST", spec = "Shadow", spell = { name = "Shadowform", id = 15473 } },
    { class = "SHAMAN", spec = "Enhancement", spell = { name = "Ghost Wolf", id = 2645 } },
  }
  local function propose(c, stance)
    local known = { c.spell }
    if c.form then known[#known + 1] = c.form end
    return Layout.Propose({ roles = __roles, class = c.class, spec = c.spec, actions = {}, known = known,
      knownId = function(id) return (c.form and id == c.form.id) or id == c.spell.id end, macros = {}, plan = {}, casts = {},
      stance = stance })
  end
  local function touched(result, c)
    return has(result.changes, function(ch) return ch.to and ch.to.name == c.spell.name end)
      or has(result.notPlaced, function(n) return n.name == c.spell.name end)
  end
  for _, c in ipairs(CASES) do
    it(c.class .. " " .. c.spell.name .. " on the stance bar is neither placed nor listed as not placed", function()
      expect(touched(propose(c, { c.spell.name }), c)).to_equal(false)
    end)
    it(c.class .. " " .. c.spell.name .. " off the stance bar is caught up onto its page", function()
      expect(touched(propose(c, {}), c)).to_equal(true)
    end)
  end
end)

describe("bar layout: bars follow training", function()
  local function input(class, spec, actions, known, forms, seen)
    local ids = {}
    for _, id in ipairs(forms) do ids[id] = true end
    return { roles = __roles, class = class, spec = spec, actions = actions, known = known,
      knownId = function(id) return ids[id] == true end, macros = {}, plan = {}, casts = {}, seen = seen }
  end
  local function changedSlots(result)
    local list = {}
    for _, c in ipairs(result.changes) do list[#list + 1] = c.slot .. "=" .. tostring(c.to and c.to.name) end
    return table.concat(list, ",")
  end
  local CAT = { [73] = { kind = "spell", id = 1082, name = "Claw" }, [74] = { kind = "spell", id = 1079, name = "Rip" },
    [78] = { kind = "spell", id = 1850, name = "Dash" } }
  local BEAR = {}
  for k = 1, 12 do BEAR[96 + k] = k ~= 3 and { kind = "spell", id = 6603, name = "Attack" } or nil end
  BEAR[1] = { kind = "spell", id = 6603, name = "Attack" }
  BEAR[97], BEAR[100] = { kind = "spell", id = 6809, name = "Maul" }, { kind = "spell", id = 1735, name = "Demoralizing Roar" }
  local DRUID_KNOWN = { { name = "Cat Form", id = 768 }, { name = "Bear Form", id = 5487 }, { name = "Claw", id = 1082 },
    { name = "Rip", id = 1079 }, { name = "Dash", id = 1850 }, { name = "Maul", id = 6809 },
    { name = "Demoralizing Roar", id = 1735 }, { name = "Attack", id = 6603 }, { name = "Cower", id = 8998 },
    { name = "Challenging Roar", id = 5209 } }
  local SEEN = { ["Cat Form"] = 768, ["Bear Form"] = 5487, Claw = 1082, Rip = 1079, Dash = 1850, Maul = 6809,
    ["Demoralizing Roar"] = 1735, Attack = 6603 }

  it("puts a newly learned Cower on the first empty Cat Form key from 6, and moves nothing", function()
    local actions = {}
    for slot, a in pairs(CAT) do actions[slot] = a end
    local result = Layout.Propose(input("DRUID", "Feral Combat", actions, DRUID_KNOWN, { 768 }, SEEN))
    expect(at(result, 79)).to_equal("Cower")
    expect(result.proposed[79].id).to_equal(8998)
    expect(at(result, 73)).to_equal("Claw")
    expect(at(result, 78)).to_equal("Dash")
  end)

  local CATCH_UP = {
    { page = "Bear Form bar", class = "DRUID", spec = "Feral Combat", form = { name = "Bear Form", id = 5487 }, base = 96,
      spell = { name = "Challenging Roar", id = 5209 } },
    { page = "Cat Form bar", class = "DRUID", spec = "Feral Combat", form = { name = "Cat Form", id = 768 }, base = 72,
      spell = { name = "Cower", id = 8998 } },
    { page = "Battle Stance bar", class = "WARRIOR", spec = "Arms", form = { name = "Battle Stance", id = 2457 }, base = 72,
      spell = { name = "Challenging Shout", id = 1161 } },
  }
  local function catchUp(c, opts)
    local actions = {}
    for k = 6, opts.full and 12 or 10 do actions[c.base + k] = { kind = "item", id = 6948, name = "Hearthstone" } end
    if opts.onKey12 then actions[c.base + 12] = { kind = "spell", id = c.spell.id, name = c.spell.name } end
    local seen = { [c.form.name] = c.form.id, [c.spell.name] = c.spell.id }
    local i = input(c.class, c.spec, actions, { c.form, c.spell }, { c.form.id }, seen)
    i.placed = opts.placed and { [c.spell.name] = true } or nil
    return Layout.Propose(i)
  end
  local function placedOn(result, c)
    local list = {}
    for _, ch in ipairs(result.changes) do
      if ch.to and ch.to.name == c.spell.name then list[#list + 1] = ch.slot - c.base end
    end
    return table.concat(list, ",")
  end
  local function listedNot(result, c)
    return has(result.notPlaced, function(n) return n.name == c.spell.name end)
  end
  for _, c in ipairs(CATCH_UP) do
    it(c.page .. ": " .. c.spell.name .. ", known since before the last preview and never placed, takes key 11", function()
      local result = catchUp(c, {})
      expect(placedOn(result, c)).to_equal("11")
      expect(listedNot(result, c)).to_equal(false)
    end)
    it(c.page .. ": " .. c.spell.name .. ", placed by an Apply and taken off since, stays off and unlisted", function()
      local result = catchUp(c, { placed = true })
      expect(placedOn(result, c)).to_equal("")
      expect(listedNot(result, c)).to_equal(false)
    end)
    it(c.page .. ": " .. c.spell.name .. " already on key 12 is left there and placed nowhere else", function()
      local result = catchUp(c, { onKey12 = true })
      expect(placedOn(result, c)).to_equal("")
      expect(at(result, c.base + 12)).to_equal(c.spell.name)
    end)
    it(c.page .. ": " .. c.spell.name .. " with keys 6 to 12 full is not placed, and the preview says why", function()
      local result = catchUp(c, { full = true })
      expect(placedOn(result, c)).to_equal("")
      expect(contains(Layout.PreviewText(result, c.spec), "Not placed: " .. c.spell.name .. " (no free key 6-12 on the " .. c.page .. ")")).to_equal(true)
    end)
  end

  local function page(base, empty, fill)
    local actions = { [1] = { kind = "spell", id = 6603, name = "Attack" } }
    for k = 1, 12 do actions[base + k] = k ~= empty and fill or nil end
    return actions
  end
  local DASH = { kind = "spell", id = 1850, name = "Dash" }
  local ATTACK = { kind = "spell", id = 6603, name = "Attack" }
  local HEARTHSTONE = { kind = "item", id = 6948, name = "Hearthstone" }
  local NO_FREE = {
    { what = "Challenging Roar on the Bear Form bar", class = "DRUID", spec = "Feral Combat", known = DRUID_KNOWN, forms = { 5487 },
      seen = SEEN, actions = page(96, 3, ATTACK), spell = "Challenging Roar", empty = 99, label = "Bear Form bar" },
    { what = "Cower on the Cat Form bar", class = "DRUID", spec = "Feral Combat", known = DRUID_KNOWN, forms = { 768 },
      seen = SEEN, actions = page(72, 5, DASH), spell = "Cower", empty = 77, label = "Cat Form bar" },
    { what = "Challenging Shout on the Battle Stance bar", class = "WARRIOR", spec = "Arms",
      known = { { name = "Battle Stance", id = 2457 }, { name = "Attack", id = 6603 }, { name = "Challenging Shout", id = 1161 } },
      forms = { 2457 }, seen = { ["Battle Stance"] = 2457, Attack = 6603 }, actions = page(72, 4, HEARTHSTONE),
      spell = "Challenging Shout", empty = 76, label = "Battle Stance bar" },
  }
  for _, c in ipairs(NO_FREE) do
    it("never puts a new " .. c.what .. " on an empty key of 1 to 5 when keys 6 to 12 are full, and names it not placed", function()
      local result = Layout.Propose(input(c.class, c.spec, c.actions, c.known, c.forms, c.seen))
      expect(at(result, c.empty)).to_equal(nil)
      expect(has(result.changes, function(ch) return ch.to and ch.to.name == c.spell end)).to_equal(false)
      expect(has(result.notPlaced, function(n) return n.name == c.spell and n.why == "no free key 6-12 on the " .. c.label end)).to_equal(true)
      expect(contains(Layout.PreviewText(result, c.spec), "Not placed: " .. c.spell .. " (no free key 6-12 on the " .. c.label .. ")")).to_equal(true)
    end)
  end

  it("puts a warrior's new Taunt on the Defensive Stance bar only, the page its entry names", function()
    local known = { { name = "Battle Stance", id = 2457 }, { name = "Defensive Stance", id = 71 }, { name = "Taunt", id = 355 } }
    local result = Layout.Propose(input("WARRIOR", "Protection", {}, known, { 2457, 71 },
      { ["Battle Stance"] = 2457, ["Defensive Stance"] = 71 }))
    expect(at(result, 90)).to_equal("Taunt")
    expect(changedSlots(result)).to_equal("90=Taunt")
  end)

  it("puts a rogue's new Vanish on the main bar", function()
    local actions = { [1] = { kind = "spell", id = 1752, name = "Sinister Strike" } }
    local known = { { name = "Sinister Strike", id = 1752 }, { name = "Vanish", id = 1856 } }
    local result = Layout.Propose(input("ROGUE", "Combat", actions, known, {}, { ["Sinister Strike"] = 1752 }))
    expect(at(result, 6)).to_equal("Vanish")
    expect(at(result, 1)).to_equal("Sinister Strike")
  end)
end)

describe("bar layout: what a macro casts", function()
  it("counts the first known spell of a choice, an optional spell only when known, and /startattack's Attack", function()
    local known = { [1082] = true, [768] = true, [1079] = true }
    local casts, order = Layout.Casts(__feral.macros, { known = function(id) return known[id] == true end,
      spellName = function(id) return NAMES[id] end })
    expect(casts.TAUR_Attack.Claw).to_equal(true)
    expect(casts.TAUR_Attack.Shred).to_equal(nil)
    expect(casts.TAUR_Attack.Attack).to_equal(true)
    expect(casts.TAUR_Finisher.Rip).to_equal(true)
    expect(casts.TAUR_Finisher["Ferocious Bite"]).to_equal(nil)
    expect(casts.TAUR_Panic["War Stomp"]).to_equal(nil)
    expect(order.TAUR_Finisher).to_equal({ "Rip" })
  end)

  it("orders only the spell of a choice it casts: Ferocious Bite once learned, not Rip", function()
    local known = { [1082] = true, [768] = true, [1079] = true, [1328618] = true }
    local casts, order, names = Layout.Casts({ { name = "TAUR_Bite", body = "#showtooltip\n/cast {1328618|1079}" } },
      { known = function(id) return known[id] == true end, spellName = function(id) return NAMES[id] end })
    expect(casts.TAUR_Bite.Rip).to_equal(nil)
    expect(order.TAUR_Bite).to_equal({ "Ferocious Bite" })
    expect(names.TAUR_Bite).to_equal({ "Ferocious Bite", "Rip" })
  end)

  it("counts both finishers of the Feral TAUR_Finisher once Ferocious Bite is learned: Rip in a group, Ferocious Bite solo", function()
    local known = { [1082] = true, [768] = true, [1079] = true, [1328618] = true }
    local casts, order = Layout.Casts(__feral.macros, { known = function(id) return known[id] == true end,
      spellName = function(id) return NAMES[id] end })
    expect(casts.TAUR_Finisher.Rip).to_equal(true)
    expect(order.TAUR_Finisher).to_equal({ "Rip", "Ferocious Bite" })
  end)

  it("counts each known form of a form choice, and Swipe and Lacerate once Bear Form and they are known", function()
    local known = { [1082] = true, [768] = true, [5487] = true, [779] = true, [1328617] = true, [6807] = true }
    local casts, order = Layout.Casts(__feral.macros, { known = function(id) return known[id] == true end,
      spellName = function(id) return NAMES[id] end })
    expect(casts.TAUR_Attack["Bear Form"]).to_equal(true)
    expect(casts.TAUR_Attack["Dire Bear Form"]).to_equal(nil)
    expect(casts.TAUR_Attack.Maul).to_equal(nil)
    expect(order.TAUR_Attack).to_equal({ "Bear Form", "Swipe", "Lacerate", "Cat Form", "Claw" })
  end)
end)

describe("bar layout: the slots its macros take, for combat setup", function()
  it("gives a macro its key on each laid-out page its page list names, one without a list every page laid out", function()
    local slots = Layout.MacroSlots(__roles, "DRUID", __feral.macros, druid(parse(OWNER)).knownId)
    expect(slots.TAUR_Attack).to_equal({ 1, 73, 85, 97 })
    expect(slots.TAUR_Interrupt).to_equal({ 101 })
    expect(slots.TAUR_Buff).to_equal({ 11, 83, 95, 107 })
    expect(slots.TAUR_EatDrink).to_equal({ 12, 84, 96, 108 })
    expect(slots.TAUR_Panic).to_equal(nil)
  end)
end)

-- The bars after the apply's writes (Layout.Steps), with the game's rules: a move needs an empty target and something
-- to move, a clear never takes what cannot be placed again, a place needs an empty slot and a spell's id. Returns the
-- bars, the slots written and the broken rules.
local CAN_PLACE = { spell = true, macro = true, item = true }
local function run(actions, ops)
  local bars, touched, broken = {}, {}, {}
  for slot = 1, 120 do bars[slot] = actions[slot] end
  for _, op in ipairs(ops) do
    if op.op == "move" then
      if bars[op.to] or not bars[op.from] then broken[#broken + 1] = "move " .. op.from .. ">" .. op.to end
      bars[op.to], bars[op.from] = bars[op.from], nil
      touched[op.from], touched[op.to] = true, true
    elseif op.op == "clear" then
      if not (bars[op.slot] and CAN_PLACE[bars[op.slot].kind]) then broken[#broken + 1] = "clear " .. op.slot end
      bars[op.slot], touched[op.slot] = nil, true
    else
      if bars[op.slot] or (op.action.kind == "spell" and op.action.id == nil) then broken[#broken + 1] = "place " .. op.slot end
      bars[op.slot], touched[op.slot] = op.action, true
    end
  end
  return bars, touched, broken
end

-- A spell's id for a place: the fixtures name spells only.
local function idOf(name) return "id:" .. name end

-- What applying the proposal leaves: "ok", or the first slot that differs from the preview, a slot written that the
-- preview does not list, a listed slot not written, a broken rule or a slot the writes cannot reach.
local function check(input, result)
  local ops, stuck = Layout.Steps(result.changes, idOf)
  if #stuck > 0 then return "stuck " .. stuck[1] end
  local bars, touched, broken = run(input.actions, ops)
  if #broken > 0 then return broken[1] end
  local listed = {}
  for _, c in ipairs(result.changes) do
    listed[c.slot] = true
    if not touched[c.slot] then return "not written " .. c.slot end
  end
  for slot in pairs(touched) do if not listed[slot] then return "unlisted " .. slot end end
  for slot = 1, 120 do
    local want = input.actions[slot]
    if result.state.laid[slot] then want = result.proposed[slot] end
    if not Layout.Same(bars[slot], want) then return "slot " .. slot .. " differs" end
  end
  return "ok", bars, ops
end

-- The undo record an apply keeps: each listed slot before and after.
local function record(result, before, after)
  local r = { slots = {}, before = {}, after = {} }
  for i, c in ipairs(result.changes) do
    r.slots[i], r.before[c.slot], r.after[c.slot] = c.slot, before[c.slot], after[c.slot]
  end
  return r
end

local function warriorInput(bars, known)
  return { roles = __roles, class = "WARRIOR", spec = "Arms", actions = parse(bars), known = known,
    knownId = function(id) return id == 2457 or id == 71 end, macros = {}, plan = {}, casts = {} }
end

local function mageInput(actions)
  return { roles = MAGE_FIXTURE, class = "MAGE", spec = "Frost", actions = actions, known = { "Arcane Explosion", "Arcane Intellect",
    "Blink", "Fire Blast", "Fireball", "Frost Armor", "Frost Nova", "Frostbolt", "Polymorph", "Teleport: Stormwind" },
    knownId = function() return false end, macros = {}, plan = {}, casts = {} }
end

describe("bar layout apply: the writes are the preview's list, nothing else", function()
  local cases = {
    { "Turok's druid bars", function() return druid(parse(OWNER), { [1328618] = true }) end },
    { "the owner's druid bars", function() return druid(parse(OWNER)) end },
    { "a warrior's stances", function()
      return warriorInput("73=spell:Heroic Strike,74=spell:Charge,75=spell:Rend,76=spell:Thunder Clap,77=spell:Hamstring,78=spell:Bloodrage,85=spell:Heroic Strike,86=spell:Taunt,87=spell:Sunder Armor,61=spell:Battle Shout,62=macro:My Macro",
        { "Battle Shout", "Battle Stance", "Bloodrage", "Charge", "Defensive Stance", "Hamstring", "Heroic Strike", "Rend",
          "Sunder Armor", "Taunt", "Thunder Clap" })
    end },
    { "a warrior moving Battle Shout for Heroic Strike", function()
      return warriorInput("73=spell:Battle Shout,74=spell:Heroic Strike,79=item:Hearthstone,80=macro:My Macro",
        { "Battle Shout", "Battle Stance", "Defensive Stance", "Heroic Strike" })
    end },
    { "a mage with no forms", function()
      return mageInput(parse("1=spell:Frostbolt,2=spell:Fireball,3=spell:Frost Nova,4=spell:Arcane Intellect,5=spell:Frost Armor,6=spell:Polymorph,7=spell:Teleport: Stormwind,8=spell:Fire Blast,9=spell:Arcane Explosion,10=spell:Blink,12=item:Hearthstone"))
    end },
  }
  for _, case in ipairs(cases) do
    it("leaves exactly the proposed bars, writing only the listed slots, for " .. case[1], function()
      local input = case[2]()
      local result = Layout.Propose(input)
      expect(#result.changes > 0).to_equal(true)
      expect((check(input, result))).to_equal("ok")
    end)
  end

  it("swaps two role spells on each other's keys: one is cleared and placed again, never lost", function()
    local input = warriorInput("73=spell:Rend,75=spell:Heroic Strike", { "Battle Stance", "Defensive Stance", "Heroic Strike", "Rend" })
    local result = Layout.Propose(input)
    expect(bar(result, 73)).to_equal("Heroic Strike,-,Rend,-,-,-,-,-,-,-,-,-")
    expect((check(input, result))).to_equal("ok")
  end)

  it("puts a higher rank on the same slot by clearing and placing the spell by its id", function()
    local input = { roles = __roles, class = "DRUID", spec = "Feral Combat", knownId = function(id) return id == 768 end,
      actions = { [3] = { kind = "spell", id = 8921, name = "Moonfire" } }, known = { { name = "Moonfire", id = 8924 } },
      macros = {}, plan = {}, casts = {} }
    local result = Layout.Propose(input)
    local status, bars, ops = check(input, result)
    expect(status).to_equal("ok")
    expect(bars[3].id).to_equal(8924)
    expect(ops[1]).to_equal({ op = "clear", slot = 3 })
  end)

  it("moves what cannot be placed again (a flyout) and never clears it", function()
    local actions = parse("1=spell:Frostbolt,5=spell:Frost Nova,9=spell:Arcane Explosion")
    actions[4] = { kind = "flyout", id = 9, name = "flyout" }
    local input = mageInput(actions)
    local result = Layout.Propose(input)
    local status, bars, ops = check(input, result)
    expect(status).to_equal("ok")
    expect(bars[4].name).to_equal("Arcane Explosion")
    local moved
    for _, op in ipairs(ops) do
      if op.op == "move" and op.from == 4 then moved = op.to end
      expect(op.op == "clear" and op.slot == 4).to_equal(false)
    end
    expect(bars[moved].kind).to_equal("flyout")
  end)

  it("cannot reach a slot whose action would have nowhere to go, and says which", function()
    local _, stuck = Layout.Steps({ { slot = 4, from = { kind = "flyout", id = 9, name = "flyout" },
      to = { kind = "spell", name = "Wrath", id = 5176 } } })
    expect(stuck).to_equal({ 4 })
  end)
end)

describe("bar layout apply: a druid's Cat Form page, as the live preview listed it", function()
  -- Turok's bars as the `bars` login entry in his save has them (read 2026-11-21): the Cat Form page holds TAUR_Attack,
  -- TAUR_Finisher and Prowl only. Shred, Rake and Ferocious Bite learned.
  local bars = parse(OWNER)
  bars[75], bars[76] = nil, nil
  local input = druid(bars, { [1328618] = true, [1822] = true, [5221] = true })
  local result = Layout.Propose(input)

  it("lists 1 TAUR_Attack, 2 TAUR_Finisher, 3 Rake, 4 Faerie Fire, 5 Prowl, 6 Shred, 7 Claw, 8 Ferocious Bite", function()
    expect(bar(result, 73)).to_equal("TAUR_Attack,TAUR_Finisher,Rake,Faerie Fire,Prowl,Shred,Claw,Ferocious Bite,-,-,-,-")
  end)

  it("writes exactly that: Rake, Shred, Claw and Ferocious Bite placed, nothing else written", function()
    local status, after, ops = check(input, result)
    expect(status).to_equal("ok")
    local placed = {}
    for i, op in ipairs(ops) do placed[i] = op.op .. ":" .. tostring(op.slot) .. ":" .. tostring(op.action and op.action.name) end
    local cat = {}
    for _, p in ipairs(placed) do
      local slot = tonumber(string.match(p, ":(%d+):"))
      if slot and slot >= 73 and slot <= 84 then cat[#cat + 1] = p end
    end
    expect(cat).to_equal({ "place:75:Rake", "place:78:Shred", "place:79:Claw", "place:80:Ferocious Bite" })
    for _, slot in ipairs({ 73, 74, 77 }) do expect(after[slot]).to_equal(bars[slot]) end
  end)
end)

describe("bar layout undo", function()
  local input = warriorInput("73=spell:Battle Shout,74=spell:Heroic Strike,79=item:Hearthstone,80=macro:My Macro,85=spell:Rend",
    { "Battle Shout", "Battle Stance", "Defensive Stance", "Heroic Strike", "Rend" })
  local result = Layout.Propose(input)
  local _, after = check(input, result)

  local function undo(now)
    local r = record(result, input.actions, after)
    local changes, changed, kept = Layout.UndoChanges(r, function(slot) return now[slot] end)
    local ops, stuck = Layout.Steps(changes, idOf)
    local bars, touched, broken = run(now, ops)
    return { bars = bars, changed = changed, kept = kept, stuck = stuck, broken = broken, touched = touched, record = r }
  end

  it("puts every slot the apply wrote back as it was", function()
    local u = undo(after)
    expect(#u.changed + #u.kept + #u.stuck + #u.broken).to_equal(0)
    for slot = 1, 120 do expect(Layout.Same(u.bars[slot], input.actions[slot])).to_equal(true) end
    for slot in pairs(u.touched) do expect(u.record.before[slot] ~= nil or u.record.after[slot] ~= nil).to_equal(true) end
  end)

  it("leaves a slot you changed since, keeps on the bars what it held, and puts back the rest", function()
    expect(after[78].name).to_equal("Battle Shout")
    local now = {}
    for slot = 1, 120 do now[slot] = after[slot] end
    now[73] = { kind = "spell", name = "Charge" }
    local u = undo(now)
    expect(u.changed).to_equal({ 73 })
    expect(u.kept).to_equal({ 78, 90 })
    expect(#u.broken + #u.stuck).to_equal(0)
    expect(u.bars[73].name).to_equal("Charge")
    expect(u.bars[78].name).to_equal("Battle Shout")
    expect(u.touched[73]).to_equal(nil)
    for _, slot in ipairs({ 74, 85, 87 }) do expect(Layout.Same(u.bars[slot], input.actions[slot])).to_equal(true) end
  end)
end)

-- Every class's form and stance pages, for every spec in data/research: a spell a TAUR macro on that page names (each
-- spell of a choice, not only the one it casts now) that holds a key of 1 to 5 there leaves it for a key of 6 to 10 of
-- that page; the apply writes exactly the preview's list and Undo puts the bars back.
-- Each class file, by its `-- json:` global above (tests/bar-roles.test.mjs checks every data/research file is listed).
local SPEC_KEYS, SPECS = {}, {}
for key in pairs(_G) do if string.sub(key, 1, 8) == "__class_" then SPEC_KEYS[#SPEC_KEYS + 1] = key end end
table.sort(SPEC_KEYS)
for i, key in ipairs(SPEC_KEYS) do SPECS[i] = _G[key] end

-- The name of each spell id a macro body names: the class files' and shared macros', then the fixture macros' below.
local SPELL = { [768] = "Cat Form", [5221] = "Shred", [1082] = "Claw", [1328618] = "Ferocious Bite", [1079] = "Rip",
  [75] = "Auto Shot", [1130] = "Hunter's Mark", [982] = "Revive Pet", [136] = "Mend Pet", [5384] = "Feign Death",
  [8936] = "Regrowth", [774] = "Rejuvenation", [5185] = "Healing Touch", [17] = "Power Word: Shield",
  [2050] = "Lesser Heal", [2054] = "Heal", [19750] = "Flash of Light", [635] = "Holy Light",
  [8004] = "Lesser Healing Wave", [331] = "Healing Wave",
  [12294] = "Mortal Strike", [78] = "Heroic Strike", [100] = "Charge", [772] = "Rend", [1833] = "Cheap Shot",
  [8676] = "Ambush", [1752] = "Sinister Strike", [5487] = "Bear Form", [9634] = "Dire Bear Form", [779] = "Swipe",
  [1328617] = "Lacerate", [6807] = "Maul", [6785] = "Ravage", [407995] = "Primal Bite", [99] = "Demoralizing Roar",
  [5211] = "Bash", [14251] = "Riposte", [2565] = "Shield Block", [6572] = "Revenge", [72] = "Shield Bash",
  [2458] = "Berserker Stance", [6552] = "Pummel", [18499] = "Berserker Rage", [3045] = "Rapid Fire", [20572] = "Blood Fury",
  [1259799] = "Racial 1259799", [20554] = "Berserking", [1286304] = "Berserking" }

-- Keyed macros beyond the druid's (no other class file has one yet), each with a choice: a warrior's on keys 1 and 3
-- of every stance page, a rogue's on key 3 of the main and Stealth bars.
local EXTRA = {
  WARRIOR = { { name = "TAUR_Strike", bar = 1, body = "#showtooltip\n/startattack\n/cast {12294|78}" },
    { name = "TAUR_Open", bar = 3, body = "#showtooltip\n/cast [stance:1] {100}; {772}" } },
  ROGUE = { { name = "TAUR_Open", bar = 3, body = "#showtooltip\n/cast [stealth] {1833|8676}; {1752}" } },
}

local KEY_ROLE = { attack = true, finisher = true, opener = true, area = true, control = true }

-- Each spell id a macro body names, of a choice every one.
local function namedIds(body)
  local ids = {}
  for inner in string.gmatch(body or "", "{%??([%w:|]+)}") do
    local forms = string.match(inner, "^form:([%d|]+)$")
    if forms then
      for id in string.gmatch(forms, "%d+") do ids[#ids + 1] = tonumber(id) end
    elseif not string.find(inner, ":", 1, true) then
      for id in string.gmatch(inner, "%d+") do ids[#ids + 1] = tonumber(id) end
    end
  end
  return ids
end

-- A spell's role and the page keys it belongs on, from bar-roles.json as it reads.
local function roleOf(class, spec, name)
  local cls = __roles.classes[class]
  local function find(groups, default)
    for role, g in pairs(groups or {}) do
      for _, e in ipairs(g.spells or {}) do
        if (type(e) == "string" and e or e.name) == name then
          local over = type(e) == "table" and e.spec and e.spec[spec]
          return over or role, type(e) == "table" and (e.specPages and e.specPages[spec] or e.pages) or default
        end
      end
    end
  end
  local role, pages = find(cls.roles, cls.defaultPages)
  if role then return role, pages end
  return find(__shared.roles, { "all" })
end

local function onPage(pages, key)
  for _, k in ipairs(pages or {}) do if k == "all" or k == key then return true end end
  return false
end

-- The plan as tools/plan.mjs builds it: the spec's macros, the shared ones, the class's; then the fixture macros.
local function planOf(spec)
  local plan = {}
  for _, list in ipairs({ spec.macros or {}, __shared.macros, (__shared.classes[spec.class] or {}).macros or {},
    EXTRA[spec.class] or {} }) do
    for _, m in ipairs(list) do if forSpec(m, spec.spec) then plan[#plan + 1] = m end end
  end
  return ns.Plan.ForMode({ macros = plan }, spec.mode).macros
end

local MODES = { false }
for _, m in ipairs(__roles.modes.list) do if m.select == "profile" then MODES[#MODES + 1] = m.key end end

local function inMode(spec, mode)
  local copy = {}
  for k, v in pairs(spec) do copy[k] = v end
  copy.mode = mode or nil
  return copy
end
local function modeLabel(mode) return mode and (mode .. " profile") or "no profile" end

-- The input for a spec: every form and stance known, every spell its macros name known (the first of a choice too),
-- and with `full` every role spell of the class; the plan macros on the slots combat setup keeps them on, and `seed`
-- (slot -> spell name) on top.
local function tableInput(spec, full, seed)
  local class, plan = spec.class, planOf(spec)
  local knownIds, names = {}, {}
  for _, p in ipairs(__roles.classes[class].pages) do
    for _, id in ipairs(p.spells or {}) do knownIds[id] = true end
  end
  for _, m in ipairs(plan) do
    for _, id in ipairs(namedIds(m.body)) do knownIds[id] = true end
  end
  for id in pairs(knownIds) do if SPELL[id] then names[SPELL[id]] = true end end
  if full then
    for role, g in pairs(__roles.classes[class].roles) do
      if role ~= "skip" then
        for _, e in ipairs(g.spells or {}) do names[type(e) == "string" and e or e.name] = true end
      end
    end
  end
  local known = {}
  for name in pairs(names) do known[#known + 1] = name end
  table.sort(known)
  local env = { known = function(id) return knownIds[id] == true end, spellName = function(id) return SPELL[id] end }
  local actions, macros = {}, {}
  for name, slots in pairs(Layout.MacroSlots(__roles, class, plan, env.known)) do
    for _, slot in ipairs(slots) do actions[slot] = { kind = "macro", name = name } end
  end
  for _, m in ipairs(plan) do macros[m.name] = true end
  for slot, name in pairs(seed or {}) do actions[slot] = { kind = "spell", name = name } end
  local casts, order, castNames = Layout.Casts(plan, env)
  return { roles = __roles, class = class, spec = spec.spec, mode = spec.mode, actions = actions, known = known,
    knownId = env.known, macros = macros, plan = plan, casts = casts, castOrder = order, castNames = castNames, bound = {} }
end

-- The spells the macros on a page name that belong on keys 1 to 5 of it (name -> true), by the data alone.
local function namedOn(input, page)
  local base, out = (page.page - 1) * 12, {}
  for _, m in ipairs(input.plan) do
    local here = false
    for k = 1, 12 do
      local a = input.actions[base + k]
      if a and a.kind == "macro" and a.name == m.name then here = true end
    end
    if here then
      for _, id in ipairs(namedIds(m.body)) do
        local name = SPELL[id]
        expect(name and "named" or ("no name for spell " .. id .. " in " .. m.name)).to_equal("named")
        local role, pages = roleOf(input.class, input.spec, name)
        if input.knownId(id) and KEY_ROLE[role] and onPage(pages, page.key) then out[name] = true end
      end
    end
  end
  return out
end

local function formPages(class)
  local list = {}
  for _, p in ipairs(__roles.classes[class].pages) do if p.spells then list[#list + 1] = p end end
  return list
end

-- What a proposal breaks: "ok", or the first rule it breaks.
local function tableVerdict(input, result)
  for _, page in ipairs(formPages(input.class)) do
    local base = (page.page - 1) * 12
    for name in pairs(namedOn(input, page)) do
      local had, on = false, false
      for k = 1, 12 do
        local a = input.actions[base + k]
        if a and a.kind == "spell" and a.name == name then had = true end
        local b = result.proposed[base + k]
        if b and b.kind == "spell" and b.name == name then
          if k <= 5 then return name .. " on " .. page.label .. " " .. k end
          if k <= 10 then on = true end
        end
      end
      if had and not on then return name .. " has no key of 6 to 10 on the " .. page.label end
    end
  end
  local text = Layout.PreviewText(result, input.spec)
  if shown(result, text) ~= "shown" then return shown(result, text) end
  local status, after = check(input, result)
  if status ~= "ok" then return "apply: " .. status end
  local changes = Layout.UndoChanges(record(result, input.actions, after), function(slot) return after[slot] end)
  local ops, stuck = Layout.Steps(changes, idOf)
  local bars, _, broken = run(after, ops)
  if #stuck + #broken > 0 then return "undo stuck or broken" end
  for slot = 1, 120 do
    if not Layout.Same(bars[slot], input.actions[slot]) then return "undo leaves slot " .. slot end
  end
  if #Layout.Propose(applied(input, result)).changes > 0 then return "changes on its own proposal" end
  return "ok"
end

describe("bar layout table: no spell a page's TAUR macro names stays on keys 1 to 5 of that page", function()
  local visited, seeded = 0, {}
  for _, base in ipairs(SPECS) do
   for _, mode in ipairs(MODES) do
    local spec = inMode(base, mode)
    for _, page in ipairs(formPages(spec.class)) do
      visited = visited + 1
      for _, full in ipairs({ false, true }) do
        local plain = tableInput(spec, full)
        local base, names = (page.page - 1) * 12, {}
        for name in pairs(namedOn(plain, page)) do names[#names + 1] = name end
        table.sort(names)
        local free = {}
        for k = 1, 5 do if not plain.actions[base + k] then free[#free + 1] = base + k end end
        local cases = { { label = "as combat setup leaves them" } }
        for _, name in ipairs(names) do
          for _, slot in ipairs(free) do
            cases[#cases + 1] = { label = name .. " on key " .. (slot - base), seed = { [slot] = name } }
          end
        end
        if #names > 0 and #free > 0 then
          local all = {}
          for i, slot in ipairs(free) do all[slot] = names[(i - 1) % #names + 1] end
          cases[#cases + 1] = { label = "each on a free key at once", seed = all }
        end
        if #cases > 1 then seeded[spec.class] = (seeded[spec.class] or 0) + #cases - 1 end
        it(string.format("%s %s, %s, %s, %s: %d cases", spec.class, spec.spec, modeLabel(mode), page.label,
          full and "every role spell known" or "only its macros' spells known", #cases), function()
          for _, c in ipairs(cases) do
            local input = tableInput(spec, full, c.seed)
            expect(c.label .. ": " .. tableVerdict(input, Layout.Propose(input))).to_equal(c.label .. ": ok")
          end
        end)
      end
    end
   end
  end

  it("reads every class file and seeds the druid's, the warrior's and the rogue's form and stance pages", function()
    for _, spec in ipairs(SPECS) do expect(__roles.classes[spec.class] ~= nil).to_equal(true) end
    expect(visited > 0).to_equal(true)
    for _, class in ipairs({ "DRUID", "WARRIOR", "ROGUE" }) do expect((seeded[class] or 0) > 0).to_equal(true) end
  end)
end)

-- A known role spell whose key on a page holds a plan macro that does not cast it, and that no button of the page shows
-- (its own 12 slots or a side bar, which every form shows), is never dropped unsaid: the preview's "Not placed:" line
-- names it and the spell the macro casts in its place.
local NOT_PLACED_NAMES = { [5215] = "Prowl", [5487] = "Bear Form", [6807] = "Maul", [779] = "Swipe", [5176] = "Wrath",
  [1784] = "Stealth", [703] = "Garrote", [2098] = "Eviscerate", [1943] = "Rupture", [2457] = "Battle Stance",
  [71] = "Defensive Stance", [7384] = "Overpower", [6572] = "Revenge" }
for id, name in pairs(SPELL) do NOT_PLACED_NAMES[id] = NOT_PLACED_NAMES[id] or name end
local ROGUE_FINISHER = { name = "TAUR_Finisher", bar = 2, body = "#showtooltip\n/cast {2098}" }

-- class, spec, the plan, the spells known by name (forms and stances included), the bars (slot=kind:name).
local function notPlacedInput(class, spec, plan, knownNames, bars)
  local byName, knownIds = {}, {}
  for _, n in ipairs(knownNames) do byName[n] = true end
  for id, n in pairs(NOT_PLACED_NAMES) do if byName[n] then knownIds[id] = true end end
  local env = { known = function(id) return knownIds[id] == true end, spellName = function(id) return NOT_PLACED_NAMES[id] end }
  local macros = {}
  for _, m in ipairs(plan) do macros[m.name] = true end
  local casts, order, castNames = Layout.Casts(plan, env)
  return { roles = __roles, class = class, spec = spec, actions = parse(bars), known = knownNames, knownId = env.known,
    macros = macros, plan = plan, casts = casts, castOrder = order, castNames = castNames, bound = {} }
end

local CAT_BARS = "1=macro:TAUR_Attack,2=macro:TAUR_Finisher,73=macro:TAUR_Attack,74=macro:TAUR_Finisher"
local PROWL_BARS = CAT_BARS .. ",85=macro:TAUR_Attack,86=macro:TAUR_Finisher"
local STRIKE_BARS = "73=macro:TAUR_Strike,75=macro:TAUR_Open,85=macro:TAUR_Strike,87=macro:TAUR_Open"
local WARRIOR_KNOWN = { "Battle Stance", "Defensive Stance", "Mortal Strike", "Heroic Strike", "Overpower", "Revenge" }
local STRIKE = "holds TAUR_Strike, which casts Mortal Strike"

-- { case, input, every "spell: why" the proposal lists, sorted }.
local NOT_PLACED_CASES = {
  { "druid Cat Form: Rip on no bar is no loss, TAUR_Finisher casting it in a group and Ferocious Bite solo",
    notPlacedInput("DRUID", "Feral Combat", __feral.macros, { "Cat Form", "Claw", "Ferocious Bite", "Rip" }, CAT_BARS),
    {} },
  { "druid Cat Form and Prowl: Rip on no bar, cast by TAUR_Finisher on each page",
    notPlacedInput("DRUID", "Feral Combat", __feral.macros, { "Cat Form", "Claw", "Ferocious Bite", "Prowl", "Rip" }, PROWL_BARS),
    {} },
  { "druid Cat Form: Rip before Ferocious Bite is learned, which the macro casts",
    notPlacedInput("DRUID", "Feral Combat", __feral.macros, { "Cat Form", "Claw", "Rip" }, CAT_BARS), {} },
  { "druid Cat Form: Rip on the page already",
    notPlacedInput("DRUID", "Feral Combat", __feral.macros, { "Cat Form", "Claw", "Ferocious Bite", "Rip" }, CAT_BARS .. ",81=spell:Rip"), {} },
  { "druid Cat Form: Rip on a side bar",
    notPlacedInput("DRUID", "Feral Combat", __feral.macros, { "Cat Form", "Claw", "Ferocious Bite", "Rip" }, CAT_BARS .. ",61=spell:Rip"), {} },
  { "druid Cat Form: Rip not known",
    notPlacedInput("DRUID", "Feral Combat", __feral.macros, { "Cat Form", "Claw", "Ferocious Bite" }, CAT_BARS), {} },
  { "druid main bar: Wrath behind TAUR_Attack, which shifts to Cat Form and casts Claw",
    notPlacedInput("DRUID", "Feral Combat", __feral.macros, { "Cat Form", "Claw", "Wrath" }, CAT_BARS),
    { "Wrath: the attack key, Main bar 1, holds TAUR_Attack, which casts Claw" } },
  { "druid Bear Form: no macro holds a key, so Maul and Swipe take theirs",
    notPlacedInput("DRUID", "Feral Combat", __feral.macros, { "Bear Form", "Maul", "Swipe" }, "1=macro:TAUR_Attack,2=macro:TAUR_Finisher"), {} },
  { "rogue Stealth: Garrote and Ambush behind TAUR_Open, which casts Cheap Shot; none on the main bar, where no opener belongs",
    notPlacedInput("ROGUE", "Combat", EXTRA.ROGUE, { "Stealth", "Cheap Shot", "Ambush", "Garrote", "Sinister Strike" }, "3=macro:TAUR_Open,75=macro:TAUR_Open"),
    { "Ambush: the opener key, Stealth bar 3, holds TAUR_Open, which casts Cheap Shot",
      "Garrote: the opener key, Stealth bar 3, holds TAUR_Open, which casts Cheap Shot" } },
  { "rogue main bar: Rupture behind TAUR_Finisher, which casts Eviscerate",
    notPlacedInput("ROGUE", "Combat", { ROGUE_FINISHER }, { "Eviscerate", "Rupture" }, "2=macro:TAUR_Finisher"),
    { "Rupture: the finisher key, Main bar 2, holds TAUR_Finisher, which casts Eviscerate" } },
  { "warrior Battle and Defensive Stance: each stance's own attacks behind TAUR_Strike",
    notPlacedInput("WARRIOR", "Arms", EXTRA.WARRIOR, WARRIOR_KNOWN, STRIKE_BARS),
    { "Heroic Strike: the attack key, Battle Stance bar 1, " .. STRIKE, "Heroic Strike: the attack key, Defensive Stance bar 1, " .. STRIKE,
      "Overpower: the attack key, Battle Stance bar 1, " .. STRIKE, "Revenge: the attack key, Defensive Stance bar 1, " .. STRIKE } },
  { "warrior stances: Heroic Strike on a side bar, Overpower on the Battle Stance page",
    notPlacedInput("WARRIOR", "Arms", EXTRA.WARRIOR, WARRIOR_KNOWN, STRIKE_BARS .. ",61=spell:Heroic Strike,80=spell:Overpower"),
    { "Revenge: the attack key, Defensive Stance bar 1, " .. STRIKE } },
}

local function listed(result)
  local out = {}
  for _, n in ipairs(result.notPlaced) do out[#out + 1] = n.name .. ": " .. n.why end
  table.sort(out)
  return out
end

-- Every page laid out: a known role spell of a key a plan macro holds, for that page, is cast by one of the page's key
-- macros, has a button the page shows, or is named for that page. "ok", or the first spell dropped unsaid.
local function unsaid(input, result)
  for _, page in ipairs(result.pages) do
    local base, castByKeys, held = (page.page - 1) * 12, {}, {}
    for _, m in ipairs(input.plan) do
      local a = type(m.bar) == "number" and m.bar <= 5 and input.actions[base + m.bar]
      if a and a.kind == "macro" and a.name == m.name then
        held[m.bar] = m.name
        for n in pairs(input.casts[m.name] or {}) do castByKeys[n] = true end
      end
    end
    local function shows(name)
      for slot = 1, 120 do
        local a = result.state.laid[slot] and result.proposed[slot] or input.actions[slot]
        if a and a.kind == "spell" and a.name == name and ((slot > base and slot <= base + 12) or (slot >= 25 and slot <= 72)) then return true end
      end
      return false
    end
    for _, name in ipairs(input.known) do
      local role, pages = roleOf(input.class, input.spec, name)
      local k = KEY_ROLE[role] and Layout.KEYS[role]
      if k and held[k] and onPage(pages, page.key) and not castByKeys[name] and not shows(name) then
        local label = Layout.Label(result.state, base + k)
        if not has(result.notPlaced, function(n) return n.name == name and contains(n.why, label) end) then
          return name .. " behind " .. held[k] .. " on the " .. page.label
        end
      end
    end
  end
  return "ok"
end

describe("bar layout: a role spell behind a plan macro's key is named, never dropped unsaid", function()
  for _, c in ipairs(NOT_PLACED_CASES) do
    it(c[1], function()
      local result = Layout.Propose(c[2])
      expect(listed(result)).to_equal(c[3])
      expect(unsaid(c[2], result)).to_equal("ok")
      local text = Layout.PreviewText(result, c[2].spec)
      for _, n in ipairs(result.notPlaced) do
        expect(contains(text, "Not placed: " .. n.name .. " (" .. n.why .. ")")).to_equal(true)
      end
    end)
  end

  for _, spec in ipairs(SPECS) do
    for _, full in ipairs({ false, true }) do
      it(string.format("%s %s, %s", spec.class, spec.spec, full and "every role spell known" or "only its macros' spells known"), function()
        local input = tableInput(spec, full)
        expect(unsaid(input, Layout.Propose(input))).to_equal("ok")
      end)
    end
  end
end)

-- The owner's bars at the live preview of 2026-12-04 (Turok, Tauren Feral druid, level 28, Feral Combat 19 points),
-- as the `bars login` journal entry has them: the layout applied once before, the main, Cat Form and Bear Form pages
-- rearranged since.
local LIVE = "1=spell:Wrath,2=spell:Moonfire,3=spell:Starfire,4=spell:Faerie Fire,5=spell:Entangling Roots,6=spell:Nature's Grasp,8=spell:Rejuvenation,9=spell:Regrowth,10=spell:Healing Touch,12=spell:War Stomp,49=macro:TAUR_Target,50=macro:TAUR_Panic,51=macro:TAUR_Buff,52=macro:TAUR_EatDrink,61=spell:Thorns,62=spell:Mark of the Wild,73=spell:Claw,74=spell:Shred,75=spell:Rake,76=spell:Rip,77=spell:Ferocious Bite,78=spell:Faerie Fire,79=spell:Dash,84=spell:Prowl,85=macro:TAUR_Attack,86=macro:TAUR_Finisher,90=spell:Shred,91=spell:Claw,92=spell:Ferocious Bite,97=spell:Attack,98=spell:Maul,99=spell:Bash,100=spell:Swipe,101=spell:Enrage,102=spell:Growl,103=spell:Demoralizing Roar,109=spell:Attack"

describe("bar layout: the owner's live preview at level 28", function()
  local input = druid(parse(LIVE), { [1328618] = true, [5221] = true })
  for _, name in ipairs({ "Rake", "Dash", "Maul", "Bash", "Swipe", "Enrage", "Growl", "Demoralizing Roar", "Abolish Poison",
    "Aquatic Form" }) do input.known[#input.known + 1] = name end
  local result = Layout.Propose(input)
  local text = Layout.PreviewText(result, "Feral Combat (19 points)")

  -- Forever casts Faerie Fire in Cat Form at no cost (Blizzard's beta notes, bar-roles.json S7): the area key 4.
  it("gives Faerie Fire the Cat Form area key 4 and the macros' spells keys 6 to 10, each move said", function()
    expect(contains(text, "Cat Form bar 4: Rip -> Faerie Fire (Rip moves to Cat Form bar 10)")).to_equal(true)
    expect(contains(text, "Cat Form bar 6: Faerie Fire -> Ferocious Bite (Faerie Fire moves to Cat Form bar 4)")).to_equal(true)
    expect(contains(text, "moves to Main bar 4")).to_equal(false)
    expect(bar(result, 73)).to_equal("TAUR_Attack,TAUR_Finisher,Rake,Faerie Fire,-,Ferocious Bite,Dash,Shred,Claw,Rip,-,Prowl")
  end)

  it("gives the main bar the macros on keys 1 and 2 and Moonfire, the caster opener, key 3", function()
    expect(bar(result, 1)).to_equal("TAUR_Attack,TAUR_Finisher,Moonfire,Faerie Fire,Entangling Roots,Nature's Grasp,Wrath,Rejuvenation,Regrowth,Healing Touch,Starfire,War Stomp")
  end)

  it("gives the Bear Form page the macros on keys 1 and 2, Faerie Fire and Bash on 4 and 5, Swipe and Maul on keys 6 to 10", function()
    expect(bar(result, 97)).to_equal("TAUR_Attack,TAUR_Finisher,-,Faerie Fire,Bash,Growl,Demoralizing Roar,Swipe,Maul,Attack,Enrage,-")
  end)

  it("shows every change and proposes none on its own proposal", function()
    expect(shown(result, text)).to_equal("shown")
    expect((check(input, result))).to_equal("ok")
    expect(#Layout.Propose(applied(input, result)).changes).to_equal(0)
  end)
end)

-- The Forever feral rows of bar-roles.json: Ravage opens from Prowl over Pounce (Icy Veins and Method, S11 there), the
-- one Feral Charge talent charges in Cat Form too (S10), and Faerie Fire keeps the Bear Form area key 4 for Swipe.
describe("bar layout: the Forever feral openers and area keys", function()
  local function propose(line, names)
    local input = druid(parse(line))
    for _, name in ipairs(names) do input.known[#input.known + 1] = name end
    return Layout.Propose(input)
  end

  it("gives the Prowl bar's opener key 3 to Ravage when Pounce is known too", function()
    local result = propose("73=macro:TAUR_Attack,74=macro:TAUR_Finisher", { "Pounce", "Ravage" })
    expect(at(result, 87)).to_equal("Ravage")
  end)

  it("gives the Cat Form opener key 3 to Feral Charge before Rake is learned, and to Rake after", function()
    expect(at(propose("73=macro:TAUR_Attack,74=macro:TAUR_Finisher", { "Feral Charge" }), 75)).to_equal("Feral Charge")
    expect(at(propose("73=macro:TAUR_Attack,74=macro:TAUR_Finisher", { "Feral Charge", "Rake" }), 75)).to_equal("Rake")
  end)

  it("keeps Swipe on the Bear Form area key 4 and Faerie Fire off the Prowl bar", function()
    local result = propose("4=spell:Faerie Fire,97=spell:Maul", { "Swipe" })
    expect(at(result, 100)).to_equal("Swipe")
    expect(at(result, 88)).to_equal(nil)
  end)
end)

-- Every spec of every class, on seeded scrambles of its laid-out pages and side bars (role spells, other spells of
-- the class, a racial, an item, a player macro and the plan macros, some twice and on several bars): what the owner's
-- rules R16 and R20 promise of any proposal.
local function isRole(class, spec, name)
  if KEY_ROLE[(roleOf(class, spec, name))] then return true end
  for role in pairs(KEY_ROLE) do
    local g = __roles.shared.roles[role]
    for _, e in ipairs(g and g.spells or {}) do if (type(e) == "string" and e or e.name) == name then return true end end
  end
  return false
end

local BAG_POOL = { { id = 6948, name = "Hearthstone", minLevel = 0 }, { id = 929, name = "Healing Potion", minLevel = 12 },
  { id = 13446, name = "Major Healing Potion", minLevel = 45 }, { id = 5512, name = "Minor Healthstone", minLevel = 0 },
  { id = 2581, name = "Heavy Linen Bandage", minLevel = 0 }, { id = 4541, name = "Freshly Baked Bread", minLevel = 15, spell = "Food" },
  { id = 1179, name = "Ice Cold Milk", minLevel = 15, spell = "Drink" }, { id = 3385, name = "Lesser Mana Potion", minLevel = 14 },
  { id = 279981, name = "Basic Campfire Kit", minLevel = 0 }, { id = 6256, name = "Fishing Pole", minLevel = 0 },
  { id = 291005, name = "Camper's Lure", minLevel = 0 }, { id = 4384, name = "Explosive Sheep", minLevel = 0 },
  { id = 18232, name = "Field Repair Bot 74A", minLevel = 0 } }

local function scrambled(spec, seed)
  local input = tableInput(spec, true)
  local cls = __roles.classes[spec.class]
  local pool = { { kind = "item", id = 6948, name = "Hearthstone" }, { kind = "macro", name = "My Macro" } }
  -- Every race's active racials (bar-roles.json shared), so each class meets each race's buttons.
  for _, e in ipairs(__roles.shared.roles.shared.spells) do pool[#pool + 1] = { kind = "spell", name = type(e) == "string" and e or e.name } end
  local names = {}
  for _, g in pairs(cls.roles) do
    for _, e in ipairs(g.spells or {}) do names[#names + 1] = type(e) == "string" and e or e.name end
  end
  table.sort(names)
  for _, name in ipairs(names) do pool[#pool + 1] = { kind = "spell", name = name } end
  for _, m in ipairs(input.plan) do pool[#pool + 1] = { kind = "macro", name = m.name } end
  local x = seed * 7919
  local function rand(n)
    x = (x * 1103515245 + 12345) % 2147483648
    return math.floor(x / 65536) % n + 1
  end
  local slots = {}
  for _, p in ipairs(cls.pages) do for k = 1, 12 do slots[#slots + 1] = (p.page - 1) * 12 + k end end
  for slot = 25, 72, 3 do slots[#slots + 1] = slot end
  local fill = 2 + seed % 3
  local actions = {}
  for _, slot in ipairs(slots) do
    if rand(4) <= fill then actions[slot] = pool[rand(#pool)] end
  end
  input.actions = actions
  input.fillItems, input.level, input.faction = true, 10 + seed * 4, seed % 2 == 0 and "Horde" or "Alliance"
  input.bags = {}
  for i, b in ipairs(BAG_POOL) do
    if rand(3) > 1 or i == 1 then input.bags[#input.bags + 1] = b end
  end
  input.mounts = { { id = 71, name = "Gray Kodo", faction = "Horde", usable = true },
    { id = 6, name = "Brown Horse", faction = "Alliance", usable = true } }
  if seed % 2 == 0 then
    for _, name in ipairs({ "TAUR_Panic", "TAUR_Bandage", "TAUR_EatDrink", "TAUR_Camp", "TAUR_Fish" }) do input.macros[name] = nil end
  end
  return input
end

-- "ok", or the first promise a proposal breaks.
local function promises(input, result)
  local text = Layout.PreviewText(result, input.spec)
  local barOf = function(slot) return math.floor((slot - 1) / 12) end
  for _, slot in ipairs(result.slots) do
    local a = input.actions[slot]
    if a then
      local kept = false
      for k = 1, 12 do
        local b = result.proposed[barOf(slot) * 12 + k]
        if b and Layout.Identity(b) == Layout.Identity(a) then kept = true end
      end
      if not kept then return a.name .. " leaves the bar of slot " .. slot end
    end
  end
  for _, c in ipairs(result.changes) do
    local from, to = c.from, c.to
    local role = from and from.kind == "spell" and isRole(input.class, input.spec, from.name)
    local needed = to and ((to.kind == "spell" and isRole(input.class, input.spec, to.name)) or
      (to.kind == "macro" and string.sub(to.name, 1, 5) == "TAUR_"))
    if from and not role and not needed then return from.name .. " leaves slot " .. c.slot .. " for no role spell" end
    if not from and to and (to.kind == "item" or to.kind == "summonmount") and result.state.added[c.slot] then
      if c.slot < 25 or c.slot > 72 then return to.name .. " placed off the side bars at slot " .. c.slot end
      for slot = 1, 120 do
        local a = input.actions[slot]
        if a and Layout.Identity(a) == Layout.Identity(to) then return to.name .. " placed again beside slot " .. slot end
      end
    end
    local dest = result.moved[c.slot]
    if from and dest then
      if barOf(dest) ~= barOf(c.slot) then return from.name .. " said to move to another bar from slot " .. c.slot end
      if Layout.Identity(result.proposed[dest]) ~= Layout.Identity(from) then return from.name .. " said to move to " .. dest end
    end
  end
  if shown(result, text) ~= "shown" then return shown(result, text) end
  local status = check(input, result)
  if status ~= "ok" then return "apply: " .. status end
  local again = Layout.Propose(applied(input, result))
  if #again.changes > 0 then return "the second preview changes slot " .. again.changes[1].slot end
  return "ok"
end

describe("bar layout table: no action leaves its bar, a non-role action moves only for a role spell, and a second preview is all keeps", function()
  local SEEDS = 12
  for _, base in ipairs(SPECS) do
    for _, mode in ipairs(MODES) do
      local spec = inMode(base, mode)
      it(string.format("%s %s, %s, %d scrambled bars", spec.class, spec.spec, modeLabel(mode), SEEDS), function()
        for seed = 1, SEEDS do
          local input = scrambled(spec, seed)
          expect("seed " .. seed .. ": " .. promises(input, Layout.Propose(input))).to_equal("seed " .. seed .. ": ok")
        end
      end)
    end
  end

  it("places side-bar items in the scrambles and leaves some to a TAUR macro, so the item promises are exercised", function()
    local added, covered = 0, 0
    for _, spec in ipairs(SPECS) do
      for seed = 1, SEEDS do
        local result = Layout.Propose(scrambled(spec, seed))
        for _ in pairs(result.state.added) do added = added + 1 end
        covered = covered + #result.covered
      end
    end
    expect(added > 0 and covered > 0).to_equal(true)
  end)

  it("finds the cross-bar removal it guards: Faerie Fire on the Cat Form bar while the main bar has it", function()
    local input = druid(parse("4=spell:Faerie Fire,73=macro:TAUR_Attack,74=macro:TAUR_Finisher,78=spell:Faerie Fire"))
    local result = Layout.Propose(input)
    expect(promises(input, result)).to_equal("ok")
    expect(at(result, 4)).to_equal("Faerie Fire")
    expect(at(result, 76)).to_equal("Faerie Fire")
    expect(contains(Layout.PreviewText(result, "Feral Combat"), "Cat Form bar 6: Faerie Fire -> empty (Faerie Fire moves to Cat Form bar 4)")).to_equal(true)
  end)

  it("says a copy that leaves a key stays on the bar's other button, not that it moves there", function()
    local input = druid(parse("73=macro:TAUR_Attack,74=macro:TAUR_Finisher,76=spell:Rip,78=spell:Rip"), { [1328618] = true })
    local result = Layout.Propose(input)
    expect(promises(input, result)).to_equal("ok")
    local text = Layout.PreviewText(result, "Feral Combat")
    expect(contains(text, "Cat Form bar 4: Rip -> empty (Rip stays on Cat Form bar 6, its other button)")).to_equal(true)
  end)

  it("keeps a role spell whose own key is held when its old slot is taken: Fireball stays, unlisted, Frostbolt is not placed", function()
    local actions = { [1] = { kind = "spell", name = "Fireball" } }
    for k = 2, 12 do actions[k] = { kind = "macro", name = "M" .. k } end
    local input = mageInput(actions)
    local result = Layout.Propose(input)
    expect(promises(input, result)).to_equal("ok")
    expect(at(result, 1)).to_equal("Fireball")
    expect(#result.changes).to_equal(0)
    local lines = listed(result)
    expect(has(lines, function(l) return string.sub(l, 1, 9) == "Fireball:" end)).to_equal(false)
    expect(has(lines, function(l) return l == "Frostbolt: Main bar 1 holds Fireball and its bar has no empty slot to move it to" end)).to_equal(true)
  end)
end)

-- A spell on a page for one spec only: specPages (spec tab -> page keys) replaces its pages for that spec, and every
-- other spec keeps its pages. The owner's example: Protection's Charge on the Defensive Stance page (with Vanguard).
describe("bar layout: a spell's pages for one spec", function()
  local roles = { classes = { WARRIOR = {
    pages = { { key = "battle", page = 7, spells = { 2457 }, label = "Battle Stance bar" },
      { key = "defensive", page = 8, spells = { 71 }, label = "Defensive Stance bar" } },
    defaultPages = { "battle", "defensive" },
    roles = { opener = { spells = { { name = "Charge", pages = { "battle" }, specPages = { Protection = { "battle", "defensive" } } },
      { name = "Rend", pages = { "battle", "defensive" } } } } } } } }
  local function propose(spec)
    return Layout.Propose({ roles = roles, class = "WARRIOR", spec = spec, actions = {}, known = { "Charge", "Rend" },
      knownId = function(id) return id == 2457 or id == 71 end, macros = {}, plan = {} })
  end

  it("puts Charge on the opener key 3 of both stance pages for Protection", function()
    local result = propose("Protection")
    expect({ at(result, 75), at(result, 87) }).to_equal({ "Charge", "Charge" })
  end)

  it("keeps Charge on the Battle Stance page alone for Arms, Rend taking the Defensive Stance opener key", function()
    local result = propose("Arms")
    expect({ at(result, 75), at(result, 87) }).to_equal({ "Charge", "Rend" })
  end)
end)

-- The layout places a role spell only when the character knows it: an unknown higher-priority spell never takes a key.
describe("bar layout: only known spells are placed", function()
  local roles = { classes = { MAGE = { pages = { { key = "none", page = 1, label = "Main bar" } }, defaultPages = { "none" },
    roles = { attack = { spells = { "Frostbolt", "Fireball" } }, control = { spells = { "Frost Nova" } } } } } }
  local function propose(known)
    return Layout.Propose({ roles = roles, class = "MAGE", actions = {}, known = known, knownId = function() return false end,
      macros = {}, plan = {} })
  end

  it("gives the attack key to Fireball while Frostbolt, listed first, is not known", function()
    local result = propose({ "Fireball" })
    expect({ at(result, 1), at(result, 5) }).to_equal({ "Fireball", nil })
  end)

  it("gives it to Frostbolt once known, and Frost Nova the control key", function()
    local result = propose({ "Fireball", "Frostbolt", "Frost Nova" })
    expect({ at(result, 1), at(result, 5) }).to_equal({ "Frostbolt", "Frost Nova" })
  end)
end)

-- Every class and spec in data/research: an entry with specPages sits on the key of its role on exactly the pages it
-- names for that spec (its pages for any other spec), with only it and the forms known.
describe("bar layout table: a spell's pages follow its spec", function()
  local checked = 0
  for _, spec in ipairs(SPECS) do
    local cls = __roles.classes[spec.class]
    for role, g in pairs(cls.roles) do
      for _, e in ipairs(g.spells or {}) do
        if type(e) == "table" and e.specPages then
          checked = checked + 1
          local want = e.specPages[spec.spec] or e.pages or cls.defaultPages
          local r = (e.spec and e.spec[spec.spec]) or role
          it(string.format("%s %s: %s on %s", spec.class, spec.spec, e.name, table.concat(want, ", ")), function()
            local forms = {}
            for _, p in ipairs(cls.pages) do for _, id in ipairs(p.spells or {}) do forms[id] = true end end
            local result = Layout.Propose({ roles = __roles, class = spec.class, spec = spec.spec, actions = {}, known = { e.name },
              knownId = function(id) return forms[id] == true end, macros = {}, plan = {} })
            for _, p in ipairs(result.pages) do
              local slot = (p.page - 1) * 12 + (Layout.KEYS[r] or 0)
              local on = Layout.KEYS[r] ~= nil and at(result, slot) == e.name
              expect(p.key .. (on and " has it" or " lacks it")).to_equal(p.key .. (onPage(want, p.key) and Layout.KEYS[r] and " has it" or " lacks it"))
            end
          end)
        end
      end
    end
  end

  it("finds the specPages entries it checks", function() expect(checked > 0).to_equal(true) end)
end)

-- Every class and spec: with half of its role spells known, every spell the proposal places is one the character knows.
describe("bar layout table: only known spells are placed", function()
  for _, spec in ipairs(SPECS) do
    it(string.format("%s %s", spec.class, spec.spec), function()
      local input = tableInput(spec, true)
      local keep, known = {}, {}
      for i, name in ipairs(input.known) do
        if i % 2 == 0 or not roleOf(spec.class, spec.spec, name) then keep[#keep + 1], known[name] = name, true end
      end
      input.known = keep
      local result = Layout.Propose(input)
      local placed = 0
      for _, c in ipairs(result.changes) do
        if c.to and c.to.kind == "spell" then
          placed = placed + 1
          expect(c.to.name .. (known[c.to.name] and " known" or " not known")).to_equal(c.to.name .. " known")
        end
      end
      expect(placed > 0).to_equal(true)
    end)
  end
end)

-- The keys 1 to 5 each mage, priest and warlock spec gets once its spells are known, as the Forever research lists
-- them (.work/research/forever-bar-roles-mage-priest-warlock, "Expected keys"): each spec knows its class's spells
-- but the other trees' talents named here. "-" is an empty key.
local EXPECTED_KEYS = {
  { "MAGE", "Frost", { "Pyroblast", "Arcane Wrath", "Blast Wave" }, "Frostbolt,Ice Lance,Frostfire Bolt,Cone of Cold,Frost Nova" },
  { "MAGE", "Fire", { "Ice Lance", "Arcane Wrath" }, "Scorch,Fire Blast,Pyroblast,Blast Wave,Frost Nova" },
  { "MAGE", "Arcane", { "Ice Lance", "Pyroblast", "Blast Wave" }, "Arcane Blast,Fire Blast,Arcane Wrath,Arcane Explosion,Frost Nova" },
  { "PRIEST", "Shadow", { "Penance", "Holy Nova" }, "Mind Flay,Mind Blast,Shadow Word: Pain,-,Psychic Scream" },
  { "PRIEST", "Discipline", { "Holy Nova" }, "Smite,Penance,Holy Fire,-,Psychic Scream" },
  { "PRIEST", "Holy", { "Penance" }, "Smite,Mind Blast,Holy Fire,Holy Nova,Psychic Scream" },
  { "WARLOCK", "Affliction", { "Shadowburn" }, "Shadow Bolt,Wrack,Corruption,Rain of Fire,Fear" },
  { "WARLOCK", "Demonology", { "Shadowburn" }, "Shadow Bolt,Soul Fire,Immolate,Rain of Fire,Fear" },
  { "WARLOCK", "Destruction", {}, "Shadow Bolt,Shadowburn,Immolate,Rain of Fire,Fear" },
}

describe("bar layout: the Forever keys of each mage, priest and warlock spec", function()
  for _, c in ipairs(EXPECTED_KEYS) do
    it(c[1] .. " " .. c[2] .. ": " .. c[4], function()
      local lacks, known = {}, {}
      for _, n in ipairs(c[3]) do lacks[n] = true end
      for role, g in pairs(__roles.classes[c[1]].roles) do
        if role ~= "skip" then
          for _, e in ipairs(g.spells) do
            local n = type(e) == "string" and e or e.name
            if not lacks[n] then known[#known + 1] = n end
          end
        end
      end
      local result = Layout.Propose({ roles = __roles, class = c[1], spec = c[2], actions = {}, known = known,
        knownId = function() return false end, macros = {}, plan = {} })
      local keys = {}
      for k = 1, 5 do keys[k] = at(result, k) or "-" end
      expect(table.concat(keys, ",")).to_equal(c[4])
    end)
  end
end)

local function playPlanOf(spec)
  local own = __shared.classes[spec.class] or {}
  local macros = {}
  for _, list in ipairs({ spec.macros or {}, __shared.macros, own.macros or {} }) do
    for _, m in ipairs(list) do macros[#macros + 1] = m end
  end
  return { macros = macros, buffs = spec.buffs or own.buffs }
end
local PROFILES = {}
for _, m in ipairs(__roles.modes.list) do if m.select == "profile" then PROFILES[#PROFILES + 1] = m.key end end
local ForMode = ns.Plan.ForMode
local function names(plan, mode)
  for _, m in ipairs(plan.macros or {}) do if m.modes and m.modes[mode] then return true end end
  for _, b in ipairs(plan.buffs or {}) do
    for _, k in ipairs(b.modes or {}) do if k == mode then return true end end
  end
  return false
end

local function digest(plan)
  local parts = {}
  for _, m in ipairs(plan.macros or {}) do
    parts[#parts + 1] = m.name .. "|" .. table.concat(m.pages or {}, "/") .. "|" .. tostring(m.bar) .. "|" .. m.body
  end
  for _, b in ipairs(plan.buffs or {}) do parts[#parts + 1] = "buff " .. tostring(b.spells[1]) end
  return table.concat(parts, "\n")
end

describe("play modes: every class, spec and profile", function()
  local fellBack, varied = 0, 0
  for _, spec in ipairs(SPECS) do
    local plan = playPlanOf(spec)
    for _, mode in ipairs(PROFILES) do
      it(string.format("%s %s, %s: %s", spec.class, spec.spec, mode, names(plan, mode) and "its rows apply" or "no row names it, so it plays as the default"), function()
        local same = digest(ForMode(plan, mode)) == digest(ForMode(plan, nil))
        expect(same).to_equal(not names(plan, mode))
      end)
      if names(plan, mode) then varied = varied + 1 else fellBack = fellBack + 1 end
    end
  end

  it("finds both: profiles with rows and profiles that fall back", function()
    expect(varied > 0 and fellBack > 0).to_equal(true)
  end)

  it("offers a class only profiles one of its specs has rows for", function()
    for class, c in pairs(__roles.classes) do
      for _, mode in ipairs(c.profiles or {}) do
        local named = false
        for _, spec in ipairs(SPECS) do if spec.class == class and names(playPlanOf(spec), mode) then named = true end end
        expect(class .. " " .. mode .. (named and " has rows" or " has none")).to_equal(class .. " " .. mode .. " has rows")
      end
    end
  end)

  it("lists the druid's Tank and Healer, the paladin's Tank, and none for a warrior", function()
    expect(Layout.Profiles(__roles, "DRUID")).to_equal({ { key = "tank", label = "Tank" }, { key = "healer", label = "Healer" } })
    expect(Layout.Profiles(__roles, "PALADIN")).to_equal({ { key = "tank", label = "Tank" } })
    expect(Layout.Profiles(__roles, "WARRIOR")).to_equal({})
  end)
end)

do
  local CS = ns.Facade.CombatSetup

  local function planOf(spec)
    local own = __shared.classes[spec.class] or {}
    local macros = {}
    for _, list in ipairs({ spec.macros or {}, __shared.macros, own.macros or {} }) do
      for _, m in ipairs(list) do if forSpec(m, spec.spec) then macros[#macros + 1] = m end end
    end
    return { macros = macros, buffs = spec.buffs or own.buffs }
  end

  local function find(list, name)
    for _, m in ipairs(list or {}) do if m.name == name then return m end end
  end

  local BY_NAME = { ["DRUID Feral (Damage)"] = __class_druid_feral, ["HUNTER Beast Mastery"] = __class_hunter_beast_mastery,
    ["PALADIN Retribution"] = __class_paladin_retribution, ["PRIEST Shadow"] = __class_priest_shadow,
    ["WARRIOR Arms"] = __class_warrior_arms, ["ROGUE Combat"] = __class_rogue_combat }
  local function specNamed(class, name) return BY_NAME[class .. " " .. name] end

  local NAMES = { [768] = "Cat Form", [5487] = "Bear Form", [9634] = "Dire Bear Form", [779] = "Swipe", [6807] = "Maul",
    [1328617] = "Lacerate", [6785] = "Ravage", [5221] = "Shred", [1082] = "Claw", [1079] = "Rip",
    [1328618] = "Ferocious Bite", [407995] = "Primal Bite", [99] = "Demoralizing Roar", [5211] = "Bash", [75] = "Auto Shot" }
  local function druidEnv(ids, forms)
    local known = {}
    for _, id in ipairs(ids) do known[id] = true end
    return { level = 40, known = function(id) return known[id] == true end, spellName = function(id) return NAMES[id] end,
      formIndex = function(id) return forms[id] end }
  end
  local FERAL = specNamed("DRUID", "Feral (Damage)")
  local function body(mode, name, env)
    return (CS.Resolve(find(ForMode(planOf(FERAL), mode).macros, name).body, env))
  end
  local CAT_LINE = "[noform:3] Cat Form; [stealth] Shred; [group,nomod:alt][nogroup,mod:alt] Shred; Claw"

  describe("play modes: the druid's caster, Cat Form, Prowl and Bear Form branches", function()
    local base = { 768, 5487, 779, 6807, 5221, 1082, 1079, 99 }

    it("casts Swipe with Alt and Maul in Bear Form before Lacerate, shifts to Cat Form from caster, Shred in a group and Claw solo", function()
      expect(body(nil, "TAUR_Attack", druidEnv(base, { [5487] = 1, [768] = 3 }))).to_equal(
        "#showtooltip\n/cancelform [mod:ctrl]\n/startattack\n/cast [mod:ctrl]; [form:1,mod:alt] Swipe; [form:1] Maul; " .. CAT_LINE)
    end)

    it("follows Dire Bear Form at the bear index and casts Lacerate once known, Ravage from Prowl once known", function()
      local ids = { 768, 9634, 779, 6807, 1328617, 6785, 5221, 1082, 1079, 99 }
      expect(body(nil, "TAUR_Attack", druidEnv(ids, { [9634] = 1, [768] = 3 }))).to_equal(
        "#showtooltip\n/cancelform [mod:ctrl]\n/startattack\n/cast [mod:ctrl]; [form:1,mod:alt] Swipe; [form:1] Lacerate; "
          .. "[noform:3] Cat Form; [stealth] Ravage; [group,nomod:alt][nogroup,mod:alt] Shred; Claw")
    end)

    it("leaves the Bear Form branches out for a druid without a bear form, keeping the Ctrl branch that leaves Cat Form", function()
      expect(body(nil, "TAUR_Attack", druidEnv({ 768, 5221, 1082, 1079 }, { [768] = 3 }))).to_equal(
        "#showtooltip\n/cancelform [mod:ctrl]\n/startattack\n/cast [mod:ctrl]; " .. CAT_LINE)
    end)

    it("shifts to Dire Bear Form instead of Cat Form from caster in the Tank profile", function()
      expect(body("tank", "TAUR_Attack", druidEnv({ 768, 9634, 779, 6807, 5221, 1082 }, { [9634] = 1, [768] = 3 }))).to_equal(
        "#showtooltip\n/cancelform [mod:ctrl]\n/startattack\n/cast [mod:ctrl]; [form:1,mod:alt] Swipe; [form:1] Maul; "
          .. "[noform:3] Dire Bear Form; [stealth] Shred; [group,nomod:alt][nogroup,mod:alt] Shred; Claw")
    end)

    it("finishes with Primal Bite in Bear Form, Demoralizing Roar before it; Rip in a group and Ferocious Bite solo", function()
      expect(body(nil, "TAUR_Finisher", druidEnv(base, { [5487] = 1, [768] = 3 }))).to_equal(
        "#showtooltip\n/startattack\n/cast [form:1] Demoralizing Roar; [group,nomod:alt][nogroup,mod:alt] Rip; Rip")
      local later = { 768, 5487, 407995, 99, 1079, 1328618 }
      expect(body(nil, "TAUR_Finisher", druidEnv(later, { [5487] = 1, [768] = 3 }))).to_equal(
        "#showtooltip\n/startattack\n/cast [form:1] Primal Bite; [group,nomod:alt][nogroup,mod:alt] Rip; Ferocious Bite")
    end)

    it("fits every body in 255 characters with every spell and both bear forms known, in every profile", function()
      local all = {}
      for id in pairs(NAMES) do all[#all + 1] = id end
      local env = druidEnv(all, { [5487] = 1, [9634] = 4, [768] = 3 })
      for _, mode in ipairs({ false, "tank", "healer" }) do
        for _, m in ipairs(ForMode(planOf(FERAL), mode or nil).macros) do
          local text = CS.Resolve(m.body, env)
          if text and string.find(m.body, "{form:", 1, true) then
            expect(m.name .. " " .. tostring(mode) .. " " .. (#text <= 255 and "fits" or ("is " .. #text))).to_equal(m.name .. " " .. tostring(mode) .. " fits")
          end
        end
      end
    end)

    it("puts the attack and finisher macros on the caster, Cat Form, Prowl and Bear Form pages, Bash's macro on Bear Form only", function()
      local known = function(id) return id == 768 or id == 5215 or id == 9634 end
      local slots = Layout.MacroSlots(__roles, "DRUID", ForMode(planOf(FERAL), nil).macros, known)
      expect(slots.TAUR_Attack).to_equal({ 1, 73, 85, 97 })
      expect(slots.TAUR_Finisher).to_equal({ 2, 74, 86, 98 })
      expect(slots.TAUR_Interrupt).to_equal({ 101 })
    end)

    it("frees the main bar in the Healer profile: Wrath takes key 1, the macros keep the form pages", function()
      local plan = ForMode(planOf(FERAL), "healer").macros
      local known = function(id) return id == 768 or id == 5487 end
      local slots = Layout.MacroSlots(__roles, "DRUID", plan, known)
      expect(slots.TAUR_Attack).to_equal({ 73, 97 })
      local macros = {}
      for _, m in ipairs(plan) do macros[m.name] = true end
      local env = druidEnv({ 768, 5487, 1082, 6807 }, { [5487] = 1, [768] = 3 })
      local casts, order, castNames = Layout.Casts(plan, env)
      local result = Layout.Propose({ roles = __roles, class = "DRUID", spec = "Restoration", mode = "healer", actions = {},
        known = { "Wrath", "Cat Form", "Bear Form", "Claw", "Maul" }, knownId = known, macros = macros, plan = plan,
        casts = casts, castOrder = order, castNames = castNames, bound = {} })
      expect(result.proposed[1].name).to_equal("Wrath")
      expect(result.proposed[73].name).to_equal("TAUR_Attack")
      expect(string.find(Layout.PreviewText(result, "Restoration"), "Play profile: Healer.", 1, true) ~= nil).to_equal(true)
    end)
  end)

  describe("play modes: each class's own switches", function()
    it("keeps the warrior's stance interrupt and the rogue's Stealth macro the same in every profile", function()
      for _, pair in ipairs({ { "WARRIOR", "Arms", "TAUR_Interrupt" }, { "ROGUE", "Combat", "TAUR_Stealth" } }) do
        local plan = planOf(specNamed(pair[1], pair[2]))
        for _, mode in ipairs(PROFILES) do
          expect(find(ForMode(plan, mode).macros, pair[3]).body).to_equal(find(plan.macros, pair[3]).body)
        end
      end
    end)

    it("lays a warrior's stance pages out the same in the Tank profile as with none", function()
      local known = { "Battle Stance", "Defensive Stance", "Heroic Strike", "Charge", "Rend", "Thunder Clap", "Hamstring", "Taunt" }
      local function propose(mode)
        return Layout.SlotMap(Layout.Propose({ roles = __roles, class = "WARRIOR", spec = "Protection", mode = mode, actions = {},
          known = known, knownId = function(id) return id == 2457 or id == 71 end, macros = {}, plan = {}, casts = {} }))
      end
      expect(propose("tank")).to_equal(propose(nil))
      expect(propose(nil) ~= "").to_equal(true)
    end)

    it("turns the hunter pet's Growl off in a group and on solo", function()
      local m = find(planOf(specNamed("HUNTER", "Beast Mastery")).macros, "TAUR_Builder")
      local text = CS.Resolve(m.body, druidEnv({ 75 }, {}))
      expect(string.find(text, "/petautocastoff [group] Growl\n/petautocaston [nogroup] Growl", 1, true) ~= nil).to_equal(true)
    end)

    local GROUP_SPELLS = { [1966] = "Feint", [8017] = "Rockbiter Weapon", [8024] = "Flametongue Weapon", [8232] = "Windfury Weapon" }
    local function groupEnv(ids)
      local known = {}
      for _, id in ipairs(ids) do known[id] = true end
      return { level = 60, known = function(id) return known[id] == true end, spellName = function(id) return GROUP_SPELLS[id] end }
    end
    local function eachSpec(class, check)
      local count = 0
      for _, spec in ipairs(SPECS) do
        if spec.class == class then
          count = count + 1
          check(planOf(spec), spec.spec)
        end
      end
      expect(count > 0 and "specs" or ("no " .. class .. " spec")).to_equal("specs")
    end

    it("turns the Voidwalker's Torment autocast off in a group and on solo for every warlock spec", function()
      eachSpec("WARLOCK", function(plan, spec)
        local m = find(plan.macros, "TAUR_PetAttack")
        local text = m and CS.Resolve(m.body, groupEnv({}))
        expect(spec .. ": " .. tostring(text and string.find(text, "/petautocastoff [group] Torment\n/petautocaston [nogroup] Torment", 1, true) ~= nil))
          .to_equal(spec .. ": true")
      end)
    end)

    it("casts Feint in a group and nothing solo, for every rogue spec", function()
      eachSpec("ROGUE", function(plan, spec)
        local m = find(plan.macros, "TAUR_Feint")
        expect(spec .. ": " .. tostring(m and CS.Resolve(m.body, groupEnv({ 1966 })))).to_equal(spec .. ": #showtooltip Feint\n/cast [group] Feint")
      end)
    end)

    it("keeps Rockbiter Weapon out of a group once Flametongue Weapon is known, and takes Windfury Weapon in both from 30", function()
      eachSpec("SHAMAN", function(plan, spec)
        local body = find(plan.macros, "TAUR_Imbue").body
        expect(spec .. ": " .. CS.Resolve(body, groupEnv({ 8017 }))).to_equal(spec .. ": #showtooltip\n/cast [group] Rockbiter Weapon; Rockbiter Weapon")
        expect(spec .. ": " .. CS.Resolve(body, groupEnv({ 8017, 8024 }))).to_equal(spec .. ": #showtooltip\n/cast [group] Flametongue Weapon; Rockbiter Weapon")
        expect(spec .. ": " .. CS.Resolve(body, groupEnv({ 8017, 8024, 8232 }))).to_equal(spec .. ": #showtooltip\n/cast [group] Windfury Weapon; Windfury Weapon")
      end)
    end)

    it("keeps Righteous Fury up in the Tank profile only", function()
      local plan = planOf(specNamed("PALADIN", "Retribution"))
      local spells = { [19740] = "Blessing of Might", [465] = "Devotion Aura", [25780] = "Righteous Fury" }
      local env = { known = function(id) return spells[id] ~= nil end, spellName = function(id) return spells[id] or ("spell " .. id) end,
        units = function() return { "player" } end,
        hasAura = function(_, list)
          for _, n in ipairs(list) do if n == "Blessing of Might" or n == "Devotion Aura" then return true end end
          return false
        end }
      expect((CS.NextBuff(ForMode(plan, "tank").buffs, env))).to_equal("[@player] Righteous Fury")
      local line, why = CS.NextBuff(ForMode(plan, nil).buffs, env)
      expect({ line, why }).to_equal({ nil, "buffed" })
    end)

    it("tells a druid how to leave a form, and a priest nothing: TAUR_Heal keeps Shadowform", function()
      local druid = ForMode(planOf(FERAL), nil).macros
      local all = {}
      for _, m in ipairs(druid) do all[m.name] = true end
      expect(Layout.LeaveFormLine(druid, all, { TAUR_Heal = "Side mouse button 4" })).to_equal("Leave a form: Ctrl with key 1 "
        .. "(TAUR_Attack), or Side mouse button 4 (TAUR_Heal, which then casts). Clicking the lit form button is not checked in game yet.")
      local priest = planOf(specNamed("PRIEST", "Shadow")).macros
      local heal = find(priest, "TAUR_Heal")
      expect(string.find(heal.body, "/cancelform", 1, true)).to_equal(nil)
      local mine = {}
      for _, m in ipairs(priest) do mine[m.name] = true end
      expect(Layout.LeaveFormLine(priest, mine, { TAUR_Heal = "Side mouse button 4" })).to_equal(nil)
    end)
  end)

  describe("play modes: a branch the character lacks is left out of its command", function()
    local env = { known = function(id) return id == 1 or id == 2 end, spellName = function(id) return "S" .. id end,
      formIndex = function(id) return ({ [10] = 1, [11] = 4 })[id] end }

    it("joins every listed form index the character has with /", function()
      expect(CS.Resolve("/cast [form:{form:10|11}] {1}", env)).to_equal("/cast [form:1/4] S1")
      expect(CS.Resolve("/cast [form:{form:12|11}] {1}", env)).to_equal("/cast [form:4] S1")
    end)

    it("drops only the clause whose optional token resolves to nothing, keeping the rest of the line", function()
      expect(CS.Resolve("/cast [mod:ctrl]; [form:{?form:12}] {1}; [mod:alt] {?3}; {2}", env)).to_equal("/cast [mod:ctrl]; S2")
      expect(CS.Resolve("/cast [form:{?form:10}] {1}; {2}", env)).to_equal("/cast [form:1] S1; S2")
    end)

    it("drops a single-clause line as before, and a line left with no clause", function()
      expect(CS.Resolve("#showtooltip\n/cast {?3}\n/cast {1}", env)).to_equal("#showtooltip\n/cast S1")
      expect(CS.Resolve("#showtooltip\n/cast [mod:alt] {?3}; {?4}\n/cast {1}", env)).to_equal("#showtooltip\n/cast S1")
    end)
  end)

end

local function specFor(class, name)
  for _, s in ipairs(SPECS) do if s.class == class and s.spec == name then return s end end
end

local HEARTH = { id = 6948, name = "Hearthstone", minLevel = 0 }
local LINEN = { id = 1251, name = "Linen Bandage", minLevel = 0 }
local KODO = { id = 71, name = "Gray Kodo", faction = "Horde", usable = true }
local HORSE = { id = 6, name = "Brown Horse", faction = "Alliance", usable = true }

local function itemInput(class, name, bags, extra)
  local input = tableInput(specFor(class, name), true)
  input.fillItems, input.level, input.faction, input.bags, input.mounts = true, 30, "Horde", bags, {}
  for _, m in ipairs({ "TAUR_Panic", "TAUR_Bandage", "TAUR_EatDrink", "TAUR_Camp", "TAUR_Fish" }) do input.macros[m] = nil end
  for k, v in pairs(extra or {}) do input[k] = v end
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
      if input.actions[slot] then expect(Layout.Same(result.proposed[slot] or input.actions[slot], input.actions[slot])).to_equal(true) end
    end
    expect(promises(input, result)).to_equal("ok")
    expect(contains(Layout.PreviewText(result, "Arms"), "  Bar 4 button 2: empty -> Hearthstone (item)")).to_equal(true)
  end)

  it("places no mount the character does not know, nor one of the other faction", function()
    expect(sideItems(Layout.Propose(itemInput("WARRIOR", "Arms", {})))).to_equal("")
    expect(sideItems(Layout.Propose(itemInput("WARRIOR", "Arms", {}, { mounts = { HORSE } })))).to_equal("")
    expect(sideItems(Layout.Propose(itemInput("WARRIOR", "Arms", {}, { mounts = { { id = 9, name = "Hidden", usable = false } } })))).to_equal("")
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
    local bags = { { id = 13446, name = "Major Healing Potion", minLevel = 45 }, { id = 858, name = "Lesser Healing Potion", minLevel = 3 },
      { id = 929, name = "Healing Potion", minLevel = 12 } }
    expect(sideItems(Layout.Propose(itemInput("MAGE", "Frost", bags)))).to_equal("49=Healing Potion")
  end)

  it("names the item that finds no empty slot on its bars", function()
    local input = itemInput("ROGUE", "Combat", { HEARTH }, { mounts = { KODO } })
    for slot = 25, 35 do input.actions[slot] = { kind = "macro", name = "M" .. slot } end
    for slot = 61, 72 do input.actions[slot] = { kind = "macro", name = "N" .. slot } end
    local result = Layout.Propose(input)
    expect(sideItems(result)).to_equal("36=Hearthstone")
    expect(has(listed(result), function(l) return l == "Gray Kodo: no empty slot on Bar 4 (right) or Bar 2 (bottom left)" end)).to_equal(true)
    expect(contains(Layout.PreviewText(result, "Combat"), "Not placed: Gray Kodo (no empty slot on Bar 4 (right) or Bar 2 (bottom left))")).to_equal(true)
  end)

  it("takes Bar 2 from its last button once the group's own bar is full", function()
    local input = itemInput("PRIEST", "Shadow", { LINEN })
    for slot = 49, 60 do input.actions[slot] = { kind = "macro", name = "M" .. slot } end
    expect(sideItems(Layout.Propose(input))).to_equal("72=Linen Bandage")
  end)

  it("places nothing already on a bar: the Hearthstone on the main bar, a mount, a weaker potion of the same list", function()
    local input = itemInput("MAGE", "Frost", { HEARTH, { id = 929, name = "Healing Potion", minLevel = 12 } }, { mounts = { KODO } })
    input.actions[9] = { kind = "item", id = 6948, name = "Hearthstone" }
    input.actions[40] = { kind = "summonmount", id = 14, name = "Black Wolf" }
    input.actions[50] = { kind = "item", id = 858, name = "Lesser Healing Potion" }
    local result = Layout.Propose(input)
    expect(sideItems(result)).to_equal("")
    expect(has(result.changes, function(c) return c.slot >= 25 and c.slot <= 72 end)).to_equal(false)
  end)

  it("leaves a potion to TAUR_Panic and a bandage to TAUR_Bandage when they exist, and says so", function()
    local input = itemInput("DRUID", "Feral (Damage)", { LINEN, { id = 929, name = "Healing Potion", minLevel = 12 } })
    input.macros.TAUR_Panic, input.macros.TAUR_Bandage = true, true
    local result = Layout.Propose(input)
    expect(sideItems(result)).to_equal("")
    expect(contains(Layout.PreviewText(result, "Feral"), "Left to the TAUR macro that uses it: Healing Potion (TAUR_Panic), Linen Bandage (TAUR_Bandage)")).to_equal(true)
  end)

  it("places the highest-level food and drink, a Refreshment once for both, and each engineering device", function()
    local foods = { { id = 4540, name = "Tough Hunk of Bread", minLevel = 1, spell = "Food" },
      { id = 4541, name = "Freshly Baked Bread", minLevel = 15, spell = "Food" }, { id = 1179, name = "Ice Cold Milk", minLevel = 15, spell = "Drink" },
      { id = 4384, name = "Explosive Sheep", minLevel = 0 }, { id = 18232, name = "Field Repair Bot 74A", minLevel = 0 } }
    expect(sideItems(Layout.Propose(itemInput("WARRIOR", "Arms", foods)))).to_equal(
      "37=Field Repair Bot 74A,38=Explosive Sheep,49=Freshly Baked Bread,50=Ice Cold Milk")
    local refresh = { { id = 900001, name = "Conjured Refreshment", minLevel = 5, spell = "Refreshment" } }
    expect(sideItems(Layout.Propose(itemInput("WARRIOR", "Arms", refresh)))).to_equal("49=Conjured Refreshment")
  end)

  it("puts the Hearthstone and a bandage on the same buttons for every class, applies, undoes and keeps on a second preview", function()
    for _, c in ipairs({ { "DRUID", "Feral (Damage)" }, { "WARRIOR", "Arms" }, { "MAGE", "Frost" }, { "ROGUE", "Combat" }, { "PRIEST", "Shadow" } }) do
      local input = itemInput(c[1], c[2], { HEARTH, LINEN })
      local result = Layout.Propose(input)
      expect(c[1] .. ": " .. sideItems(result)).to_equal(c[1] .. ": 25=Hearthstone,49=Linen Bandage")
      expect(c[1] .. ": " .. tableVerdict(input, result)).to_equal(c[1] .. ": ok")
    end
  end)

  it("proposes no item with fillItems off", function()
    local input = itemInput("WARRIOR", "Arms", { HEARTH, LINEN }, { mounts = { KODO } })
    input.fillItems = false
    expect(sideItems(Layout.Propose(input))).to_equal("")
  end)
end)
