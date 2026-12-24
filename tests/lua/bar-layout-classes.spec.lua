-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Features/CombatSetup/Service.lua
-- loads: addon/Tauracle/Features/BarLayout/Service.lua
-- loads: addon/Tauracle/Features/BarLayout/PreviewText.lua
-- loads: tests/lua/support/BarLayout.lua
-- loads: tests/lua/support/Globals.lua
-- loads: tests/lua/support/BarLayoutTable.lua
-- json: data/research/bar-roles.json __roles
-- json: data/research/druid-feral.json __feral
-- json: data/research/shared-macros.json __shared

local ns = __addon_ns
local Layout, TestBarLayout = ns.Facade.BarLayout, ns.TestBarLayout
local setOf, OWNER, WARRIOR_BARS = TestBarLayout.setOf, TestBarLayout.OWNER, TestBarLayout.WARRIOR_BARS
local MAGE_BARS, parse, druid = TestBarLayout.MAGE_BARS, TestBarLayout.parse, TestBarLayout.druid
local at, applied, has, contains = TestBarLayout.at, TestBarLayout.applied, TestBarLayout.has, TestBarLayout.contains
local changed, shown, bar = TestBarLayout.changed, TestBarLayout.shown, TestBarLayout.bar
local warriorInput, mageInput, check = TestBarLayout.warriorInput, TestBarLayout.mageInput, TestBarLayout.check
local TestBarLayoutTable = ns.TestBarLayoutTable
local roleSpellNames = TestBarLayoutTable.roleSpellNames

describe("bar layout: Turok's bars (druid, level 24) move role spells only", function()
  local input = druid(parse(OWNER), { [1328618] = true })
  input.known[#input.known + 1] = "Remove Curse"
  local result = Layout.Propose(input)
  local text = Layout.PreviewText(result, "Feral Combat (14 points)")

  it(
    "changes nothing on the side bars: Panic, Target, Revive, Rebirth, the teleport, professions and Wrath stay",
    function()
      for slot = 25, 72 do
        expect(changed(result, slot)).to_equal(false)
      end
      for _, line in ipairs({
        "Bar 2 button 11: Rebirth -> TAUR_Target",
        "Bar 2 button 12: Teleport: Moonglade -> TAUR_Panic",
        "Bar 3 button 2: TAUR_Target -> Wrath",
        "Bar 3 button 3: TAUR_Panic -> Starfire",
        "Bar 3 button 1: empty -> War Stomp",
        "Bar 4 button 1: First Aid -> Hearthstone",
        "Bar 4 button 2: Cooking -> Teleport: Moonglade",
        "Bar 4 button 3: Fishing -> Revive",
        "Bar 4 button 4: Bait and Tackle -> Rebirth",
        "Bar 5 button 2: empty -> First Aid",
        "Bar 5 button 3: empty -> Cooking",
        "Bar 5 button 4: empty -> Fishing",
        "Bar 5 button 5: empty -> Bait and Tackle",
        "Bar 2 button 6: Wrath -> Remove Curse",
        "Bar 2 button 10: Revive -> empty",
      }) do
        expect(contains(text, line) and line or "absent").to_equal("absent")
      end
      expect(contains(text, "Bar 2 button 11: Rebirth (keeps)")).to_equal(true)
      expect(contains(text, "Bar 3 button 3: TAUR_Panic (keeps)")).to_equal(true)
      expect(contains(text, "Bar 2 button 6: Wrath (keeps)")).to_equal(true)
    end
  )

  it("puts Faerie Fire on main key 4 and moves Starfire, which held it, to the nearest empty main-bar slot", function()
    expect(bar(result, 1)).to_equal(
      "TAUR_Attack,TAUR_Finisher,Moonfire,Faerie Fire,Entangling Roots,Starfire,Nature's Grasp,Healing Touch,Rejuvenation,Regrowth,TAUR_Buff,TAUR_EatDrink"
    )
    expect(contains(text, "Main bar 4: Starfire -> Faerie Fire (Starfire moves to Main bar 6)")).to_equal(true)
  end)

  it(
    "gives Cat Form keys 6 to 10 what TAUR_Attack and TAUR_Finisher cast in body order (Rip in a group, Ferocious Bite solo), Rip off key 4 for Faerie Fire",
    function()
      expect(bar(result, 73)).to_equal(
        "TAUR_Attack,TAUR_Finisher,-,Faerie Fire,Prowl,Shred,Claw,Rip,Ferocious Bite,-,-,-"
      )
      expect(contains(text, "Cat Form bar 4: Rip -> Faerie Fire (Rip moves to Cat Form bar 8)")).to_equal(true)
      expect(bar(result, 85)).to_equal("TAUR_Attack,TAUR_Finisher,-,-,-,Shred,Claw,Rip,Ferocious Bite,Prowl,-,-")
      expect(contains(text, "TAUR_Finisher casts: Attack (")).to_equal(true)
      expect(contains(text, "Ferocious Bite (Cat Form bar 9, Prowl bar 9)")).to_equal(true)
      expect(string.match(text, "TAUR_Finisher casts:[^\n]*Rip") ~= nil).to_equal(true)
    end
  )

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

  it(
    "lays out the caster page by key role, the macros on their plan keys, the rest staying",
    function()
      expect(bar(result, 1)).to_equal(
        "TAUR_Attack,TAUR_Finisher,Moonfire,Faerie Fire,Entangling Roots,Starfire,Nature's Grasp,Healing Touch,Rejuvenation,Regrowth,TAUR_Buff,TAUR_EatDrink"
      )
    end
  )

  it(
    "puts the spells the page's macros cast on keys 6 to 10 in the order they cast them; Prowl stays on key 5",
    function()
      expect(bar(result, 73)).to_equal("TAUR_Attack,TAUR_Finisher,-,Faerie Fire,Prowl,Shred,Claw,Rip,-,-,-,-")
      expect(bar(result, 85)).to_equal("TAUR_Attack,TAUR_Finisher,-,-,-,Shred,Claw,Rip,Prowl,-,-,-")
      expect(
        contains(
          Layout.PreviewText(result, "Feral Combat"),
          "Cat Form bar 3: Shred -> empty (Shred moves to Cat Form bar 6)"
        )
      ).to_equal(true)
    end
  )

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
    for i, c in ipairs(later.changes) do
      slots[i] = c.slot
    end
    expect(slots).to_equal({ 80, 93 })
    expect(at(later, 80)).to_equal("Shred")
  end)

  it("lists for each macro the spells it casts and where their own buttons are", function()
    local text = Layout.PreviewText(result, "Feral Combat")
    expect(contains(text, "TAUR_Finisher casts: Attack (Bear Form bar 11, ")).to_equal(true)
    expect(contains(text, "Rip (Cat Form bar 8, Prowl bar 8)")).to_equal(true)
    expect(contains(text, "Healing Touch: also on Side mouse button 4 inside TAUR_Heal.")).to_equal(true)
    expect(contains(text, "inside TAUR_Panic")).to_equal(false)
  end)

  it(
    "gives the Bear Form page TAUR_Attack and TAUR_Finisher on keys 1 and 2, what they cast on keys 6 to 10, Faerie Fire and Bash on 4 and 5",
    function()
      expect(bar(result, 97)).to_equal(
        "TAUR_Attack,TAUR_Finisher,-,Faerie Fire,Bash,Enrage,Growl,Swipe,Maul,Demoralizing Roar,Attack,-"
      )
      local text = Layout.PreviewText(result, "Feral Combat")
      expect(contains(text, "Bear Form bar 1: Attack -> TAUR_Attack (Attack moves to Bear Form bar 11)")).to_equal(true)
      expect(contains(text, "Bear Form bar 5: Demoralizing Roar -> Bash (Demoralizing Roar moves to Bear Form bar 10)")).to_equal(
        true
      )
    end
  )

  it("leaves the side bars and the pages it does not lay out as they are", function()
    for slot = 25, 72 do
      expect(changed(result, slot)).to_equal(false)
    end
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
  local input = warriorInput(WARRIOR_BARS, {
    "Battle Shout",
    "Battle Stance",
    "Blood Fury",
    "Bloodrage",
    "Charge",
    "Defensive Stance",
    "Hamstring",
    "Heroic Strike",
    "Rend",
    "Sunder Armor",
    "Taunt",
    "Thunder Clap",
  })
  local result = Layout.Propose(input)

  it("lays out the Battle and Defensive Stance pages only, the same key the same role on each", function()
    expect(bar(result, 73)).to_equal(
      "Heroic Strike,Charge,Rend,Thunder Clap,Hamstring,Bloodrage,Sunder Armor,-,-,-,-,-"
    )
    expect(bar(result, 85)).to_equal("Heroic Strike,Taunt,Rend,Thunder Clap,-,Sunder Armor,Bloodrage,-,-,-,-,-")
    for slot = 97, 108 do
      expect(result.proposed[slot]).to_equal(nil)
    end
    for slot = 1, 12 do
      expect(result.proposed[slot]).to_equal(nil)
    end
  end)

  it(
    "names a stance page it does not lay out by the warrior's own page, and a page the class has none of neutrally",
    function()
      expect(Layout.Label(result.state, 97)).to_equal("Berserker Stance bar 1")
      expect(Layout.Label(result.state, 120)).to_equal("Bar page 10 button 12")
      expect(Layout.Label(result.state, 73)).to_equal("Battle Stance bar 1")
    end
  )

  it("places no racial and leaves the buff and the player's macro where they are", function()
    for slot = 25, 72 do
      expect(changed(result, slot)).to_equal(false)
    end
    expect(at(result, 49)).to_equal(nil)
    expect(at(result, 61)).to_equal("Battle Shout")
    expect(at(result, 62)).to_equal("My Macro")
  end)

  it(
    "proposes no change when run on its own proposal",
    function() expect(#Layout.Propose(applied(input, result)).changes).to_equal(0) end
  )
end)

describe("bar layout: a role spell needing a slot moves only what holds it", function()
  local function warrior(known, bars)
    local input = warriorInput(bars, known)
    return input, Layout.Propose(input)
  end

  it(
    "moves Battle Shout off Battle Stance key 1 to the nearest empty slot for Heroic Strike; the item and macro stay",
    function()
      local input, result = warrior(
        { "Battle Shout", "Battle Stance", "Defensive Stance", "Heroic Strike" },
        "73=spell:Battle Shout,74=spell:Heroic Strike,79=item:Hearthstone,80=macro:My Macro"
      )
      expect(bar(result, 73)).to_equal("Heroic Strike,-,-,-,-,Battle Shout,Hearthstone,My Macro,-,-,-,-")
      local text = Layout.PreviewText(result, "Arms")
      expect(
        contains(text, "Battle Stance bar 1: Battle Shout -> Heroic Strike (Battle Shout moves to Battle Stance bar 6)")
      ).to_equal(true)
      expect(contains(text, "Battle Stance bar 2: Heroic Strike -> empty (Heroic Strike moves to Battle Stance bar 1)")).to_equal(
        true
      )
      expect(shown(result, text)).to_equal("shown")
      expect(#Layout.Propose(applied(input, result)).changes).to_equal(0)
    end
  )

  it("does not place a role spell when its bar has no empty slot for what holds its key", function()
    local full = {}
    for k = 1, 12 do
      full[k] = (72 + k) .. "=macro:M" .. k
    end
    local _, result = warrior({ "Battle Stance", "Defensive Stance", "Heroic Strike" }, table.concat(full, ","))
    expect(at(result, 73)).to_equal("M1")
    expect(at(result, 85)).to_equal("Heroic Strike")
    expect(has(result.notPlaced, function(n) return n.name == "Heroic Strike" end)).to_equal(true)
    expect(
      contains(
        Layout.PreviewText(result, "Arms"),
        "Not placed: Heroic Strike (Battle Stance bar 1 holds M1 and its bar has no empty slot to move it to)"
      )
    ).to_equal(true)
  end)

  it("gives key 1 of each stance page to Heroic Strike and leaves Attack's other button", function()
    local input, result = warrior(
      { "Attack", "Battle Stance", "Defensive Stance", "Heroic Strike" },
      "73=spell:Attack,74=spell:Heroic Strike,85=spell:Attack"
    )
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

describe("bar layout: a Gnome mage, no forms, by spec", function()
  local actions = parse(MAGE_BARS)
  local known = {
    "Arcane Explosion",
    "Arcane Intellect",
    "Blink",
    "Escape Artist",
    "Fire Blast",
    "Fireball",
    "Frost Armor",
    "Frost Nova",
    "Frostbolt",
    "Polymorph",
    "Teleport: Stormwind",
  }
  local function run(spec)
    local input = mageInput(actions, spec, known)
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

  it(
    "puts the finisher, area and control on their keys and moves the buffs they displace to the nearest empty slots",
    function()
      local r = run("Frost")
      expect(bar(r, 1)).to_equal(
        "Frostbolt,Fire Blast,Fireball,Arcane Explosion,Frost Nova,Polymorph,Teleport: Stormwind,Arcane Intellect,Frost Armor,Blink,-,Hearthstone"
      )
      local text = Layout.PreviewText(r, "Frost")
      expect(contains(text, "Main bar 4: Arcane Intellect -> Arcane Explosion (Arcane Intellect moves to Main bar 8)")).to_equal(
        true
      )
      expect(shown(r, text)).to_equal("shown")
    end
  )

  it("places no racial on a side bar", function()
    local r = run("Frost")
    for slot = 25, 72 do
      expect(r.proposed[slot]).to_equal(nil)
    end
  end)

  it("proposes no change when run on its own proposal", function()
    local r, input = run("Frost")
    expect(#Layout.Propose(applied(input, r)).changes).to_equal(0)
  end)
end)

describe("bar layout: an Undead priest", function()
  local actions = parse("1=spell:Smite,2=spell:Lesser Heal,3=spell:Power Word: Fortitude,4=spell:Shoot")
  local known = {
    "Cannibalize",
    "Lesser Heal",
    "Power Word: Fortitude",
    "Shadow Word: Pain",
    "Shoot",
    "Smite",
    "Will of the Forsaken",
  }
  local input = {
    roles = __roles,
    class = "PRIEST",
    spec = "Holy",
    actions = actions,
    known = known,
    knownId = function() return false end,
    macros = {},
    plan = {},
    casts = {},
  }
  local result = Layout.Propose(input)

  it("puts Shadow Word: Pain on key 3, moving the buff there to key 6; the heal, Shoot and racials stay put", function()
    expect(bar(result, 1)).to_equal("Smite,Lesser Heal,Shadow Word: Pain,Shoot,-,Power Word: Fortitude,-,-,-,-,-,-")
    expect(at(result, 49)).to_equal(nil)
  end)

  it(
    "proposes no change when run on its own proposal",
    function() expect(#Layout.Propose(applied(input, result)).changes).to_equal(0) end
  )
end)

local LIVE =
  "1=spell:Wrath,2=spell:Moonfire,3=spell:Starfire,4=spell:Faerie Fire,5=spell:Entangling Roots,6=spell:Nature's Grasp,8=spell:Rejuvenation,9=spell:Regrowth,10=spell:Healing Touch,12=spell:War Stomp,49=macro:TAUR_Target,50=macro:TAUR_Panic,51=macro:TAUR_Buff,52=macro:TAUR_EatDrink,61=spell:Thorns,62=spell:Mark of the Wild,73=spell:Claw,74=spell:Shred,75=spell:Rake,76=spell:Rip,77=spell:Ferocious Bite,78=spell:Faerie Fire,79=spell:Dash,84=spell:Prowl,85=macro:TAUR_Attack,86=macro:TAUR_Finisher,90=spell:Shred,91=spell:Claw,92=spell:Ferocious Bite,97=spell:Attack,98=spell:Maul,99=spell:Bash,100=spell:Swipe,101=spell:Enrage,102=spell:Growl,103=spell:Demoralizing Roar,109=spell:Attack"

describe("bar layout: the owner's live preview at level 28", function()
  local input = druid(parse(LIVE), { [1328618] = true, [5221] = true })
  for _, name in ipairs({
    "Rake",
    "Dash",
    "Maul",
    "Bash",
    "Swipe",
    "Enrage",
    "Growl",
    "Demoralizing Roar",
    "Abolish Poison",
    "Aquatic Form",
  }) do
    input.known[#input.known + 1] = name
  end
  local result = Layout.Propose(input)
  local text = Layout.PreviewText(result, "Feral Combat (19 points)")

  it("gives Faerie Fire the Cat Form area key 4 and the macros' spells keys 6 to 10, each move said", function()
    expect(contains(text, "Cat Form bar 4: Rip -> Faerie Fire (Rip moves to Cat Form bar 10)")).to_equal(true)
    expect(contains(text, "Cat Form bar 6: Faerie Fire -> Ferocious Bite (Faerie Fire moves to Cat Form bar 4)")).to_equal(
      true
    )
    expect(contains(text, "moves to Main bar 4")).to_equal(false)
    expect(bar(result, 73)).to_equal(
      "TAUR_Attack,TAUR_Finisher,Rake,Faerie Fire,-,Ferocious Bite,Dash,Shred,Claw,Rip,-,Prowl"
    )
  end)

  it(
    "gives the main bar the macros on keys 1 and 2 and Moonfire, the caster opener, key 3",
    function()
      expect(bar(result, 1)).to_equal(
        "TAUR_Attack,TAUR_Finisher,Moonfire,Faerie Fire,Entangling Roots,Nature's Grasp,Wrath,Rejuvenation,Regrowth,Healing Touch,Starfire,War Stomp"
      )
    end
  )

  it(
    "gives the Bear Form page the macros on keys 1 and 2, Faerie Fire and Bash on 4 and 5, Swipe and Maul on keys 6 to 10",
    function()
      expect(bar(result, 97)).to_equal(
        "TAUR_Attack,TAUR_Finisher,-,Faerie Fire,Bash,Growl,Demoralizing Roar,Swipe,Maul,Attack,Enrage,-"
      )
    end
  )

  it("shows every change and proposes none on its own proposal", function()
    expect(shown(result, text)).to_equal("shown")
    expect((check(input, result))).to_equal("ok")
    expect(#Layout.Propose(applied(input, result)).changes).to_equal(0)
  end)
end)

describe("bar layout: the Forever feral openers and area keys", function()
  local function propose(line, names)
    local input = druid(parse(line))
    for _, name in ipairs(names) do
      input.known[#input.known + 1] = name
    end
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

local EXPECTED_KEYS = {
  {
    "MAGE",
    "Frost",
    { "Pyroblast", "Arcane Wrath", "Blast Wave" },
    "Frostbolt,Ice Lance,Frostfire Bolt,Cone of Cold,Frost Nova",
  },
  { "MAGE", "Fire", { "Ice Lance", "Arcane Wrath" }, "Scorch,Fire Blast,Pyroblast,Blast Wave,Frost Nova" },
  {
    "MAGE",
    "Arcane",
    { "Ice Lance", "Pyroblast", "Blast Wave" },
    "Arcane Blast,Fire Blast,Arcane Wrath,Arcane Explosion,Frost Nova",
  },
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
      local lacks, known = setOf(c[3]), {}
      for _, n in ipairs(roleSpellNames(c[1])) do
        if not lacks[n] then known[#known + 1] = n end
      end
      local result = Layout.Propose({
        roles = __roles,
        class = c[1],
        spec = c[2],
        actions = {},
        known = known,
        knownId = function() return false end,
        macros = {},
        plan = {},
      })
      local keys = {}
      for k = 1, 5 do
        keys[k] = at(result, k) or "-"
      end
      expect(table.concat(keys, ",")).to_equal(c[4])
    end)
  end
end)
