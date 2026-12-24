-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Spellbook.lua
-- loads: addon/Tauracle/Features/Window/Models.lua
-- loads: addon/Tauracle/Features/Training/Spellbook.lua
-- loads: tests/lua/support/Globals.lua

local ns = __addon_ns
local S = ns.TrainingSpellbook
local M = ns.WindowModels
local api = ns.ClientApi

local function names(list)
  local out = {}
  for i, s in ipairs(list) do
    out[i] = s.name
  end
  return out
end

local function bars(slots)
  return function(slot) return slots[slot] end
end

local function withBars(book, actionAt, stance, fn)
  local bookSpells, slotAction, stanceSpells = api.BookSpells, api.ActionAt, api.StanceSpells
  api.BookSpells, api.ActionAt, api.StanceSpells = function() return book end, actionAt, function() return stance end
  local ok, err = pcall(fn)
  api.BookSpells, api.ActionAt, api.StanceSpells = bookSpells, slotAction, stanceSpells
  if not ok then error(err, 0) end
end

describe("Spells not on the bars", function()
  local book = {
    { id = 1, name = "Wrath" },
    { id = 2, name = "Moonfire" },
    { id = 3, name = "Thorns" },
    { id = 4, name = "Nature's Grace", passive = true },
    { id = 5, name = "Rejuvenation" },
    { id = 6, name = "Cat Form" },
  }

  it("lists the active spells no slot holds, in book order, and leaves out passive ones", function()
    local unplaced = S.Unplaced(book, bars({ [1] = { kind = "spell", id = 1, name = "Wrath" } }), {})
    expect(names(unplaced)).to_equal({ "Moonfire", "Thorns", "Rejuvenation", "Cat Form" })
    expect(unplaced[1]).to_equal({ id = 2, name = "Moonfire" })
  end)

  it("matches a slot by name, so a lower rank on the bar places the rank the book shows", function()
    local unplaced = S.Unplaced(book, bars({ [61] = { kind = "spell", id = 8921, name = "Moonfire" } }), {})
    expect(names(unplaced)).to_equal({ "Wrath", "Thorns", "Rejuvenation", "Cat Form" })
  end)

  it(
    "places a spell only by its own button: a macro, even a TAUR one that casts it, an item or an empty slot places nothing",
    function()
      local slots = {
        [2] = { kind = "macro", name = "My Heal" },
        [3] = { kind = "item", id = 5, name = "Rejuvenation" },
        [4] = { kind = "macro", name = "TAUR_Attack" },
      }
      local unplaced = S.Unplaced(book, bars(slots))
      expect(names(unplaced)).to_equal({ "Wrath", "Moonfire", "Thorns", "Rejuvenation", "Cat Form" })
    end
  )

  it("names each spell once, and none when every one is placed", function()
    local twice = { { id = 1, name = "Wrath" }, { id = 9, name = "Wrath" } }
    expect(names(S.Unplaced(twice, bars({}), {}))).to_equal({ "Wrath" })
    expect(S.Unplaced(twice, bars({ [7] = { kind = "spell", id = 9, name = "Wrath" } }), {})).to_equal({})
  end)

  it(
    "reads the bars and the book without the plan's macros: a spell a TAUR macro casts and no button holds is listed",
    function()
      local plan, unplaced = ns.Plan, nil
      ns.Facade:Register("CombatSetup", { Covered = function() return { Wrath = true, Moonfire = true } end })
      ns.Plan = { Get = function() return { macros = {} } end }
      withBars(book, bars({ [1] = { kind = "macro", name = "TAUR_Attack" } }), {}, function() unplaced = S.Read() end)
      ns.Plan = plan
      expect(names(unplaced)).to_equal({ "Wrath", "Moonfire", "Thorns", "Rejuvenation", "Cat Form" })
    end
  )

  it("counts a form or stance on the stance bar as placed, by id or by name", function()
    local stance = { { id = 768, name = "Cat Form" }, { id = 71, name = "Defensive Stance" } }
    local forms = {
      { id = 1, name = "Wrath" },
      { id = 768, name = "Cat Form" },
      { id = 71, name = "Defensive Stance" },
      { id = 9634, name = "Dire Bear Form" },
    }
    expect(names(S.Unplaced(forms, bars({}), { stance = stance }))).to_equal({ "Wrath", "Dire Bear Form" })
    expect(names(S.Unplaced({ { id = 99, name = "Cat Form" } }, bars({}), { stance = stance }))).to_equal({})
  end)

  it(
    "lists a racial or profession spell of the General line no bar holds, never Attack or the rest of the line",
    function()
      local general = {
        { id = 6603, name = "Attack", general = true },
        { id = 20549, name = "War Stomp", general = true },
        { id = 2550, name = "Cooking", general = true },
        { id = 668, name = "Language Orcish", general = true, passive = true },
        { id = 5019, name = "Shoot", general = true },
        { id = 1, name = "Wrath" },
      }
      local keep = { ["War Stomp"] = true, Cooking = true }
      expect(names(S.Unplaced(general, bars({ [26] = { kind = "spell", name = "Cooking" } }), { general = keep }))).to_equal({
        "War Stomp",
        "Wrath",
      })
      expect(names(S.Unplaced(general, bars({}), {}))).to_equal({ "Wrath" })
    end
  )

  it("reads the stance bar, and the General line's racials and professions from the plan's bar roles", function()
    local general = {
      { id = 6603, name = "Attack", general = true },
      { id = 20549, name = "War Stomp", general = true },
      { id = 18248, name = "Fishing", general = true },
      { id = 768, name = "Cat Form" },
      { id = 1, name = "Wrath" },
    }
    local plan, unplaced, without = ns.GeneratedPlan, nil, nil
    ns.GeneratedPlan = {
      barRoles = {
        shared = { roles = { shared = { spells = { "War Stomp" } }, profession = { spells = { "Fishing" } } } },
      },
    }
    withBars(general, bars({}), { { id = 768, name = "Cat Form" } }, function()
      unplaced = S.Read()
      ns.GeneratedPlan = nil
      without = S.Read()
    end)
    ns.GeneratedPlan = plan
    expect(names(unplaced)).to_equal({ "War Stomp", "Fishing", "Wrath" })
    expect(names(without)).to_equal({ "Wrath" })
  end)

  it("reads all 120 slots", function()
    local seen = 0
    S.Unplaced(book, function(slot) seen = math.max(seen, slot) end, {})
    expect(seen).to_equal(120)
  end)

  it(
    "gives a name set for the spellbook's marks",
    function() expect(S.NameSet({ { id = 2, name = "Moonfire" } })).to_equal({ Moonfire = true }) end
  )
end)

describe("Which spellbook page Tauracle adds", function()
  it("adds a tab to a paged spellbook, a button to any other, and nothing when off or when no book is found", function()
    expect(S.Path({ on = true, book = true, paged = true })).to_equal("tab")
    expect(S.Path({ on = true, book = true, paged = false })).to_equal("button")
    expect(S.Path({ on = true, book = false })).to_equal("none")
    expect(S.Path({ on = false, book = true, paged = true })).to_equal("none")
  end)
end)

describe("The spell list in the window and the spellbook", function()
  local list = {
    level = 10,
    total = "3s",
    groups = {
      {
        id = "now",
        title = "Available Now",
        rows = {
          {
            spellId = 5232,
            name = "Mark of the Wild",
            subtext = "Rank 2",
            level = 10,
            cost = 300,
            price = "3s",
            notes = {},
          },
        },
      },
    },
  }
  local unplaced = { { id = 2, name = "Moonfire" }, { id = 3, name = "Thorns" } }

  it("says which spells are not on the bars under the spell list, and says nothing when every one is", function()
    local sections = M.SpellList(list, unplaced)
    expect(sections[#sections]).to_equal({ title = "Your bars", lines = { "Not on your bars: Moonfire, Thorns." } })
    expect(#M.SpellList(list, {})).to_equal(2)
    expect(#M.SpellList(list)).to_equal(2)
  end)

  it("draws the window's Training tab from the same sections, ahead of the extras and the talent plan", function()
    local window = M.Training({ { title = "Weapon skills", lines = { "Staves" } } }, {}, 0, nil, list, unplaced)
    local shared = M.SpellList(list, unplaced)
    for i, s in ipairs(shared) do
      expect(window[i]).to_equal(s)
    end
    expect(window[#shared + 1].title).to_equal("Weapon skills")
  end)

  it("gives the spellbook page the same sections and a footer naming its clicks", function()
    local page = M.SpellbookPage(list, unplaced)
    local shared = M.SpellList(list, unplaced)
    for i, s in ipairs(shared) do
      expect(page[i]).to_equal(s)
    end
    expect(page[#shared + 1]).to_equal({
      lines = {
        "Hover a spell for details; Shift-click to link it; right-click to ignore it; click a trainer spell to point the arrow at your trainer, a quest spell for its map. A glow in the spellbook marks a spell not on your bars.",
      },
    })
  end)
end)

describe("The spellbook's spells as ClientApi reads them", function()
  it(
    "lists the learned spells, the General line's marked general, skipping hidden and off-spec lines and spells to come",
    function()
      ns.TestGlobals.Enum = { SpellBookSpellBank = { Player = 0 }, SpellBookItemType = { Spell = 1, FutureSpell = 2 } }
      local lines = {
        { itemIndexOffset = 0, numSpellBookItems = 1 },
        { itemIndexOffset = 1, numSpellBookItems = 3 },
        { itemIndexOffset = 4, numSpellBookItems = 1, offSpecID = 7 },
        { itemIndexOffset = 5, numSpellBookItems = 1, shouldHide = true },
      }
      local items = {
        { 1, 6603, "Attack" },
        { 1, 5176, "Wrath" },
        { 2, 8921, "Moonfire" },
        { 1, 16814, "Nature's Grace", true },
        { 1, 1, "Off" },
        { 1, 2, "Hidden" },
      }
      ns.TestGlobals.C_SpellBook = {
        GetNumSpellBookSkillLines = function() return #lines end,
        GetSpellBookSkillLineInfo = function(i) return lines[i] end,
        GetSpellBookItemType = function(slot) return items[slot][1], items[slot][2], items[slot][2] end,
        GetSpellBookItemName = function(slot) return items[slot][3] end,
        IsSpellBookItemPassive = function(slot) return items[slot][4] == true end,
      }
      expect(ns.ClientApi.BookSpells()).to_equal({
        { id = 6603, name = "Attack", passive = false, general = true },
        { id = 5176, name = "Wrath", passive = false },
        { id = 16814, name = "Nature's Grace", passive = true },
      })
      ns.TestGlobals.C_SpellBook, ns.TestGlobals.Enum = nil, nil
    end
  )

  it("lists the spells of the stance bar's forms and stances, none without the calls", function()
    local forms = { { "icon", false, true, 768 }, { "icon", true, true, 5487 } }
    ns.TestGlobals.GetNumShapeshiftForms = function() return #forms end
    ns.TestGlobals.GetShapeshiftFormInfo = function(i)
      local f = forms[i]
      return f[1], f[2], f[3], f[4]
    end
    local spellName = ns.ClientApi.SpellName
    ns.ClientApi.SpellName = function(id) return ({ [768] = "Cat Form", [5487] = "Bear Form" })[id] end
    expect(ns.ClientApi.StanceSpells()).to_equal({ { id = 768, name = "Cat Form" }, { id = 5487, name = "Bear Form" } })
    ns.TestGlobals.GetNumShapeshiftForms, ns.TestGlobals.GetShapeshiftFormInfo = nil, nil
    expect(ns.ClientApi.StanceSpells()).to_equal({})
    ns.ClientApi.SpellName = spellName
  end)
end)
