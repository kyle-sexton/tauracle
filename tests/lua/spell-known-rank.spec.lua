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

local NAMES = {
  [6807] = "Maul",
  [6808] = "Maul",
  [6809] = "Maul",
  [779] = "Swipe",
  [780] = "Swipe",
  [99] = "Demoralizing Roar",
  [1735] = "Demoralizing Roar",
  [8998] = "Cower",
  [5209] = "Challenging Roar",
  [5487] = "Bear Form",
  [9634] = "Dire Bear Form",
  [768] = "Cat Form",
  [1066] = "Aquatic Form",
  [1082] = "Claw",
  [5221] = "Shred",
  [6785] = "Ravage",
  [1079] = "Rip",
  [1328618] = "Ferocious Bite",
  [1328617] = "Lacerate",
  [407995] = "Primal Bite",
  [5215] = "Prowl",
  [78] = "Heroic Strike",
  [284] = "Heroic Strike",
  [2457] = "Battle Stance",
  [1752] = "Sinister Strike",
  [1757] = "Sinister Strike",
  [403] = "Lightning Bolt",
  [529] = "Lightning Bolt",
  [548] = "Lightning Bolt",
  [20580] = "Shadowmeld",
}

local function withBook(book, hidden, fn)
  local saved = { C_SpellBook, C_Spell, Enum, GetTime }
  local inBook = {}
  for _, id in ipairs(book) do
    inBook[id] = true
  end
  ns.TestGlobals.Enum = { SpellBookSpellBank = { Player = 0 }, SpellBookItemType = { Spell = 1 } }
  ns.TestGlobals.C_SpellBook = {
    GetNumSpellBookSkillLines = function() return 1 end,
    GetSpellBookSkillLineInfo = function() return { itemIndexOffset = 0, numSpellBookItems = #book } end,
    GetSpellBookItemType = function(slot) return 1, book[slot], book[slot] end,
    GetSpellBookItemName = function(slot) return NAMES[book[slot]] end,
    IsSpellBookItemPassive = function() return false end,
    IsSpellKnown = function(id) return inBook[id] == true or (hidden or {})[id] == true end,
  }
  ns.TestGlobals.C_Spell = { GetSpellInfo = function(id) return NAMES[id] and { name = NAMES[id] } end }
  ns.TestGlobals.GetTime = nil
  local ok, err = pcall(fn)
  ns.TestGlobals.C_SpellBook, ns.TestGlobals.C_Spell, ns.TestGlobals.Enum, ns.TestGlobals.GetTime =
    saved[1], saved[2], saved[3], saved[4]
  if not ok then error(err, 0) end
end

local CASES = {
  { what = "druid Maul known at the listed rank", book = { 6807 }, id = 6807, known = true, top = 6807 },
  {
    what = "druid Maul known at a higher rank only (Turok at 28)",
    book = { 6809 },
    id = 6807,
    known = true,
    top = 6809,
  },
  { what = "druid Maul known at a lower rank only", book = { 6807 }, id = 6809, known = true, top = 6807 },
  { what = "druid Maul with two ranks in the book", book = { 6807, 6808 }, id = 6807, known = true, top = 6808 },
  { what = "druid Swipe outranked", book = { 780 }, id = 779, known = true, top = 780 },
  { what = "druid Demoralizing Roar outranked", book = { 1735 }, id = 99, known = true, top = 1735 },
  { what = "druid Cower not trained", book = { 6809, 780 }, id = 8998, known = false },
  { what = "druid Bear Form, a form spell", book = { 768, 5487 }, id = 5487, known = true, top = 5487 },
  {
    what = "druid Dire Bear Form, another form's name, with Bear Form only",
    book = { 5487 },
    id = 9634,
    known = false,
  },
  { what = "warrior Heroic Strike outranked", book = { 284, 2457 }, id = 78, known = true, top = 284 },
  { what = "warrior Battle Stance, a stance", book = { 284, 2457 }, id = 2457, known = true, top = 2457 },
  { what = "rogue Sinister Strike outranked", book = { 1757 }, id = 1752, known = true, top = 1757 },
  {
    what = "shaman Lightning Bolt with three ranks listed",
    book = { 403, 529, 548 },
    id = 403,
    known = true,
    top = 548,
  },
  { what = "shaman Lightning Bolt unknown to a druid", book = { 6809 }, id = 403, known = false },
  {
    what = "a racial known to IsSpellKnown with no book entry",
    book = {},
    hidden = { [20580] = true },
    id = 20580,
    known = true,
    top = 20580,
  },
  { what = "no id", book = { 6809 }, id = nil, known = false },
}

describe(
  "ClientApi.KnowsSpell over Forever spell ids (data/forever wowhead-list): known at any rank, with the highest rank learned",
  function()
    for _, c in ipairs(CASES) do
      it(c.what, function()
        withBook(c.book, c.hidden, function()
          local known, top = api.KnowsSpell(c.id)
          expect(known).to_equal(c.known)
          expect(top).to_equal(c.top)
        end)
      end)
    end
  end
)

local ATTACK =
  "#showtooltip\n/cancelform [mod:ctrl]\n/startattack\n/cast [mod:ctrl]; [form:{?form:9634|5487},mod:alt] {?779}; [form:{?form:9634|5487}] {?1328617|6807}; [noform:{form:768}] {768}; [stealth] {6785|5221|1082}; [group,nomod:alt][nogroup,mod:alt] {5221|1082}; {1082}"
local FINISHER =
  "#showtooltip\n/startattack\n/cast [form:{?form:9634|5487}] {?407995|99}; [group,nomod:alt][nogroup,mod:alt] {1079}; {1328618|1079}"
local TUROK_BOOK = { 768, 5487, 1066, 780, 6809, 1735, 1082, 5221, 1079, 1328618, 5215 }

describe("Turok at 28 (Maul 6809, Swipe 780, Demoralizing Roar 1735 in the book): his Bear Form branches", function()
  it("keep Maul, Swipe and Demoralizing Roar in Bear Form when the macros check spells with KnowsSpell", function()
    withBook(TUROK_BOOK, nil, function()
      local env = {
        level = 28,
        known = api.KnowsSpell,
        spellName = api.SpellName,
        formIndex = function(id) return ({ [5487] = 1, [1066] = 2, [768] = 3 })[id] end,
      }
      expect(CS.Resolve(ATTACK, env)).to_equal(
        "#showtooltip\n/cancelform [mod:ctrl]\n/startattack\n/cast [mod:ctrl]; [form:1,mod:alt] Swipe; [form:1] Maul; [noform:3] Cat Form; [stealth] Shred; [group,nomod:alt][nogroup,mod:alt] Shred; Claw"
      )
      expect(CS.Resolve(FINISHER, env)).to_equal(
        "#showtooltip\n/startattack\n/cast [form:1] Demoralizing Roar; [group,nomod:alt][nogroup,mod:alt] Rip; Ferocious Bite"
      )
      local plan = {
        { name = "TAUR_Attack", body = ATTACK, bar = 1, pages = { "caster", "cat", "prowl", "bear" } },
        { name = "TAUR_Finisher", body = FINISHER, bar = 2, pages = { "caster", "cat", "prowl", "bear" } },
      }
      expect(CS.DroppedForms(plan, env)).to_equal({ TAUR_Attack = {}, TAUR_Finisher = {} })
      local roles = {
        classes = {
          DRUID = {
            pages = {
              { key = "caster", page = 1 },
              { key = "cat", page = 7, spells = { 768 } },
              { key = "prowl", page = 8, spells = { 5215 } },
              { key = "bear", page = 9, spells = { 5487, 9634 } },
            },
          },
        },
      }
      expect(Layout.MacroSlots(roles, "DRUID", plan, api.KnowsSpell, CS.DroppedForms(plan, env))).to_equal({
        TAUR_Attack = { 1, 73, 85, 97 },
        TAUR_Finisher = { 2, 74, 86, 98 },
      })
    end)
  end)
end)
