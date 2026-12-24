-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Features/CombatSetup/Service.lua

local CS = Tauracle.CombatSetup

describe("Combat setup templates", function()
  it(
    "lays a macro on its main-bar button, moving what was there (a spell it casts too) to a free side-bar slot, or not at all when none is free",
    function()
      local slots = { [1] = { kind = "spell", name = "Claw" }, [2] = { kind = "spell", name = "Rake" } }
      local env = { actionAt = function(slot) return slots[slot] end, slotsOf = function() return {} end }
      local out = CS.Layout({ { name = "TAUR_A", bar = 1 }, { name = "TAUR_B", bar = 2 } }, env)
      expect(out.places[1]).to_equal({ name = "TAUR_A", slot = 1, was = "Claw", move = 61 })
      expect(out.places[2].move).to_equal(62)
      for slot = 13, 72 do
        slots[slot] = slots[slot] or { kind = "spell", name = "Full" }
      end
      out = CS.Layout({ { name = "TAUR_A", bar = 1 }, { name = "TAUR_B", bar = 2 } }, env)
      expect(#out.places).to_equal(0)
      expect(out.unplaced[1]).to_equal({ name = "TAUR_A", slot = 1, was = "Claw" })
      expect(out.unplaced[2]).to_equal({ name = "TAUR_B", slot = 2, was = "Rake" })
      expect(#CS.Layout({ { name = "TAUR_K", bar = false, key = "BUTTON4" } }, env).places).to_equal(0)
    end
  )

  local function bars(slots, covers, formPages, slotsOf)
    return {
      actionAt = function(slot) return slots[slot] end,
      slotsOf = function(name) return (slotsOf or {})[name] or {} end,
      covers = covers,
      pagesOf = function()
        local list = { 1 }
        for _, page in ipairs(formPages or { 7, 8 }) do
          list[#list + 1] = page
        end
        return list
      end,
    }
  end
  local ATTACK, WRATH = { kind = "spell", name = "Attack" }, { kind = "spell", name = "Wrath" }
  local ON_FORMS = {
    { name = "TAUR_Attack", bar = 1, pages = { "caster", "cat", "prowl" } },
    { name = "TAUR_Finisher", bar = 2, pages = { "caster", "cat", "prowl" } },
  }

  it("never moves the same action twice: the copies after the first are dropped", function()
    local slots = { [1] = ATTACK, [73] = ATTACK, [85] = ATTACK, [2] = WRATH }
    local out = CS.Layout(ON_FORMS, bars(slots, {}))
    expect(out.places[1].move).to_equal(61)
    expect(out.places[2]).to_equal({ name = "TAUR_Attack", slot = 73, was = "Attack", drop = true, kept = 61 })
    expect(out.places[3]).to_equal({ name = "TAUR_Attack", slot = 85, was = "Attack", drop = true, kept = 61 })
    expect(out.places[4].move).to_equal(62)
  end)

  it(
    "drops an action that has a copy the player still sees, and moves one whose only copy is on another form's page",
    function()
      local out = CS.Layout({ { name = "TAUR_Finisher", bar = 2 } }, bars({ [2] = WRATH, [49] = WRATH }, {}, {}))
      expect(out.places[1]).to_equal({ name = "TAUR_Finisher", slot = 2, was = "Wrath", drop = true, kept = 49 })
      out = CS.Layout({ { name = "TAUR_Finisher", bar = 2 } }, bars({ [2] = WRATH, [98] = WRATH }, {}, {}))
      expect(out.places[1]).to_equal({ name = "TAUR_Finisher", slot = 2, was = "Wrath", move = 61 })
    end
  )

  it("moves a flyout whose side bar holds only another flyout", function()
    local slots =
      { [2] = { kind = "flyout", id = 9, name = "flyout" }, [49] = { kind = "flyout", id = 12, name = "flyout" } }
    local out = CS.Layout({ { name = "TAUR_Finisher", bar = 2 } }, bars(slots, {}, {}))
    expect(out.places[1]).to_equal({ name = "TAUR_Finisher", slot = 2, was = "flyout", move = 61 })
  end)

  it("leaves a spell a macro casts on its own buttons, clearing only the macro's own slot off its button", function()
    local FIN, RIP = { kind = "macro", name = "TAUR_Finisher" }, { kind = "spell", name = "Rip" }
    local slots = { [2] = FIN, [74] = FIN, [76] = RIP, [6] = RIP, [64] = RIP }
    local on = { TAUR_Finisher = { 2, 74 } }
    local out = CS.Layout(
      { { name = "TAUR_Finisher", bar = 2, pages = { "caster", "cat", "prowl" } } },
      bars(slots, {}, { 7 }, on)
    )
    expect(#out.places + #out.clears).to_equal(0)
    out = CS.Layout({ { name = "TAUR_Finisher", bar = 2 } }, bars(slots, {}, { 7 }, on))
    expect(out.clears).to_equal({ { name = "TAUR_Finisher", slot = 74 } })
    expect(#out.places).to_equal(0)
  end)

  it("leaves a bar macro on the slots the bar layout gives it, clearing it from any other", function()
    local BUFF = { kind = "macro", name = "TAUR_Buff" }
    local slots = { [11] = BUFF, [83] = BUFF, [95] = BUFF, [40] = BUFF }
    local env = bars(slots, {}, { 7, 8 }, { TAUR_Buff = { 11, 40, 83, 95 } })
    env.allowed = { TAUR_Buff = { 11, 83, 95, 107 } }
    local out = CS.Layout({ { name = "TAUR_Buff", bar = 11 } }, env)
    expect(out.clears).to_equal({ { name = "TAUR_Buff", slot = 40 } })
    env.allowed = nil
    out = CS.Layout({ { name = "TAUR_Buff", bar = 11 } }, env)
    expect(#out.clears).to_equal(3)
  end)
end)
