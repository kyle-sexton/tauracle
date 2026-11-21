-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Features/CombatSetup/Service.lua
-- loads: addon/Tauracle/Features/BarLayout/Service.lua
-- json: data/research/bar-roles.json __roles
-- json: data/research/druid-feral.json __feral
-- json: data/research/shared-macros.json __shared

-- The druid's plan macros as tools/plan.mjs builds them: the spec's, then the shared ones and the druid's.
for _, list in ipairs({ __shared.macros, __shared.classes.DRUID.macros }) do
  for _, m in ipairs(list) do __feral.macros[#__feral.macros + 1] = m end
end

local ns = __addon_ns
local Layout = ns.Facade.BarLayout

-- The owner's bars, as the `bars` journal entry of 2026-11-21 has them (slot=kind:name).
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
  [5215] = "Prowl", [5487] = "Bear Form", [2457] = "Battle Stance", [71] = "Defensive Stance", [1822] = "Rake" }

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
  for name in pairs(seen) do known[#known + 1] = name end
  table.sort(known)
  local macros = { TAUR_Attack = true, TAUR_Finisher = true, TAUR_Buff = true, TAUR_EatDrink = true, TAUR_Target = true,
    TAUR_Panic = true }
  knownIds[20549] = true
  local env = { known = function(id) return knownIds[id] == true end, spellName = function(id) return NAMES[id] end }
  local casts, order = Layout.Casts(__feral.macros, env)
  return { roles = __roles, class = "DRUID", spec = "Feral Combat", actions = actions, known = known,
    knownId = env.known, bags = { { id = 6948, name = "Hearthstone" } }, macros = macros, plan = __feral.macros,
    casts = casts, castOrder = order, bound = { TAUR_Panic = "Side mouse button 5", TAUR_Heal = "Side mouse button 4" } }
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

-- Keys 1 to 5 of each form or stance page laid out hold nothing, a TAUR macro, or a spell of that key's role.
local KEY_ROLE = { "attack", "finisher", "opener", "area", "control" }
local function rolesKept(result)
  for _, p in ipairs(result.pages) do
    if p.spells then
      for k = 1, 5 do
        local a = result.proposed[(p.page - 1) * 12 + k]
        if a and not (a.kind == "macro" and string.sub(a.name, 1, 5) == "TAUR_") and a.role ~= KEY_ROLE[k] then
          return p.label .. " " .. k .. " holds " .. tostring(a.name)
        end
      end
    end
  end
  return "kept"
end

describe("bar layout: the owner's druid bars", function()
  local input = druid(parse(OWNER))
  local result = Layout.Propose(input)

  it("lays out the caster page by key role, the macros on their plan keys", function()
    expect(at(result, 1)).to_equal("TAUR_Attack")
    expect(at(result, 2)).to_equal("TAUR_Finisher")
    expect(at(result, 3)).to_equal("Moonfire")
    expect(at(result, 4)).to_equal("Faerie Fire")
    expect(at(result, 5)).to_equal("Entangling Roots")
    expect(at(result, 7)).to_equal("Nature's Grasp")
    expect(at(result, 8)).to_equal(nil)
    expect(at(result, 11)).to_equal("TAUR_Buff")
    expect(at(result, 12)).to_equal("TAUR_EatDrink")
  end)

  it("gives the Cat Form and Prowl pages the macros on keys 1 and 2, keys 3 to 5 their role only, and keys 11 and 12", function()
    expect(at(result, 73)).to_equal("TAUR_Attack")
    expect(at(result, 74)).to_equal("TAUR_Finisher")
    for _, slot in ipairs({ 75, 76, 77, 87, 88, 89 }) do expect(at(result, slot)).to_equal(nil) end
    expect(at(result, 83)).to_equal("TAUR_Buff")
    expect(at(result, 84)).to_equal("TAUR_EatDrink")
    expect(at(result, 85)).to_equal("TAUR_Attack")
    expect(at(result, 86)).to_equal("TAUR_Finisher")
    expect(at(result, 95)).to_equal("TAUR_Buff")
    expect(at(result, 96)).to_equal("TAUR_EatDrink")
  end)

  it("puts the spells the page's macros cast on keys 6 to 10 in the order the macros list them, then Prowl", function()
    expect(at(result, 78)).to_equal("Shred")
    expect(at(result, 79)).to_equal("Claw")
    expect(at(result, 80)).to_equal("Rip")
    expect(at(result, 81)).to_equal("Prowl")
    expect(at(result, 82)).to_equal(nil)
    expect(at(result, 90)).to_equal("Shred")
    expect(at(result, 91)).to_equal("Claw")
    expect(at(result, 92)).to_equal("Rip")
    expect(at(result, 93)).to_equal("Prowl")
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
    expect(at(r, 80)).to_equal("Prowl")
    local later = Layout.Propose(druid(applied(first, r).actions, { [5221] = true }))
    local slots = {}
    for i, c in ipairs(later.changes) do slots[i] = c.slot end
    expect(slots).to_equal({ 81, 93 })
    expect(at(later, 81)).to_equal("Shred")
  end)

  it("lists for each macro the spells it casts and where their own buttons are", function()
    local text = Layout.PreviewText(result, "Feral Combat")
    expect(string.find(text, "Rip (Cat Form bar 8, Prowl bar 8)", 1, true) ~= nil).to_equal(true)
    expect(string.find(text, "TAUR_Finisher casts: Attack (Bar 3 button 4), Rip (Cat Form bar 8, Prowl bar 8)", 1, true) ~= nil).to_equal(true)
    expect(string.find(text, "Healing Touch: also on Side mouse button 4 inside TAUR_Heal.", 1, true) ~= nil).to_equal(true)
    -- TAUR_Panic casts no spell (War Stomp is cast by hand): only potions.
    expect(string.find(text, "inside TAUR_Panic", 1, true)).to_equal(nil)
  end)

  it("keeps keys 1 to 5 of every form page for their role", function()
    expect(rolesKept(result)).to_equal("kept")
  end)

  it("keeps the cat macros off the Bear Form page: Maul takes key 1 from Attack, and a bear spell with no key of its role left takes one of 6 to 10", function()
    for slot = 97, 108 do
      local a = result.proposed[slot]
      expect(a ~= nil and (a.name == "TAUR_Attack" or a.name == "TAUR_Finisher")).to_equal(false)
    end
    local page = {}
    for slot = 97, 108 do page[#page + 1] = at(result, slot) or "-" end
    expect(table.concat(page, ",")).to_equal("Maul,-,-,Swipe,Bash,Enrage,Growl,Demoralizing Roar,-,-,TAUR_Buff,TAUR_EatDrink")
    expect(has({ 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60 }, function(s) return at(result, s) == "Attack" end)).to_equal(true)
  end)

  it("puts heals, crowd control, buffs and TAUR_Target and TAUR_Panic on the bottom-left bar", function()
    expect(at(result, 61)).to_equal("Thorns")
    expect(at(result, 62)).to_equal("Mark of the Wild")
    expect(at(result, 67)).to_equal("Hibernate")
    expect(at(result, 68)).to_equal("Soothe Animal")
    for _, name in ipairs({ "Healing Touch", "Rejuvenation", "Regrowth", "TAUR_Target", "TAUR_Panic" }) do
      expect(has({ 61, 62, 63, 64, 65, 66, 67, 68, 69, 70, 71, 72 }, function(s) return at(result, s) == name end)).to_equal(true)
    end
    expect(at(result, 72)).to_equal("TAUR_Panic")
    expect(at(result, 71)).to_equal("TAUR_Target")
  end)

  it("puts the Hearthstone from the bags, the teleport and the resurrections on the right bar", function()
    expect(at(result, 25)).to_equal("Hearthstone")
    expect(result.proposed[25].kind).to_equal("item")
    expect(at(result, 26)).to_equal("Teleport: Moonglade")
    expect(at(result, 27)).to_equal("Revive")
    expect(at(result, 28)).to_equal("Rebirth")
  end)

  it("puts the professions on the second right bar and keeps the ones already there", function()
    expect(at(result, 45)).to_equal("Find Herbs")
    expect(at(result, 48)).to_equal("Alchemy")
    for _, name in ipairs({ "First Aid", "Cooking", "Fishing", "Bait and Tackle" }) do
      expect(has({ 37, 38, 39, 40, 41, 42, 43, 44 }, function(s) return at(result, s) == name end)).to_equal(true)
    end
  end)

  it("puts the racial, then the caster nukes and Attack with no key of their role free, on the bottom-right bar", function()
    expect(at(result, 49)).to_equal("War Stomp")
    expect(at(result, 50)).to_equal("Wrath")
    expect(at(result, 51)).to_equal("Starfire")
    expect(at(result, 52)).to_equal("Attack")
  end)

  it("leaves what has no role where it is, and the pages it does not lay out untouched", function()
    expect(at(result, 37)).to_equal("First Aid Kit")
    expect(has(result.left, function(l) return l.slot == 37 end)).to_equal(true)
    expect(has(result.left, function(l) return l.slot == 109 and l.untouched end)).to_equal(true)
    expect(has(result.changes, function(c) return c.slot == 109 end)).to_equal(false)
  end)

  it("removes nothing: every action leaving its slot has a button elsewhere", function()
    for _, c in ipairs(result.changes) do
      if c.from then expect(result.placedAt[c.from.name] ~= nil).to_equal(true) end
    end
  end)

  it("proposes no change when run on its own proposal", function()
    local again = Layout.Propose(applied(input, result))
    expect(#again.changes).to_equal(0)
    expect(#again.notPlaced).to_equal(#result.notPlaced)
  end)

  it("writes the whole proposed map for the journal", function()
    local map = Layout.SlotMap(result)
    expect(string.find(map, "1=macro:TAUR_Attack", 1, true) ~= nil).to_equal(true)
    expect(string.find(map, "25=item:Hearthstone", 1, true) ~= nil).to_equal(true)
  end)

  it("labels each change by bar and button in the preview, keeps and leftovers said", function()
    local text = Layout.PreviewText(result, "Feral Combat (11 points)")
    expect(string.find(text, "Feral Combat (11 points)", 1, true) ~= nil).to_equal(true)
    expect(string.find(text, "Main bar 3: Moonfire (keeps)", 1, true) ~= nil).to_equal(true)
    expect(string.find(text, "Main bar 4: Starfire -> Faerie Fire", 1, true) ~= nil).to_equal(true)
    expect(string.find(text, "Left where it is", 1, true) ~= nil).to_equal(true)
  end)
end)

describe("bar layout: an Orc warrior's stances", function()
  local actions = parse("73=spell:Heroic Strike,74=spell:Charge,75=spell:Rend,76=spell:Thunder Clap,77=spell:Hamstring,78=spell:Bloodrage,85=spell:Heroic Strike,86=spell:Taunt,87=spell:Sunder Armor,61=spell:Battle Shout,62=macro:My Macro")
  local known = { "Battle Shout", "Battle Stance", "Blood Fury", "Bloodrage", "Charge", "Defensive Stance", "Hamstring", "Heroic Strike",
    "Rend", "Sunder Armor", "Taunt", "Thunder Clap" }
  local stances = { [2457] = true, [71] = true }
  local input = { roles = __roles, class = "WARRIOR", spec = "Arms", actions = actions, known = known,
    knownId = function(id) return stances[id] == true end, bags = {}, macros = {}, plan = {}, casts = {} }
  local result = Layout.Propose(input)

  it("lays out the Battle and Defensive Stance pages only, the same key the same role on each", function()
    expect(at(result, 73)).to_equal("Heroic Strike")
    expect(at(result, 85)).to_equal("Heroic Strike")
    expect(at(result, 74)).to_equal(nil)
    expect(at(result, 79)).to_equal("Charge")
    expect(at(result, 75)).to_equal("Rend")
    expect(at(result, 87)).to_equal("Rend")
    expect(at(result, 76)).to_equal("Thunder Clap")
    expect(at(result, 88)).to_equal("Sunder Armor")
    expect(at(result, 77)).to_equal("Hamstring")
    expect(at(result, 90)).to_equal("Bloodrage")
    expect(at(result, 91)).to_equal("Taunt")
    expect(at(result, 83)).to_equal("Battle Shout")
    expect(at(result, 95)).to_equal("Battle Shout")
    for slot = 97, 108 do expect(result.proposed[slot]).to_equal(nil) end
    for slot = 1, 12 do expect(result.proposed[slot]).to_equal(nil) end
  end)

  it("keeps keys 1 to 5 of every stance page for their role", function()
    expect(rolesKept(result)).to_equal("kept")
  end)

  it("sends the racial Blood Fury to the bottom-right bar and leaves the player's macro", function()
    expect(at(result, 49)).to_equal("Blood Fury")
    expect(at(result, 62)).to_equal("My Macro")
  end)

  it("proposes no change when run on its own proposal", function()
    expect(#Layout.Propose(applied(input, result)).changes).to_equal(0)
  end)
end)

describe("bar layout: key 1 holds the page's main attack, not Attack", function()
  local function warrior(known, bars)
    local actions = parse(bars)
    local input = { roles = __roles, class = "WARRIOR", spec = "Arms", actions = actions, known = known,
      knownId = function(id) return id == 2457 or id == 71 end, bags = {}, macros = {}, plan = {}, casts = {} }
    return input, Layout.Propose(input)
  end

  it("gives key 1 of each stance page to Heroic Strike and Attack one bottom-right button", function()
    local input, result = warrior({ "Attack", "Battle Stance", "Defensive Stance", "Heroic Strike" },
      "73=spell:Attack,74=spell:Heroic Strike,85=spell:Attack")
    expect(at(result, 73)).to_equal("Heroic Strike")
    expect(at(result, 85)).to_equal("Heroic Strike")
    expect(at(result, 74)).to_equal(nil)
    local count = 0
    for slot = 49, 60 do if at(result, slot) == "Attack" then count = count + 1 end end
    expect(count).to_equal(1)
    expect(rolesKept(result)).to_equal("kept")
    expect(#Layout.Propose(applied(input, result)).changes).to_equal(0)
  end)

  it("leaves Attack on key 1 when the page has no attack of its own", function()
    local _, result = warrior({ "Attack", "Battle Stance", "Defensive Stance" }, "73=spell:Attack,85=spell:Attack")
    expect(at(result, 73)).to_equal("Attack")
    expect(at(result, 85)).to_equal("Attack")
  end)

  it("gives the owner's Bear Form page Maul on key 1 again when run on its own proposal", function()
    local input = druid(parse(OWNER))
    local result = Layout.Propose(input)
    local again = Layout.Propose(applied(input, result))
    expect(#again.changes).to_equal(0)
    expect(at(again, 97)).to_equal("Maul")
  end)
end)

describe("bar layout: a Gnome mage, no forms, by spec", function()
  local actions = parse("1=spell:Frostbolt,2=spell:Fireball,3=spell:Frost Nova,4=spell:Arcane Intellect,5=spell:Frost Armor,6=spell:Polymorph,7=spell:Teleport: Stormwind,8=spell:Fire Blast,9=spell:Arcane Explosion,10=spell:Blink")
  local known = { "Arcane Explosion", "Arcane Intellect", "Blink", "Escape Artist", "Fire Blast", "Fireball", "Frost Armor", "Frost Nova",
    "Frostbolt", "Polymorph", "Teleport: Stormwind" }
  local function run(spec)
    local input = { roles = __roles, class = "MAGE", spec = spec, actions = actions, known = known,
      knownId = function() return false end, bags = {}, macros = {}, plan = {}, casts = {} }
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

  it("puts the finisher, area, control, situational and buff on their keys, the rest on the side bars", function()
    local r = run("Frost")
    expect(at(r, 2)).to_equal("Fire Blast")
    expect(at(r, 4)).to_equal("Arcane Explosion")
    expect(at(r, 5)).to_equal("Frost Nova")
    expect(at(r, 6)).to_equal("Blink")
    expect(at(r, 11)).to_equal("Arcane Intellect")
    expect(at(r, 25)).to_equal("Teleport: Stormwind")
    expect(at(r, 49)).to_equal("Escape Artist")
    expect(has({ 61, 62 }, function(s) return at(r, s) == "Polymorph" end)).to_equal(true)
    expect(has({ 61, 62 }, function(s) return at(r, s) == "Frost Armor" end)).to_equal(true)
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
    knownId = function() return false end, bags = {}, macros = {}, plan = {}, casts = {} }
  local result = Layout.Propose(input)

  it("lays out the main bar by role and puts both racials on the bottom-right bar", function()
    expect(at(result, 1)).to_equal("Smite")
    expect(at(result, 3)).to_equal("Shadow Word: Pain")
    expect(at(result, 6)).to_equal("Shoot")
    expect(at(result, 11)).to_equal("Power Word: Fortitude")
    expect(at(result, 61)).to_equal("Lesser Heal")
    expect(at(result, 49)).to_equal("Will of the Forsaken")
    expect(at(result, 50)).to_equal("Cannibalize")
  end)

  it("proposes no change when run on its own proposal", function()
    expect(#Layout.Propose(applied(input, result)).changes).to_equal(0)
  end)
end)

describe("bar layout: new spells and ranks", function()
  local actions = { [61] = { kind = "spell", id = 5185, name = "Healing Touch" } }
  local known = { { name = "Healing Touch", id = 5188 }, { name = "Rake", id = 1822 }, { name = "Thorns", id = 467 } }
  local input = { roles = __roles, class = "DRUID", spec = "Feral Combat", actions = actions, known = known,
    knownId = function(id) return id == 768 end, bags = {}, macros = {}, plan = {}, casts = {},
    seen = { ["Healing Touch"] = 5185, Thorns = 467 } }
  local result = Layout.Propose(input)

  it("puts the highest rank known in the lower rank's slot", function()
    expect(result.proposed[61].id).to_equal(5188)
    expect(has(result.changes, function(c) return c.slot == 61 end)).to_equal(true)
    local text = Layout.PreviewText(result, "Feral Combat", function(id) return id == 5188 and "Rank 3" or "Rank 1" end)
    expect(string.find(text, "Healing Touch (Rank 1) -> Healing Touch (Rank 3) (highest rank)", 1, true) ~= nil).to_equal(true)
  end)

  it("gives a newly learned spell the key of its role and lists what is new first", function()
    expect(at(result, 75)).to_equal("Rake")
    expect(#result.new).to_equal(2)
    local text = Layout.PreviewText(result, "Feral Combat")
    local first = string.match(text, "\n([^\n]*)")
    expect(first).to_equal("New since last layout: Healing Touch (new rank), Rake")
  end)
end)

describe("bar layout: no action twice on the side bars", function()
  it("gives a druid with Moonkin Form each buff one bottom-left button, though two pages leave it over", function()
    local input = druid(parse(OWNER))
    local forms = input.knownId
    input.knownId = function(id) return id == 24858 or forms(id) end
    input.known[#input.known + 1] = "Moonfire"
    local result = Layout.Propose(input)
    local seen = {}
    for slot = 25, 72 do
      local a = result.proposed[slot]
      if a then
        local id = Layout.Identity(a)
        expect(seen[id]).to_equal(nil)
        seen[id] = slot
      end
    end
    expect(seen["spell:Thorns"] ~= nil).to_equal(true)
  end)
end)

describe("bar layout: what a macro casts", function()
  it("counts the first known spell of a choice, an optional spell only when known, and /startattack's Attack", function()
    local known = { [1082] = true, [768] = true, [1079] = true }
    local casts = Layout.Casts(__feral.macros, { known = function(id) return known[id] == true end,
      spellName = function(id) return NAMES[id] end })
    expect(casts.TAUR_Attack.Claw).to_equal(true)
    expect(casts.TAUR_Attack.Shred).to_equal(nil)
    expect(casts.TAUR_Attack.Attack).to_equal(true)
    expect(casts.TAUR_Finisher.Rip).to_equal(true)
    expect(casts.TAUR_Finisher["Ferocious Bite"]).to_equal(nil)
    expect(casts.TAUR_Panic["War Stomp"]).to_equal(nil)
  end)
end)

describe("bar layout: the slots its macros take, for combat setup", function()
  it("gives a macro marked forms page 1 and the macro pages, any other its key on every page laid out", function()
    local slots = Layout.MacroSlots(__roles, "DRUID", __feral.macros, druid(parse(OWNER)).knownId)
    expect(slots.TAUR_Attack).to_equal({ 1, 73, 85 })
    expect(slots.TAUR_Buff).to_equal({ 11, 83, 95, 107 })
    expect(slots.TAUR_EatDrink).to_equal({ 12, 84, 96, 108 })
    expect(slots.TAUR_Panic).to_equal(nil)
  end)
end)
