-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Features/CombatSetup/Service.lua
-- loads: addon/Tauracle/Features/BarLayout/Service.lua
-- loads: addon/Tauracle/Features/BarLayout/PreviewText.lua
-- loads: tests/lua/support/BarLayout.lua
-- loads: tests/lua/support/Globals.lua
-- loads: tests/lua/support/BarLayoutTable.lua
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

local ns = __addon_ns
local Layout, TestBarLayout = ns.Facade.BarLayout, ns.TestBarLayout
local entryName, copyOf, parse = TestBarLayout.entryName, TestBarLayout.copyOf, TestBarLayout.parse
local druid, at, has, contains = TestBarLayout.druid, TestBarLayout.at, TestBarLayout.has, TestBarLayout.contains
local mageInput, setOf, spellEnv = TestBarLayout.mageInput, TestBarLayout.setOf, TestBarLayout.spellEnv
local TestBarLayoutTable = ns.TestBarLayoutTable
local allSpecs, profiles, roleOf = TestBarLayoutTable.allSpecs, TestBarLayoutTable.profiles, TestBarLayoutTable.roleOf
local onPage, roleSpellNames = TestBarLayoutTable.onPage, TestBarLayoutTable.roleSpellNames
local tableInput, seededInput = TestBarLayoutTable.tableInput, TestBarLayoutTable.seededInput
local namedOn, formPages = TestBarLayoutTable.namedOn, TestBarLayoutTable.formPages
local tableVerdict, listed = TestBarLayoutTable.tableVerdict, TestBarLayoutTable.listed
local unsaid, dropItemMacros = TestBarLayoutTable.unsaid, TestBarLayoutTable.dropItemMacros
local promises, specPlan = TestBarLayoutTable.promises, TestBarLayoutTable.specPlan
local findMacro = TestBarLayoutTable.findMacro
local SPECS, PROFILES = allSpecs(), profiles()
local MODES = { false }
for _, mode in ipairs(PROFILES) do
  MODES[#MODES + 1] = mode
end

local function inMode(spec, mode)
  local copy = copyOf(spec)
  copy.mode = mode or nil
  return copy
end
local function modeLabel(mode) return mode and (mode .. " profile") or "no profile" end

describe("bar layout table: no spell a page's TAUR macro names stays on keys 1 to 5 of that page", function()
  local visited, seeded = 0, {}
  for _, base in ipairs(SPECS) do
    for _, mode in ipairs(MODES) do
      local spec = inMode(base, mode)
      for _, page in ipairs(formPages(spec.class)) do
        visited = visited + 1
        for _, full in ipairs({ false, true }) do
          local plain = tableInput(spec, full)
          local slotBase, names = (page.page - 1) * 12, {}
          for name in pairs(namedOn(plain, page)) do
            names[#names + 1] = name
          end
          table.sort(names)
          local free = {}
          for k = 1, 5 do
            if not plain.actions[slotBase + k] then free[#free + 1] = slotBase + k end
          end
          local cases = { { label = "as combat setup leaves them" } }
          for _, name in ipairs(names) do
            for _, slot in ipairs(free) do
              cases[#cases + 1] = { label = name .. " on key " .. (slot - slotBase), seed = { [slot] = name } }
            end
          end
          if #names > 0 and #free > 0 then
            local all = {}
            for i, slot in ipairs(free) do
              all[slot] = names[(i - 1) % #names + 1]
            end
            cases[#cases + 1] = { label = "each on a free key at once", seed = all }
          end
          if #cases > 1 then seeded[spec.class] = (seeded[spec.class] or 0) + #cases - 1 end
          it(
            string.format(
              "%s %s, %s, %s, %s: %d cases",
              spec.class,
              spec.spec,
              modeLabel(mode),
              page.label,
              full and "every role spell known" or "only its macros' spells known",
              #cases
            ),
            function()
              for _, c in ipairs(cases) do
                local input = seededInput(plain, c.seed)
                expect(c.label .. ": " .. tableVerdict(input, Layout.Propose(input))).to_equal(c.label .. ": ok")
              end
            end
          )
        end
      end
    end
  end

  it("reads every class file and seeds the druid's, the warrior's and the rogue's form and stance pages", function()
    for _, spec in ipairs(SPECS) do
      expect(__roles.classes[spec.class] ~= nil).to_equal(true)
    end
    expect(visited > 0).to_equal(true)
    for _, class in ipairs({ "DRUID", "WARRIOR", "ROGUE" }) do
      expect((seeded[class] or 0) > 0).to_equal(true)
    end
  end)
end)

describe("bar layout: a role spell behind a plan macro's key is named, never dropped unsaid", function()
  for _, spec in ipairs(SPECS) do
    for _, full in ipairs({ false, true }) do
      it(
        string.format(
          "%s %s, %s",
          spec.class,
          spec.spec,
          full and "every role spell known" or "only its macros' spells known"
        ),
        function()
          local input = tableInput(spec, full)
          expect(unsaid(input, Layout.Propose(input))).to_equal("ok")
        end
      )
    end
  end
end)

local BAG_POOL = {
  { id = 6948, name = "Hearthstone", minLevel = 0 },
  { id = 929, name = "Healing Potion", minLevel = 12 },
  { id = 13446, name = "Major Healing Potion", minLevel = 45 },
  { id = 5512, name = "Minor Healthstone", minLevel = 0 },
  { id = 2581, name = "Heavy Linen Bandage", minLevel = 0 },
  { id = 4541, name = "Freshly Baked Bread", minLevel = 15, spell = "Food" },
  { id = 1179, name = "Ice Cold Milk", minLevel = 15, spell = "Drink" },
  { id = 3385, name = "Lesser Mana Potion", minLevel = 14 },
  { id = 279981, name = "Basic Campfire Kit", minLevel = 0 },
  { id = 6256, name = "Fishing Pole", minLevel = 0 },
  { id = 291005, name = "Camper's Lure", minLevel = 0 },
  { id = 4384, name = "Explosive Sheep", minLevel = 0 },
  { id = 18232, name = "Field Repair Bot 74A", minLevel = 0 },
}

local function scrambled(plain, seed)
  local input = seededInput(plain)
  local cls = __roles.classes[input.class]
  local pool = { { kind = "item", id = 6948, name = "Hearthstone" }, { kind = "macro", name = "My Macro" } }
  for _, e in ipairs(__roles.shared.roles.shared.spells) do
    pool[#pool + 1] = { kind = "spell", name = entryName(e) }
  end
  local names = roleSpellNames(input.class, true)
  table.sort(names)
  for _, name in ipairs(names) do
    pool[#pool + 1] = { kind = "spell", name = name }
  end
  for _, m in ipairs(input.plan) do
    pool[#pool + 1] = { kind = "macro", name = m.name }
  end
  local x = seed * 7919
  local function rand(n)
    x = (x * 1103515245 + 12345) % 2147483648
    return math.floor(x / 65536) % n + 1
  end
  local slots = {}
  for _, p in ipairs(cls.pages) do
    for k = 1, 12 do
      slots[#slots + 1] = (p.page - 1) * 12 + k
    end
  end
  for slot = 25, 72, 3 do
    slots[#slots + 1] = slot
  end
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
  input.mounts = {
    { id = 71, name = "Gray Kodo", faction = "Horde", usable = true },
    { id = 6, name = "Brown Horse", faction = "Alliance", usable = true },
  }
  if seed % 2 == 0 then dropItemMacros(input) end
  return input
end

describe(
  "bar layout table: no action leaves its bar, a non-role action moves only for a role spell, and a second preview is all keeps",
  function()
    local SEEDS, added, covered = 12, 0, 0
    for _, base in ipairs(SPECS) do
      for _, mode in ipairs(MODES) do
        local spec = inMode(base, mode)
        it(string.format("%s %s, %s, %d scrambled bars", spec.class, spec.spec, modeLabel(mode), SEEDS), function()
          local plain = tableInput(spec, true)
          for seed = 1, SEEDS do
            local input = scrambled(plain, seed)
            local result = Layout.Propose(input)
            if not mode then
              for _ in pairs(result.state.added) do
                added = added + 1
              end
              covered = covered + #result.covered
            end
            expect("seed " .. seed .. ": " .. promises(input, result)).to_equal("seed " .. seed .. ": ok")
          end
        end)
      end
    end

    it(
      "places side-bar items in the scrambles and leaves some to a TAUR macro, so the item promises are exercised",
      function() expect(added > 0 and covered > 0).to_equal(true) end
    )

    it("finds the cross-bar removal it guards: Faerie Fire on the Cat Form bar while the main bar has it", function()
      local input = druid(parse("4=spell:Faerie Fire,73=macro:TAUR_Attack,74=macro:TAUR_Finisher,78=spell:Faerie Fire"))
      local result = Layout.Propose(input)
      expect(promises(input, result)).to_equal("ok")
      expect(at(result, 4)).to_equal("Faerie Fire")
      expect(at(result, 76)).to_equal("Faerie Fire")
      expect(
        contains(
          Layout.PreviewText(result, "Feral Combat"),
          "Cat Form bar 6: Faerie Fire -> empty (Faerie Fire moves to Cat Form bar 4)"
        )
      ).to_equal(true)
    end)

    it("says a copy that leaves a key stays on the bar's other button, not that it moves there", function()
      local input =
        druid(parse("73=macro:TAUR_Attack,74=macro:TAUR_Finisher,76=spell:Rip,78=spell:Rip"), { [1328618] = true })
      local result = Layout.Propose(input)
      expect(promises(input, result)).to_equal("ok")
      local text = Layout.PreviewText(result, "Feral Combat")
      expect(contains(text, "Cat Form bar 4: Rip -> empty (Rip stays on Cat Form bar 6, its other button)")).to_equal(
        true
      )
    end)

    it(
      "keeps a role spell whose own key is held when its old slot is taken: Fireball stays, unlisted, Frostbolt is not placed",
      function()
        local actions = { [1] = { kind = "spell", name = "Fireball" } }
        for k = 2, 12 do
          actions[k] = { kind = "macro", name = "M" .. k }
        end
        local input = mageInput(actions)
        local result = Layout.Propose(input)
        expect(promises(input, result)).to_equal("ok")
        expect(at(result, 1)).to_equal("Fireball")
        expect(#result.changes).to_equal(0)
        local lines = listed(result)
        expect(has(lines, function(l) return string.sub(l, 1, 9) == "Fireball:" end)).to_equal(false)
        expect(
          has(
            lines,
            function(l) return l == "Frostbolt: Main bar 1 holds Fireball and its bar has no empty slot to move it to" end
          )
        ).to_equal(true)
      end
    )
  end
)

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
            for _, p in ipairs(cls.pages) do
              for _, id in ipairs(p.spells or {}) do
                forms[id] = true
              end
            end
            local result = Layout.Propose({
              roles = __roles,
              class = spec.class,
              spec = spec.spec,
              actions = {},
              known = { e.name },
              knownId = function(id) return forms[id] == true end,
              macros = {},
              plan = {},
            })
            for _, p in ipairs(result.pages) do
              local slot = (p.page - 1) * 12 + (Layout.KEYS[r] or 0)
              local on = Layout.KEYS[r] ~= nil and at(result, slot) == e.name
              expect(p.key .. (on and " has it" or " lacks it")).to_equal(
                p.key .. (onPage(want, p.key) and Layout.KEYS[r] and " has it" or " lacks it")
              )
            end
          end)
        end
      end
    end
  end

  it("finds the specPages entries it checks", function() expect(checked > 0).to_equal(true) end)
end)

describe("bar layout table: only known spells are placed", function()
  for _, spec in ipairs(SPECS) do
    it(string.format("%s %s", spec.class, spec.spec), function()
      local input = tableInput(spec, true)
      local keep, known = {}, {}
      for i, name in ipairs(input.known) do
        if i % 2 == 0 or not roleOf(spec.class, spec.spec, name) then
          keep[#keep + 1], known[name] = name, true
        end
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

local ForMode, CS = ns.Plan.ForMode, ns.Facade.CombatSetup
local function names(plan, mode)
  for _, m in ipairs(plan.macros or {}) do
    if m.modes and m.modes[mode] then return true end
  end
  for _, b in ipairs(plan.buffs or {}) do
    for _, k in ipairs(b.modes or {}) do
      if k == mode then return true end
    end
  end
  return false
end

local function digest(plan)
  local parts = {}
  for _, m in ipairs(plan.macros or {}) do
    parts[#parts + 1] = m.name .. "|" .. table.concat(m.pages or {}, "/") .. "|" .. tostring(m.bar) .. "|" .. m.body
  end
  for _, b in ipairs(plan.buffs or {}) do
    parts[#parts + 1] = "buff " .. tostring(b.spells[1])
  end
  return table.concat(parts, "\n")
end

describe("play modes: every class, spec and profile", function()
  local fellBack, varied = 0, 0
  for _, spec in ipairs(SPECS) do
    local plan = specPlan(spec, true)
    for _, mode in ipairs(PROFILES) do
      it(
        string.format(
          "%s %s, %s: %s",
          spec.class,
          spec.spec,
          mode,
          names(plan, mode) and "its rows apply" or "no row names it, so it plays as the default"
        ),
        function()
          local same = digest(ForMode(plan, mode)) == digest(ForMode(plan, nil))
          expect(same).to_equal(not names(plan, mode))
        end
      )
      if names(plan, mode) then
        varied = varied + 1
      else
        fellBack = fellBack + 1
      end
    end
  end

  it(
    "finds both: profiles with rows and profiles that fall back",
    function() expect(varied > 0 and fellBack > 0).to_equal(true) end
  )

  it("offers a class only profiles one of its specs has rows for", function()
    for class, c in pairs(__roles.classes) do
      for _, mode in ipairs(c.profiles or {}) do
        local named = false
        for _, spec in ipairs(SPECS) do
          if spec.class == class and names(specPlan(spec, true), mode) then named = true end
        end
        expect(class .. " " .. mode .. (named and " has rows" or " has none")).to_equal(
          class .. " " .. mode .. " has rows"
        )
      end
    end
  end)

  it("lists the druid's Tank and Healer, the paladin's Tank, and none for a warrior", function()
    expect(Layout.Profiles(__roles, "DRUID")).to_equal({
      { key = "tank", label = "Tank" },
      { key = "healer", label = "Healer" },
    })
    expect(Layout.Profiles(__roles, "PALADIN")).to_equal({ { key = "tank", label = "Tank" } })
    expect(Layout.Profiles(__roles, "WARRIOR")).to_equal({})
  end)
end)

describe("play modes: each class's own switches", function()
  local GROUP_SPELLS =
    { [1966] = "Feint", [8017] = "Rockbiter Weapon", [8024] = "Flametongue Weapon", [8232] = "Windfury Weapon" }
  local function groupEnv(ids)
    local env = spellEnv(setOf(ids), GROUP_SPELLS)
    env.level = 60
    return env
  end
  local function eachSpec(class, check)
    local count = 0
    for _, spec in ipairs(SPECS) do
      if spec.class == class then
        count = count + 1
        check(specPlan(spec), spec.spec)
      end
    end
    expect(count > 0 and "specs" or ("no " .. class .. " spec")).to_equal("specs")
  end

  it("turns the Voidwalker's Torment autocast off in a group and on solo for every warlock spec", function()
    eachSpec("WARLOCK", function(plan, spec)
      local m = findMacro(plan.macros, "TAUR_PetAttack")
      local text = m and CS.Resolve(m.body, groupEnv({}))
      expect(
        spec
          .. ": "
          .. tostring(
            text
              and string.find(text, "/petautocastoff [group] Torment\n/petautocaston [nogroup] Torment", 1, true)
                ~= nil
          )
      ).to_equal(spec .. ": true")
    end)
  end)

  it("casts Feint in a group and nothing solo, for every rogue spec", function()
    eachSpec("ROGUE", function(plan, spec)
      local m = findMacro(plan.macros, "TAUR_Feint")
      expect(spec .. ": " .. tostring(m and CS.Resolve(m.body, groupEnv({ 1966 })))).to_equal(
        spec .. ": #showtooltip Feint\n/cast [group] Feint"
      )
    end)
  end)

  it(
    "keeps Rockbiter Weapon out of a group once Flametongue Weapon is known, and takes Windfury Weapon in both from 30",
    function()
      eachSpec("SHAMAN", function(plan, spec)
        local body = findMacro(plan.macros, "TAUR_Imbue").body
        expect(spec .. ": " .. CS.Resolve(body, groupEnv({ 8017 }))).to_equal(
          spec .. ": #showtooltip\n/cast [group] Rockbiter Weapon; Rockbiter Weapon"
        )
        expect(spec .. ": " .. CS.Resolve(body, groupEnv({ 8017, 8024 }))).to_equal(
          spec .. ": #showtooltip\n/cast [group] Flametongue Weapon; Rockbiter Weapon"
        )
        expect(spec .. ": " .. CS.Resolve(body, groupEnv({ 8017, 8024, 8232 }))).to_equal(
          spec .. ": #showtooltip\n/cast [group] Windfury Weapon; Windfury Weapon"
        )
      end)
    end
  )
end)
