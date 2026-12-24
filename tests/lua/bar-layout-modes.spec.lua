-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Features/CombatSetup/Service.lua
-- loads: addon/Tauracle/Features/BarLayout/Service.lua
-- loads: addon/Tauracle/Features/BarLayout/PreviewText.lua
-- loads: tests/lua/support/BarLayout.lua
-- loads: tests/lua/support/BarLayoutTable.lua
-- json: data/research/bar-roles.json __roles
-- json: data/research/shared-macros.json __shared
-- json: data/research/druid-feral.json __class_druid_feral
-- json: data/research/hunter-beast-mastery.json __class_hunter_beast_mastery
-- json: data/research/paladin-retribution.json __class_paladin_retribution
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

local ns = __addon_ns
local Layout, TestBarLayout = ns.Facade.BarLayout, ns.TestBarLayout
local setOf, spellEnv = TestBarLayout.setOf, TestBarLayout.spellEnv
local TestBarLayoutTable = ns.TestBarLayoutTable
local allSpecs, profiles = TestBarLayoutTable.allSpecs, TestBarLayoutTable.profiles
local specFor, specPlan = TestBarLayoutTable.specFor, TestBarLayoutTable.specPlan

local ForMode = ns.Plan.ForMode
local CS = ns.Facade.CombatSetup

local function find(list, name)
  for _, m in ipairs(list or {}) do if m.name == name then return m end end
end

local NAMES = { [768] = "Cat Form", [5487] = "Bear Form", [9634] = "Dire Bear Form", [779] = "Swipe", [6807] = "Maul",
  [1328617] = "Lacerate", [6785] = "Ravage", [5221] = "Shred", [1082] = "Claw", [1079] = "Rip",
  [1328618] = "Ferocious Bite", [407995] = "Primal Bite", [99] = "Demoralizing Roar", [5211] = "Bash", [75] = "Auto Shot" }
local function druidEnv(ids, forms)
  local env = spellEnv(setOf(ids), NAMES)
  env.level, env.formIndex = 40, function(id) return forms[id] end
  return env
end
local FERAL = specFor("DRUID", "Feral (Damage)")
local function body(mode, name, env)
  return (CS.Resolve(find(ForMode(specPlan(FERAL), mode).macros, name).body, env))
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
      for _, m in ipairs(ForMode(specPlan(FERAL), mode or nil).macros) do
        local text = CS.Resolve(m.body, env)
        if text and string.find(m.body, "{form:", 1, true) then
          expect(m.name .. " " .. tostring(mode) .. " " .. (#text <= 255 and "fits" or ("is " .. #text))).to_equal(m.name .. " " .. tostring(mode) .. " fits")
        end
      end
    end
  end)

  it("puts the attack and finisher macros on the caster, Cat Form, Prowl and Bear Form pages, Bash's macro on Bear Form only", function()
    local known = function(id) return id == 768 or id == 5215 or id == 9634 end
    local slots = Layout.MacroSlots(__roles, "DRUID", ForMode(specPlan(FERAL), nil).macros, known)
    expect(slots.TAUR_Attack).to_equal({ 1, 73, 85, 97 })
    expect(slots.TAUR_Finisher).to_equal({ 2, 74, 86, 98 })
    expect(slots.TAUR_Interrupt).to_equal({ 101 })
  end)

  it("frees the main bar in the Healer profile: Wrath takes key 1, the macros keep the form pages", function()
    local plan = ForMode(specPlan(FERAL), "healer").macros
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
      local plan = specPlan(specFor(pair[1], pair[2]))
      for _, mode in ipairs(profiles()) do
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
    local m = find(specPlan(specFor("HUNTER", "Beast Mastery")).macros, "TAUR_Builder")
    local text = CS.Resolve(m.body, druidEnv({ 75 }, {}))
    expect(string.find(text, "/petautocastoff [group] Growl\n/petautocaston [nogroup] Growl", 1, true) ~= nil).to_equal(true)
  end)

  local GROUP_SPELLS = { [1966] = "Feint", [8017] = "Rockbiter Weapon", [8024] = "Flametongue Weapon", [8232] = "Windfury Weapon" }
  local function groupEnv(ids)
    local env = spellEnv(setOf(ids), GROUP_SPELLS)
    env.level = 60
    return env
  end
  local function eachSpec(class, check)
    local count = 0
    for _, spec in ipairs(allSpecs()) do
      if spec.class == class then
        count = count + 1
        check(specPlan(spec), spec.spec)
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
    local plan = specPlan(specFor("PALADIN", "Retribution"))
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
    local druid = ForMode(specPlan(FERAL), nil).macros
    local all = {}
    for _, m in ipairs(druid) do all[m.name] = true end
    expect(Layout.LeaveFormLine(druid, all, { TAUR_Heal = "Side mouse button 4" })).to_equal("Leave a form: Ctrl with key 1 "
      .. "(TAUR_Attack), or Side mouse button 4 (TAUR_Heal, which then casts). Clicking the lit form button is not checked in game yet.")
    local priest = specPlan(specFor("PRIEST", "Shadow")).macros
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
