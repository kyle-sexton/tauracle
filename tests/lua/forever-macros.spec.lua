-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Features/CombatSetup/Service.lua
-- json: data/research/bar-roles.json __roles
-- json: data/research/shared-macros.json __shared
-- json: data/research/warrior-arms.json __warrior
-- json: data/research/hunter-survival.json __hunter

-- The Forever bar research's macros, as tools/plan.mjs writes them (an item token's @key list replaced by its ids) and
-- as combat setup resolves them for a character's spells and bags.
local CS = __addon_ns.Facade.CombatSetup

local function expand(body)
  return (
    string.gsub(
      body,
      "{(%??)(%a+):@(%w+)%.?(%w*)}",
      function(optional, kind, key, list)
        return "{"
          .. optional
          .. kind
          .. ":"
          .. table.concat(__roles.items[key][list ~= "" and list or "ids"], "|")
          .. "}"
      end
    )
  )
end

local function macro(list, name)
  for _, m in ipairs(list) do
    if m.name == name then
      local copy = {}
      for k, v in pairs(m) do
        copy[k] = v
      end
      copy.body = expand(m.body)
      return copy
    end
  end
end

local NAMES = {
  [72] = "Shield Bash",
  [2458] = "Berserker Stance",
  [6552] = "Pummel",
  [3045] = "Rapid Fire",
  [20572] = "Blood Fury",
  [1259799] = "Elune's Light",
  [20554] = "Berserking",
  [2383] = "Find Herbs",
  [2580] = "Find Minerals",
  [43308] = "Find Fish",
  [7620] = "Fishing",
}
local ITEMS = {
  [9421] = "Major Healthstone",
  [929] = "Healing Potion",
  [279981] = "Basic Campfire Kit",
  [279961] = "Journeyman Campfire Kit",
  [6256] = "Fishing Pole",
}

local TEXT = { [929] = "Restores 350 to 450 health." }
local function env(level, spells, bags)
  local known, held, items = {}, {}, {}
  for _, id in ipairs(spells) do
    known[id] = true
  end
  for _, id in ipairs(bags) do
    held[id] = 1
    items[#items + 1] = { id = id, name = ITEMS[id], minLevel = 1, text = TEXT[id] }
  end
  return {
    level = level,
    known = function(id) return known[id] == true end,
    spellName = function(id) return NAMES[id] end,
    formIndex = function() return nil end,
    itemCount = function(id) return held[id] or 0 end,
    itemName = function(id) return ITEMS[id] end,
    consumables = function() return items end,
  }
end

local function resolve(m, e)
  local wanted, skipped = CS.Wanted({ m }, e)
  if wanted[1] then return wanted[1].body end
  return "skipped: " .. skipped[1].reason
end

describe("Forever macros, resolved", function()
  it(
    "TAUR_Panic uses a healthstone and the healing potion on a press",
    function()
      expect(resolve(macro(__shared.macros, "TAUR_Panic"), env(30, {}, { 9421, 929 }))).to_equal(
        "/use [nomod:shift] Major Healthstone\n/use [nomod:shift] Healing Potion"
      )
    end
  )

  it(
    "TAUR_Panic keeps the healthstone line alone when the bags hold no potion",
    function()
      expect(resolve(macro(__shared.macros, "TAUR_Panic"), env(30, {}, { 9421 }))).to_equal(
        "/use [nomod:shift] Major Healthstone"
      )
    end
  )

  it("TAUR_Track falls back to the tracking the character has on every modifier", function()
    expect(resolve(macro(__shared.macros, "TAUR_Track"), env(10, { 2580 }, {}))).to_equal(
      "#showtooltip\n/cast [mod:ctrl] Find Minerals; [mod:shift] Find Minerals; Find Minerals"
    )
    expect(resolve(macro(__shared.macros, "TAUR_Track"), env(10, { 2383, 2580, 43308 }, {}))).to_equal(
      "#showtooltip\n/cast [mod:ctrl] Find Fish; [mod:shift] Find Minerals; Find Herbs"
    )
  end)

  it(
    "TAUR_Track is not made without a gathering tracking",
    function() expect(resolve(macro(__shared.macros, "TAUR_Track"), env(10, {}, {}))).to_equal("skipped: no name 43308") end
  )

  it(
    "TAUR_Camp uses the Journeyman kit ahead of the Basic one",
    function()
      expect(resolve(macro(__shared.macros, "TAUR_Camp"), env(20, {}, { 279981, 279961 }))).to_equal(
        "#showtooltip\n/use Journeyman Campfire Kit"
      )
    end
  )

  it(
    "TAUR_Fish equips the pole in the bags and casts Fishing",
    function()
      expect(resolve(macro(__shared.macros, "TAUR_Fish"), env(10, { 7620 }, { 6256 }))).to_equal(
        "#showtooltip Fishing\n/equip [noequipped:Fishing Poles] Fishing Pole\n/cast Fishing"
      )
    end
  )

  it(
    "TAUR_Bandage is not made with no bandage in the bags",
    function()
      expect(resolve(macro(__shared.macros, "TAUR_Bandage"), env(10, {}, {}))).to_equal("skipped: nothing to use")
    end
  )

  it("TAUR_Interrupt works from 12 with Shield Bash alone, each choice falling back to it", function()
    expect(resolve(macro(__warrior.macros, "TAUR_Interrupt"), env(12, { 72 }, {}))).to_equal(
      "#showtooltip\n/cast [equipped:Shields,stance:1/2] Shield Bash; [stance:1/2] Shield Bash; [stance:3] Shield Bash"
    )
    expect(resolve(macro(__warrior.macros, "TAUR_Interrupt"), env(38, { 72, 2458, 6552 }, {}))).to_equal(
      "#showtooltip\n/cast [equipped:Shields,stance:1/2] Shield Bash; [stance:1/2] Berserker Stance; [stance:3] Pummel"
    )
  end)

  it(
    "TAUR_Burst adds the racial the character has and drops the others",
    function()
      expect(resolve(macro(__hunter.macros, "TAUR_Burst"), env(26, { 3045, 20572 }, {}))).to_equal(
        "#showtooltip Rapid Fire\n/cast Rapid Fire\n/cast Blood Fury"
      )
    end
  )
end)
