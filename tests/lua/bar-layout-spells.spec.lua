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
local setOf, OWNER, parse, NAMES = TestBarLayout.setOf, TestBarLayout.OWNER, TestBarLayout.parse, TestBarLayout.NAMES
local spellEnv, druid, at, has = TestBarLayout.spellEnv, TestBarLayout.druid, TestBarLayout.at, TestBarLayout.has
local contains = TestBarLayout.contains
local TestBarLayoutTable = ns.TestBarLayoutTable
local SPELL, EXTRA, listed = TestBarLayoutTable.SPELL, TestBarLayoutTable.EXTRA, TestBarLayoutTable.listed
local unsaid = TestBarLayoutTable.unsaid
local FERAL_MACROS = TestBarLayout.feralMacros()

describe("bar layout: new spells and ranks", function()
  local actions = {
    [3] = { kind = "spell", id = 8921, name = "Moonfire" },
    [61] = { kind = "spell", id = 5185, name = "Healing Touch" },
  }
  local known = {
    { name = "Healing Touch", id = 5188 },
    { name = "Moonfire", id = 8924 },
    { name = "Rake", id = 1822 },
    { name = "Thorns", id = 467 },
  }
  local input = {
    roles = __roles,
    class = "DRUID",
    spec = "Feral Combat",
    actions = actions,
    known = known,
    knownId = function(id) return id == 768 end,
    macros = {},
    plan = {},
    casts = {},
    seen = { ["Healing Touch"] = 5188, Moonfire = 8921, Thorns = 467 },
  }
  local result = Layout.Propose(input)

  it("puts the highest rank known of every spell in its slot, a role spell's or another's, moving neither", function()
    expect(result.proposed[3].id).to_equal(8924)
    expect(result.proposed[61].id).to_equal(5188)
    local text = Layout.PreviewText(
      result,
      "Feral Combat",
      function(id) return ({ [8924] = "Rank 2", [5188] = "Rank 3" })[id] or "Rank 1" end
    )
    expect(contains(text, "Moonfire (Rank 1) -> Moonfire (Rank 2) (highest rank)")).to_equal(true)
    expect(contains(text, "Bar 2 button 1: Healing Touch (Rank 1) -> Healing Touch (Rank 3) (highest rank)")).to_equal(
      true
    )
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
    {
      class = "DRUID",
      spec = "Feral Combat",
      form = 5487,
      base = 96,
      label = "Bear Form bar",
      spell = "Maul",
      top = 6809,
      lower = 6807,
    },
    {
      class = "DRUID",
      spec = "Feral Combat",
      form = 768,
      base = 72,
      label = "Cat Form bar",
      spell = "Claw",
      top = 3029,
      lower = 1082,
    },
    {
      class = "WARRIOR",
      spec = "Arms",
      form = 2457,
      base = 72,
      label = "Battle Stance bar",
      spell = "Heroic Strike",
      top = 284,
      lower = 78,
    },
  }
  local function propose(c, onKey11)
    local actions = {}
    for k = 1, 12 do
      actions[c.base + k] = ITEM
    end
    if onKey11 then actions[c.base + 11] = { kind = "spell", id = onKey11, name = c.spell } end
    return Layout.Propose({
      roles = __roles,
      class = c.class,
      spec = c.spec,
      actions = actions,
      known = { { name = c.spell, id = c.top } },
      knownId = function(id) return id == c.form end,
      macros = {},
      plan = {},
      casts = {},
    })
  end
  local function listedAsUnplaced(result, c)
    return has(result.notPlaced, function(n) return n.name == c.spell and string.sub(n.why, 1, #c.label) == c.label end)
  end
  for _, c in ipairs(CASES) do
    it(
      c.label .. ": " .. c.spell .. " on key 11 at the same rank is not listed as not placed",
      function() expect(listedAsUnplaced(propose(c, c.top), c)).to_equal(false) end
    )
    it(
      c.label .. ": " .. c.spell .. " on key 11 at a lower rank is not listed as not placed",
      function() expect(listedAsUnplaced(propose(c, c.lower), c)).to_equal(false) end
    )
    it(
      c.label .. ": " .. c.spell .. " nowhere on the page is listed as not placed",
      function() expect(listedAsUnplaced(propose(c, nil), c)).to_equal(true) end
    )
  end
end)

describe("bar layout: a spell the stance bar shows is on every page", function()
  local CASES = {
    {
      class = "DRUID",
      spec = "Feral Combat",
      form = { name = "Cat Form", id = 768 },
      spell = { name = "Aquatic Form", id = 1066 },
    },
    {
      class = "DRUID",
      spec = "Feral Combat",
      form = { name = "Cat Form", id = 768 },
      spell = { name = "Travel Form", id = 783 },
    },
    { class = "ROGUE", spec = "Combat", spell = { name = "Stealth", id = 1784 } },
    { class = "PALADIN", spec = "Retribution", spell = { name = "Devotion Aura", id = 465 } },
    { class = "PRIEST", spec = "Shadow", spell = { name = "Shadowform", id = 15473 } },
    { class = "SHAMAN", spec = "Enhancement", spell = { name = "Ghost Wolf", id = 2645 } },
  }
  local function propose(c, stance)
    local known = { c.spell }
    if c.form then known[#known + 1] = c.form end
    return Layout.Propose({
      roles = __roles,
      class = c.class,
      spec = c.spec,
      actions = {},
      known = known,
      knownId = function(id) return (c.form and id == c.form.id) or id == c.spell.id end,
      macros = {},
      plan = {},
      casts = {},
      stance = stance,
    })
  end
  local function touched(result, c)
    return has(result.changes, function(ch) return ch.to and ch.to.name == c.spell.name end)
      or has(result.notPlaced, function(n) return n.name == c.spell.name end)
  end
  for _, c in ipairs(CASES) do
    it(
      c.class .. " " .. c.spell.name .. " on the stance bar is neither placed nor listed as not placed",
      function() expect(touched(propose(c, { c.spell.name }), c)).to_equal(false) end
    )
    it(
      c.class .. " " .. c.spell.name .. " off the stance bar is caught up onto its page",
      function() expect(touched(propose(c, {}), c)).to_equal(true) end
    )
  end
end)

describe("bar layout: bars follow training", function()
  local function input(class, spec, actions, known, forms, seen)
    local ids = setOf(forms)
    return {
      roles = __roles,
      class = class,
      spec = spec,
      actions = actions,
      known = known,
      knownId = function(id) return ids[id] == true end,
      macros = {},
      plan = {},
      casts = {},
      seen = seen,
    }
  end
  local function changedSlots(result)
    local list = {}
    for _, c in ipairs(result.changes) do
      list[#list + 1] = c.slot .. "=" .. tostring(c.to and c.to.name)
    end
    return table.concat(list, ",")
  end
  local CAT = {
    [73] = { kind = "spell", id = 1082, name = "Claw" },
    [74] = { kind = "spell", id = 1079, name = "Rip" },
    [78] = { kind = "spell", id = 1850, name = "Dash" },
  }
  local DRUID_KNOWN = {
    { name = "Cat Form", id = 768 },
    { name = "Bear Form", id = 5487 },
    { name = "Claw", id = 1082 },
    { name = "Rip", id = 1079 },
    { name = "Dash", id = 1850 },
    { name = "Maul", id = 6809 },
    { name = "Demoralizing Roar", id = 1735 },
    { name = "Attack", id = 6603 },
    { name = "Cower", id = 8998 },
    { name = "Challenging Roar", id = 5209 },
  }
  local SEEN = {
    ["Cat Form"] = 768,
    ["Bear Form"] = 5487,
    Claw = 1082,
    Rip = 1079,
    Dash = 1850,
    Maul = 6809,
    ["Demoralizing Roar"] = 1735,
    Attack = 6603,
  }

  it("puts a newly learned Cower on the first empty Cat Form key from 6, and moves nothing", function()
    local result = Layout.Propose(input("DRUID", "Feral Combat", CAT, DRUID_KNOWN, { 768 }, SEEN))
    expect(at(result, 79)).to_equal("Cower")
    expect(result.proposed[79].id).to_equal(8998)
    expect(at(result, 73)).to_equal("Claw")
    expect(at(result, 78)).to_equal("Dash")
  end)

  local CATCH_UP = {
    {
      page = "Bear Form bar",
      class = "DRUID",
      spec = "Feral Combat",
      form = { name = "Bear Form", id = 5487 },
      base = 96,
      spell = { name = "Challenging Roar", id = 5209 },
    },
    {
      page = "Cat Form bar",
      class = "DRUID",
      spec = "Feral Combat",
      form = { name = "Cat Form", id = 768 },
      base = 72,
      spell = { name = "Cower", id = 8998 },
    },
    {
      page = "Battle Stance bar",
      class = "WARRIOR",
      spec = "Arms",
      form = { name = "Battle Stance", id = 2457 },
      base = 72,
      spell = { name = "Challenging Shout", id = 1161 },
    },
  }
  local function catchUp(c, opts)
    local actions = {}
    for k = 6, opts.full and 12 or 10 do
      actions[c.base + k] = { kind = "item", id = 6948, name = "Hearthstone" }
    end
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
    it(
      c.page .. ": " .. c.spell.name .. ", known since before the last preview and never placed, takes key 11",
      function()
        local result = catchUp(c, {})
        expect(placedOn(result, c)).to_equal("11")
        expect(listedNot(result, c)).to_equal(false)
      end
    )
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
      expect(
        contains(
          Layout.PreviewText(result, c.spec),
          "Not placed: " .. c.spell.name .. " (no free key 6-12 on the " .. c.page .. ")"
        )
      ).to_equal(true)
    end)
  end

  local function page(base, empty, fill)
    local actions = { [1] = { kind = "spell", id = 6603, name = "Attack" } }
    for k = 1, 12 do
      actions[base + k] = k ~= empty and fill or nil
    end
    return actions
  end
  local DASH = { kind = "spell", id = 1850, name = "Dash" }
  local ATTACK = { kind = "spell", id = 6603, name = "Attack" }
  local HEARTHSTONE = { kind = "item", id = 6948, name = "Hearthstone" }
  local NO_FREE = {
    {
      what = "Challenging Roar on the Bear Form bar",
      class = "DRUID",
      spec = "Feral Combat",
      known = DRUID_KNOWN,
      forms = { 5487 },
      seen = SEEN,
      actions = page(96, 3, ATTACK),
      spell = "Challenging Roar",
      empty = 99,
      label = "Bear Form bar",
    },
    {
      what = "Cower on the Cat Form bar",
      class = "DRUID",
      spec = "Feral Combat",
      known = DRUID_KNOWN,
      forms = { 768 },
      seen = SEEN,
      actions = page(72, 5, DASH),
      spell = "Cower",
      empty = 77,
      label = "Cat Form bar",
    },
    {
      what = "Challenging Shout on the Battle Stance bar",
      class = "WARRIOR",
      spec = "Arms",
      known = {
        { name = "Battle Stance", id = 2457 },
        { name = "Attack", id = 6603 },
        { name = "Challenging Shout", id = 1161 },
      },
      forms = { 2457 },
      seen = { ["Battle Stance"] = 2457, Attack = 6603 },
      actions = page(72, 4, HEARTHSTONE),
      spell = "Challenging Shout",
      empty = 76,
      label = "Battle Stance bar",
    },
  }
  for _, c in ipairs(NO_FREE) do
    it(
      "never puts a new " .. c.what .. " on an empty key of 1 to 5 when keys 6 to 12 are full, and names it not placed",
      function()
        local result = Layout.Propose(input(c.class, c.spec, c.actions, c.known, c.forms, c.seen))
        expect(at(result, c.empty)).to_equal(nil)
        expect(has(result.changes, function(ch) return ch.to and ch.to.name == c.spell end)).to_equal(false)
        expect(
          has(
            result.notPlaced,
            function(n) return n.name == c.spell and n.why == "no free key 6-12 on the " .. c.label end
          )
        ).to_equal(true)
        expect(
          contains(
            Layout.PreviewText(result, c.spec),
            "Not placed: " .. c.spell .. " (no free key 6-12 on the " .. c.label .. ")"
          )
        ).to_equal(true)
      end
    )
  end

  it("puts a warrior's new Taunt on the Defensive Stance bar only, the page its entry names", function()
    local known =
      { { name = "Battle Stance", id = 2457 }, { name = "Defensive Stance", id = 71 }, { name = "Taunt", id = 355 } }
    local result = Layout.Propose(
      input("WARRIOR", "Protection", {}, known, { 2457, 71 }, { ["Battle Stance"] = 2457, ["Defensive Stance"] = 71 })
    )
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
  it(
    "counts the first known spell of a choice, an optional spell only when known, and /startattack's Attack",
    function()
      local casts, order = Layout.Casts(FERAL_MACROS, spellEnv(setOf({ 1082, 768, 1079 }), NAMES))
      expect(casts.TAUR_Attack.Claw).to_equal(true)
      expect(casts.TAUR_Attack.Shred).to_equal(nil)
      expect(casts.TAUR_Attack.Attack).to_equal(true)
      expect(casts.TAUR_Finisher.Rip).to_equal(true)
      expect(casts.TAUR_Finisher["Ferocious Bite"]).to_equal(nil)
      expect(casts.TAUR_Panic["War Stomp"]).to_equal(nil)
      expect(order.TAUR_Finisher).to_equal({ "Rip" })
    end
  )

  it("orders only the spell of a choice it casts: Ferocious Bite once learned, not Rip", function()
    local casts, order, names = Layout.Casts(
      { { name = "TAUR_Bite", body = "#showtooltip\n/cast {1328618|1079}" } },
      spellEnv(setOf({ 1082, 768, 1079, 1328618 }), NAMES)
    )
    expect(casts.TAUR_Bite.Rip).to_equal(nil)
    expect(order.TAUR_Bite).to_equal({ "Ferocious Bite" })
    expect(names.TAUR_Bite).to_equal({ "Ferocious Bite", "Rip" })
  end)

  it(
    "counts both finishers of the Feral TAUR_Finisher once Ferocious Bite is learned: Rip in a group, Ferocious Bite solo",
    function()
      local casts, order = Layout.Casts(FERAL_MACROS, spellEnv(setOf({ 1082, 768, 1079, 1328618 }), NAMES))
      expect(casts.TAUR_Finisher.Rip).to_equal(true)
      expect(order.TAUR_Finisher).to_equal({ "Rip", "Ferocious Bite" })
    end
  )

  it("counts each known form of a form choice, and Swipe and Lacerate once Bear Form and they are known", function()
    local casts, order = Layout.Casts(FERAL_MACROS, spellEnv(setOf({ 1082, 768, 5487, 779, 1328617, 6807 }), NAMES))
    expect(casts.TAUR_Attack["Bear Form"]).to_equal(true)
    expect(casts.TAUR_Attack["Dire Bear Form"]).to_equal(nil)
    expect(casts.TAUR_Attack.Maul).to_equal(nil)
    expect(order.TAUR_Attack).to_equal({ "Bear Form", "Swipe", "Lacerate", "Cat Form", "Claw" })
  end)
end)

describe("bar layout: the slots its macros take, for combat setup", function()
  it(
    "gives a macro its key on each laid-out page its page list names, one without a list every page laid out",
    function()
      local slots = Layout.MacroSlots(__roles, "DRUID", FERAL_MACROS, druid(parse(OWNER)).knownId)
      expect(slots.TAUR_Attack).to_equal({ 1, 73, 85, 97 })
      expect(slots.TAUR_Interrupt).to_equal({ 101 })
      expect(slots.TAUR_Buff).to_equal({ 11, 83, 95, 107 })
      expect(slots.TAUR_EatDrink).to_equal({ 12, 84, 96, 108 })
      expect(slots.TAUR_Panic).to_equal(nil)
    end
  )
end)

local NOT_PLACED_NAMES = {
  [5215] = "Prowl",
  [5487] = "Bear Form",
  [6807] = "Maul",
  [779] = "Swipe",
  [5176] = "Wrath",
  [1784] = "Stealth",
  [703] = "Garrote",
  [2098] = "Eviscerate",
  [1943] = "Rupture",
  [2457] = "Battle Stance",
  [71] = "Defensive Stance",
  [7384] = "Overpower",
  [6572] = "Revenge",
}
for id, name in pairs(SPELL) do
  NOT_PLACED_NAMES[id] = NOT_PLACED_NAMES[id] or name
end
local ROGUE_FINISHER = { name = "TAUR_Finisher", bar = 2, body = "#showtooltip\n/cast {2098}" }

local function notPlacedInput(class, spec, plan, knownNames, bars)
  local byName, knownIds = setOf(knownNames), {}
  for id, n in pairs(NOT_PLACED_NAMES) do
    if byName[n] then knownIds[id] = true end
  end
  local env = spellEnv(knownIds, NOT_PLACED_NAMES)
  local macros = {}
  for _, m in ipairs(plan) do
    macros[m.name] = true
  end
  local casts, order, castNames = Layout.Casts(plan, env)
  return {
    roles = __roles,
    class = class,
    spec = spec,
    actions = parse(bars),
    known = knownNames,
    knownId = env.known,
    macros = macros,
    plan = plan,
    casts = casts,
    castOrder = order,
    castNames = castNames,
    bound = {},
  }
end

local CAT_BARS = "1=macro:TAUR_Attack,2=macro:TAUR_Finisher,73=macro:TAUR_Attack,74=macro:TAUR_Finisher"
local PROWL_BARS = CAT_BARS .. ",85=macro:TAUR_Attack,86=macro:TAUR_Finisher"
local STRIKE_BARS = "73=macro:TAUR_Strike,75=macro:TAUR_Open,85=macro:TAUR_Strike,87=macro:TAUR_Open"
local WARRIOR_KNOWN = { "Battle Stance", "Defensive Stance", "Mortal Strike", "Heroic Strike", "Overpower", "Revenge" }
local STRIKE = "holds TAUR_Strike, which casts Mortal Strike"

local NOT_PLACED_CASES = {
  {
    "druid Cat Form: Rip on no bar is no loss, TAUR_Finisher casting it in a group and Ferocious Bite solo",
    notPlacedInput("DRUID", "Feral Combat", FERAL_MACROS, { "Cat Form", "Claw", "Ferocious Bite", "Rip" }, CAT_BARS),
    {},
  },
  {
    "druid Cat Form and Prowl: Rip on no bar, cast by TAUR_Finisher on each page",
    notPlacedInput(
      "DRUID",
      "Feral Combat",
      FERAL_MACROS,
      { "Cat Form", "Claw", "Ferocious Bite", "Prowl", "Rip" },
      PROWL_BARS
    ),
    {},
  },
  {
    "druid Cat Form: Rip before Ferocious Bite is learned, which the macro casts",
    notPlacedInput("DRUID", "Feral Combat", FERAL_MACROS, { "Cat Form", "Claw", "Rip" }, CAT_BARS),
    {},
  },
  {
    "druid Cat Form: Rip on the page already",
    notPlacedInput(
      "DRUID",
      "Feral Combat",
      FERAL_MACROS,
      { "Cat Form", "Claw", "Ferocious Bite", "Rip" },
      CAT_BARS .. ",81=spell:Rip"
    ),
    {},
  },
  {
    "druid Cat Form: Rip on a side bar",
    notPlacedInput(
      "DRUID",
      "Feral Combat",
      FERAL_MACROS,
      { "Cat Form", "Claw", "Ferocious Bite", "Rip" },
      CAT_BARS .. ",61=spell:Rip"
    ),
    {},
  },
  {
    "druid Cat Form: Rip not known",
    notPlacedInput("DRUID", "Feral Combat", FERAL_MACROS, { "Cat Form", "Claw", "Ferocious Bite" }, CAT_BARS),
    {},
  },
  {
    "druid main bar: Wrath behind TAUR_Attack, which shifts to Cat Form and casts Claw",
    notPlacedInput("DRUID", "Feral Combat", FERAL_MACROS, { "Cat Form", "Claw", "Wrath" }, CAT_BARS),
    { "Wrath: the attack key, Main bar 1, holds TAUR_Attack, which casts Claw" },
  },
  {
    "druid Bear Form: no macro holds a key, so Maul and Swipe take theirs",
    notPlacedInput(
      "DRUID",
      "Feral Combat",
      FERAL_MACROS,
      { "Bear Form", "Maul", "Swipe" },
      "1=macro:TAUR_Attack,2=macro:TAUR_Finisher"
    ),
    {},
  },
  {
    "rogue Stealth: Garrote and Ambush behind TAUR_Open, which casts Cheap Shot; none on the main bar, where no opener belongs",
    notPlacedInput(
      "ROGUE",
      "Combat",
      EXTRA.ROGUE,
      { "Stealth", "Cheap Shot", "Ambush", "Garrote", "Sinister Strike" },
      "3=macro:TAUR_Open,75=macro:TAUR_Open"
    ),
    {
      "Ambush: the opener key, Stealth bar 3, holds TAUR_Open, which casts Cheap Shot",
      "Garrote: the opener key, Stealth bar 3, holds TAUR_Open, which casts Cheap Shot",
    },
  },
  {
    "rogue main bar: Rupture behind TAUR_Finisher, which casts Eviscerate",
    notPlacedInput("ROGUE", "Combat", { ROGUE_FINISHER }, { "Eviscerate", "Rupture" }, "2=macro:TAUR_Finisher"),
    { "Rupture: the finisher key, Main bar 2, holds TAUR_Finisher, which casts Eviscerate" },
  },
  {
    "warrior Battle and Defensive Stance: each stance's own attacks behind TAUR_Strike",
    notPlacedInput("WARRIOR", "Arms", EXTRA.WARRIOR, WARRIOR_KNOWN, STRIKE_BARS),
    {
      "Heroic Strike: the attack key, Battle Stance bar 1, " .. STRIKE,
      "Heroic Strike: the attack key, Defensive Stance bar 1, " .. STRIKE,
      "Overpower: the attack key, Battle Stance bar 1, " .. STRIKE,
      "Revenge: the attack key, Defensive Stance bar 1, " .. STRIKE,
    },
  },
  {
    "warrior stances: Heroic Strike on a side bar, Overpower on the Battle Stance page",
    notPlacedInput(
      "WARRIOR",
      "Arms",
      EXTRA.WARRIOR,
      WARRIOR_KNOWN,
      STRIKE_BARS .. ",61=spell:Heroic Strike,80=spell:Overpower"
    ),
    { "Revenge: the attack key, Defensive Stance bar 1, " .. STRIKE },
  },
}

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
end)

describe("bar layout: a spell's pages for one spec", function()
  local roles = {
    classes = {
      WARRIOR = {
        pages = {
          { key = "battle", page = 7, spells = { 2457 }, label = "Battle Stance bar" },
          { key = "defensive", page = 8, spells = { 71 }, label = "Defensive Stance bar" },
        },
        defaultPages = { "battle", "defensive" },
        roles = {
          opener = {
            spells = {
              { name = "Charge", pages = { "battle" }, specPages = { Protection = { "battle", "defensive" } } },
              { name = "Rend", pages = { "battle", "defensive" } },
            },
          },
        },
      },
    },
  }
  local function propose(spec)
    return Layout.Propose({
      roles = roles,
      class = "WARRIOR",
      spec = spec,
      actions = {},
      known = { "Charge", "Rend" },
      knownId = function(id) return id == 2457 or id == 71 end,
      macros = {},
      plan = {},
    })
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

describe("bar layout: only known spells are placed", function()
  local roles = {
    classes = {
      MAGE = {
        pages = { { key = "none", page = 1, label = "Main bar" } },
        defaultPages = { "none" },
        roles = { attack = { spells = { "Frostbolt", "Fireball" } }, control = { spells = { "Frost Nova" } } },
      },
    },
  }
  local function propose(known)
    return Layout.Propose({
      roles = roles,
      class = "MAGE",
      actions = {},
      known = known,
      knownId = function() return false end,
      macros = {},
      plan = {},
    })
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
