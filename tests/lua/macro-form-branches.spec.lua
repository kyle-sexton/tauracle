-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Spellbook.lua
-- loads: addon/Tauracle/Features/CombatSetup/Service.lua
-- loads: addon/Tauracle/Features/BarLayout/Service.lua
-- loads: addon/Tauracle/Features/BarLayout/PreviewText.lua
-- loads: tests/lua/support/Globals.lua

local ns = __addon_ns
local CS, Layout, api = ns.Facade.CombatSetup, ns.Facade.BarLayout, ns.ClientApi

local ATTACK =
  "#showtooltip\n/cancelform [mod:ctrl]\n/startattack\n/cast [mod:ctrl]; [form:{?form:9634|5487},mod:alt] {?779}; [form:{?form:9634|5487}] {?1328617|6807}; [noform:{form:768}] {768}; [stealth] {6785|5221|1082}; [group,nomod:alt][nogroup,mod:alt] {5221|1082}; {1082}"
local FINISHER =
  "#showtooltip\n/startattack\n/cast [form:{?form:9634|5487}] {?407995|99}; [group,nomod:alt][nogroup,mod:alt] {1079}; {1328618|1079}"

local NAMES = {
  [779] = "Swipe",
  [6807] = "Maul",
  [99] = "Demoralizing Roar",
  [768] = "Cat Form",
  [5487] = "Bear Form",
  [5488] = "Bear Form",
  [9634] = "Dire Bear Form",
  [1066] = "Aquatic Form",
  [1082] = "Claw",
  [5221] = "Shred",
  [6785] = "Ravage",
  [1079] = "Rip",
  [1328618] = "Ferocious Bite",
  [1328617] = "Lacerate",
  [407995] = "Primal Bite",
  [5215] = "Prowl",
  [2457] = "Battle Stance",
  [71] = "Defensive Stance",
  [2458] = "Berserker Stance",
  [355] = "Taunt",
  [23922] = "Shield Slam",
  [1680] = "Whirlwind",
  [78] = "Heroic Strike",
  [1784] = "Stealth",
  [6770] = "Sap",
  [8676] = "Ambush",
  [1752] = "Sinister Strike",
  [2645] = "Ghost Wolf",
  [8143] = "Tremor Totem",
  [403] = "Lightning Bolt",
}
local TUROK = { 768, 5487, 1066, 779, 6807, 99, 1082, 5221, 1079, 1328618, 5215 }

local function envOf(known, bar)
  local set = {}
  for _, id in ipairs(known) do
    set[id] = true
  end
  return {
    level = 28,
    known = function(id) return set[id] == true end,
    spellName = function(id) return NAMES[id] end,
    formIndex = function(id)
      for i, s in ipairs(bar) do
        if s == id then return i end
      end
    end,
  }
end

local function withStanceBar(bar, fn)
  local saved = { GetNumShapeshiftForms, GetShapeshiftFormInfo, C_Spell }
  ns.TestGlobals.GetNumShapeshiftForms = function() return #bar end
  ns.TestGlobals.GetShapeshiftFormInfo = function(i) return "icon", false, true, bar[i] end
  ns.TestGlobals.C_Spell = { GetSpellInfo = function(id) return NAMES[id] and { name = NAMES[id] } end }
  local ok, err = pcall(fn)
  ns.TestGlobals.GetNumShapeshiftForms, ns.TestGlobals.GetShapeshiftFormInfo, ns.TestGlobals.C_Spell =
    saved[1], saved[2], saved[3]
  if not ok then error(err, 0) end
end

local ROLES = {
  classes = {
    DRUID = {
      pages = {
        { key = "caster", page = 1 },
        { key = "cat", page = 7, spells = { 768 } },
        { key = "prowl", page = 8, spells = { 5215 } },
        { key = "bear", page = 9, spells = { 5487, 9634 } },
        { key = "moonkin", page = 10, spells = { 24858 } },
      },
    },
  },
}
local ALL_PAGES = { "caster", "cat", "prowl", "bear" }

describe("Turok, level 28 with Bear Form but no Dire Bear Form, Lacerate or Primal Bite: his Bear Form keys", function()
  it(
    "reproduces the saved bodies with no Bear branch when the stance bar's first form is not found as Bear Form",
    function()
      local env = envOf(TUROK, { 0, 1066, 768 })
      expect(CS.Resolve(ATTACK, env)).to_equal(
        "#showtooltip\n/cancelform [mod:ctrl]\n/startattack\n/cast [mod:ctrl]; [noform:3] Cat Form; [stealth] Shred; [group,nomod:alt][nogroup,mod:alt] Shred; Claw"
      )
      expect(CS.Resolve(FINISHER, env)).to_equal(
        "#showtooltip\n/startattack\n/cast [group,nomod:alt][nogroup,mod:alt] Rip; Ferocious Bite"
      )
    end
  )

  it(
    "warns that the Bear branch dropped for want of a stance index, and keeps both macros off the Bear Form bar",
    function()
      local env = envOf(TUROK, { 0, 1066, 768 })
      local attack = CS.FormBranches(ATTACK, env)
      expect(attack.dropped).to_equal({ [5487] = true, [9634] = true })
      expect(attack.warnings).to_equal({ { form = 5487, why = "no stance index" } })
      expect(CS.MacroPages(ROLES, "DRUID", env.known, ALL_PAGES, attack.dropped)).to_equal({ 1, 7, 8 })
      local plan = {
        { name = "TAUR_Attack", body = ATTACK, bar = 1, pages = ALL_PAGES },
        { name = "TAUR_Finisher", body = FINISHER, bar = 2, pages = ALL_PAGES },
      }
      expect(Layout.MacroSlots(ROLES, "DRUID", plan, env.known, CS.DroppedForms(plan, env))).to_equal({
        TAUR_Attack = { 1, 73, 85 },
        TAUR_Finisher = { 2, 74, 86 },
      })
    end
  )

  it(
    "casts Swipe with Alt, Maul and Demoralizing Roar in Bear Form once the stance bar reports Bear Form under another id",
    function()
      withStanceBar({ 5488, 1066, 768 }, function()
        expect(api.FormIndex(5487)).to_equal(1)
        expect(api.FormIndex(768)).to_equal(3)
        expect(api.FormIndex(9634)).to_equal(nil)
        local env = envOf(TUROK, {})
        env.formIndex = api.FormIndex
        expect(CS.Resolve(ATTACK, env)).to_equal(
          "#showtooltip\n/cancelform [mod:ctrl]\n/startattack\n/cast [mod:ctrl]; [form:1,mod:alt] Swipe; [form:1] Maul; [noform:3] Cat Form; [stealth] Shred; [group,nomod:alt][nogroup,mod:alt] Shred; Claw"
        )
        expect(CS.Resolve(FINISHER, env)).to_equal(
          "#showtooltip\n/startattack\n/cast [form:1] Demoralizing Roar; [group,nomod:alt][nogroup,mod:alt] Rip; Ferocious Bite"
        )
        local attack = CS.FormBranches(ATTACK, env)
        expect(attack.dropped).to_equal({})
        expect(attack.warnings).to_equal({})
        expect(CS.MacroPages(ROLES, "DRUID", env.known, ALL_PAGES, attack.dropped)).to_equal({ 1, 7, 8, 9 })
      end)
    end
  )
end)

describe("A form branch is kept, or dropped and kept off its page", function()
  local cases = {
    {
      what = "a druid without Dire Bear Form or Lacerate: Maul on the Bear branch",
      known = TUROK,
      bar = { 5487, 1066, 768 },
      body = FINISHER,
      out = "#showtooltip\n/startattack\n/cast [form:1] Demoralizing Roar; [group,nomod:alt][nogroup,mod:alt] Rip; Ferocious Bite",
      dropped = {},
      warnings = {},
    },
    {
      what = "a druid without Swipe: the Alt clause goes, the plain Bear clause still catches Alt",
      known = { 768, 5487, 6807, 1082 },
      bar = { 5487, 768 },
      body = "/cast [form:{?form:9634|5487},mod:alt] {?779}; [form:{?form:9634|5487}] {?1328617|6807}; [noform:{form:768}] {768}; {1082}",
      out = "/cast [form:1] Maul; [noform:2] Cat Form; Claw",
      dropped = {},
      warnings = {},
    },
    {
      what = "a druid with Bear Form but no Bear spell: the branch drops and warns",
      known = { 768, 5487, 1082 },
      bar = { 5487, 768 },
      body = "/cast [form:{?form:9634|5487}] {?1328617|6807}; [noform:{form:768}] {768}; {1082}",
      out = "/cast [noform:2] Cat Form; Claw",
      dropped = { [5487] = true, [9634] = true },
      warnings = { { form = 5487, why = "no spell" } },
    },
    {
      what = "a warrior without Berserker Stance: only that stance's branch drops, silently",
      known = { 2457, 71, 355, 78 },
      bar = { 2457, 71 },
      body = "/cast [form:{?form:71}] {?23922|355}; [form:{?form:2458}] {?1680}; {78}",
      out = "/cast [form:2] Taunt; Heroic Strike",
      dropped = { [2458] = true },
      warnings = {},
    },
    {
      what = "a rogue in Stealth: Ambush before Sap is learned",
      known = { 1784, 8676, 1752 },
      bar = { 1784 },
      body = "/cast [form:{?form:1784}] {?6770|8676}; {1752}",
      out = "/cast [form:1] Ambush; Sinister Strike",
      dropped = {},
      warnings = {},
    },
    {
      what = "a rogue whose stance bar lacks Stealth: the branch drops and warns",
      known = { 1784, 8676, 1752 },
      bar = {},
      body = "/cast [form:{?form:1784}] {?6770|8676}; {1752}",
      out = "/cast Sinister Strike",
      dropped = { [1784] = true },
      warnings = { { form = 1784, why = "no stance index" } },
    },
    {
      what = "a shaman in Ghost Wolf without its spell",
      known = { 2645, 403 },
      bar = { 2645 },
      body = "/cast [form:{?form:2645}] {?8143}; {403}",
      out = "/cast Lightning Bolt",
      dropped = { [2645] = true },
      warnings = { { form = 2645, why = "no spell" } },
    },
  }
  for _, c in ipairs(cases) do
    it(c.what, function()
      local env = envOf(c.known, c.bar)
      expect(CS.Resolve(c.body, env)).to_equal(c.out)
      local branches = CS.FormBranches(c.body, env)
      expect(branches.dropped).to_equal(c.dropped)
      expect(branches.warnings).to_equal(c.warnings)
    end)
  end

  it("lists the dropped forms on each wanted macro", function()
    local wanted = CS.Wanted(
      { { name = "TAUR_Attack", learnedAt = 20, body = ATTACK, bar = 1, pages = ALL_PAGES } },
      envOf(TUROK, { 0, 1066, 768 })
    )
    expect(wanted[1].dropped).to_equal({ [5487] = true, [9634] = true })
    expect(wanted[1].warnings).to_equal({ { form = 5487, why = "no stance index" } })
  end)
end)
