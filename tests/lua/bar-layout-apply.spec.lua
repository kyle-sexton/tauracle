-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Features/BarLayout/Service.lua
-- loads: tests/lua/support/BarLayout.lua
-- json: data/research/bar-roles.json __roles
-- json: data/research/druid-feral.json __feral
-- json: data/research/shared-macros.json __shared

local ns = __addon_ns
local Layout, TestBarLayout = ns.Facade.BarLayout, ns.TestBarLayout
local OWNER, WARRIOR_BARS, MAGE_BARS = TestBarLayout.OWNER, TestBarLayout.WARRIOR_BARS, TestBarLayout.MAGE_BARS
local parse, druid, bar = TestBarLayout.parse, TestBarLayout.druid, TestBarLayout.bar
local warriorInput, mageInput, run = TestBarLayout.warriorInput, TestBarLayout.mageInput, TestBarLayout.run
local idOf, check, record = TestBarLayout.idOf, TestBarLayout.check, TestBarLayout.record

describe("bar layout apply: the writes are the preview's list, nothing else", function()
  local cases = {
    { "Turok's druid bars", function() return druid(parse(OWNER), { [1328618] = true }) end },
    { "the owner's druid bars", function() return druid(parse(OWNER)) end },
    {
      "a warrior's stances",
      function()
        return warriorInput(WARRIOR_BARS, {
          "Battle Shout",
          "Battle Stance",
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
      end,
    },
    {
      "a warrior moving Battle Shout for Heroic Strike",
      function()
        return warriorInput(
          "73=spell:Battle Shout,74=spell:Heroic Strike,79=item:Hearthstone,80=macro:My Macro",
          { "Battle Shout", "Battle Stance", "Defensive Stance", "Heroic Strike" }
        )
      end,
    },
    { "a mage with no forms", function() return mageInput(parse(MAGE_BARS)) end },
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
    local input = warriorInput(
      "73=spell:Rend,75=spell:Heroic Strike",
      { "Battle Stance", "Defensive Stance", "Heroic Strike", "Rend" }
    )
    local result = Layout.Propose(input)
    expect(bar(result, 73)).to_equal("Heroic Strike,-,Rend,-,-,-,-,-,-,-,-,-")
    expect((check(input, result))).to_equal("ok")
  end)

  it("puts a higher rank on the same slot by clearing and placing the spell by its id", function()
    local input = {
      roles = __roles,
      class = "DRUID",
      spec = "Feral Combat",
      knownId = function(id) return id == 768 end,
      actions = { [3] = { kind = "spell", id = 8921, name = "Moonfire" } },
      known = { { name = "Moonfire", id = 8924 } },
      macros = {},
      plan = {},
      casts = {},
    }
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
    local _, stuck = Layout.Steps({
      {
        slot = 4,
        from = { kind = "flyout", id = 9, name = "flyout" },
        to = { kind = "spell", name = "Wrath", id = 5176 },
      },
    })
    expect(stuck).to_equal({ 4 })
  end)
end)

describe("bar layout apply: a druid's Cat Form page, as the live preview listed it", function()
  local bars = parse(OWNER)
  bars[75], bars[76] = nil, nil
  local input = druid(bars, { [1328618] = true, [1822] = true, [5221] = true })
  local result = Layout.Propose(input)

  it(
    "lists 1 TAUR_Attack, 2 TAUR_Finisher, 3 Rake, 4 Faerie Fire, 5 Prowl, 6 Shred, 7 Claw, 8 Ferocious Bite",
    function()
      expect(bar(result, 73)).to_equal(
        "TAUR_Attack,TAUR_Finisher,Rake,Faerie Fire,Prowl,Shred,Claw,Ferocious Bite,-,-,-,-"
      )
    end
  )

  it("writes exactly that: Rake, Shred, Claw and Ferocious Bite placed, nothing else written", function()
    local status, after, ops = check(input, result)
    expect(status).to_equal("ok")
    local cat = {}
    for _, op in ipairs(ops) do
      if op.slot and op.slot >= 73 and op.slot <= 84 then
        cat[#cat + 1] = op.op .. ":" .. op.slot .. ":" .. tostring(op.action and op.action.name)
      end
    end
    expect(cat).to_equal({ "place:75:Rake", "place:78:Shred", "place:79:Claw", "place:80:Ferocious Bite" })
    for _, slot in ipairs({ 73, 74, 77 }) do
      expect(after[slot]).to_equal(bars[slot])
    end
  end)
end)

describe("bar layout undo", function()
  local input = warriorInput(
    "73=spell:Battle Shout,74=spell:Heroic Strike,79=item:Hearthstone,80=macro:My Macro,85=spell:Rend",
    { "Battle Shout", "Battle Stance", "Defensive Stance", "Heroic Strike", "Rend" }
  )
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
    for slot = 1, 120 do
      expect(Layout.Same(u.bars[slot], input.actions[slot])).to_equal(true)
    end
    for slot in pairs(u.touched) do
      expect(u.record.before[slot] ~= nil or u.record.after[slot] ~= nil).to_equal(true)
    end
  end)

  it("leaves a slot you changed since, keeps on the bars what it held, and puts back the rest", function()
    expect(after[78].name).to_equal("Battle Shout")
    local now = {}
    for slot = 1, 120 do
      now[slot] = after[slot]
    end
    now[73] = { kind = "spell", name = "Charge" }
    local u = undo(now)
    expect(u.changed).to_equal({ 73 })
    expect(u.kept).to_equal({ 78, 90 })
    expect(#u.broken + #u.stuck).to_equal(0)
    expect(u.bars[73].name).to_equal("Charge")
    expect(u.bars[78].name).to_equal("Battle Shout")
    expect(u.touched[73]).to_equal(nil)
    for _, slot in ipairs({ 74, 85, 87 }) do
      expect(Layout.Same(u.bars[slot], input.actions[slot])).to_equal(true)
    end
  end)
end)
