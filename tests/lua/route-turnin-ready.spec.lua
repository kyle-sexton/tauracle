-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua

local ns = __addon_ns
local Port = ns.RoutePort

local Q, OTHER = 1131, 4767
local ctx = { class = "DRUID", race = "Tauren", faction = "Horde", level = 28, game = "FOREVER", variant = "standard" }
local look = { greenRange = 7, level = function() return 30 end }

local function stateOf(case)
  return {
    Done = function() return false end,
    InLog = function(_, q) return case.inLog == true and q == Q end,
    Complete = function(_, q) return case.complete == true and q == Q end,
    Objective = function(_, q, i) return q == Q and case.objectives ~= nil and case.objectives[i] == true end,
    Objectives = case.objectives and function(_, q) return q == Q and #case.objectives or nil end or nil,
    Level = function() return 28 end,
    Xp = function() return 0, 1000 end,
  }
end

local function step(id, elements, extra)
  local s = { id = id, elements = elements, guards = {}, warnings = {} }
  for k, v in pairs(extra or {}) do
    s[k] = v
  end
  return s
end

local function turnin() return step("turnin", { { kind = "turnin", questId = Q } }) end

local CASES = {
  { name = "objectives incomplete (0/1, not complete)", inLog = true, objectives = { false }, ready = false },
  { name = "one of two objectives finished", inLog = true, objectives = { false, true }, ready = false },
  { name = "every objective finished", inLog = true, objectives = { true, true }, ready = true },
  { name = "the game marks it complete", inLog = true, complete = true, objectives = { false }, ready = true },
  { name = "no objectives in the live log", inLog = true, objectives = {}, ready = true },
  { name = "objective data missing, not complete", inLog = true, ready = false },
  { name = "objective data missing, complete", inLog = true, complete = true, ready = true },
  { name = "quest not in the log", inLog = false, objectives = { true }, ready = false },
}

describe(
  "Route turn-ins (Steelsnap 0/1, owner report 2026-12-04): offered only when the quest is ready to hand in",
  function()
    for _, case in ipairs(CASES) do
      local st = stateOf(case)

      it(
        "Realign, " .. case.name .. (case.ready and ": lands on the turn-in" or ": never lands on the turn-in"),
        function()
          local steps = {
            step("objective", { { kind = "complete", questId = Q, objective = 1 } }, { completewith = "turnin" }),
            step("turnin", { { kind = "turnin", questId = Q } }, { label = "turnin" }),
            step("later", { { kind = "accept", questId = OTHER } }),
          }
          local _, landed = Port.Realign(steps, ctx, st, look)
          local id = landed and landed.id
          expect(id).to_equal(case.ready and "turnin" or "later")
        end
      )

      it(
        "Realign weighing travel, "
          .. case.name
          .. (case.ready and ": the near turn-in wins" or ": the far objective wins"),
        function()
          local steps = { step("objective", { { kind = "complete", questId = Q, objective = 1 } }), turnin() }
          local weighed = {
            greenRange = 7,
            level = look.level,
            xp = function() return 1000 end,
            seconds = function(s) return s.id == "turnin" and 10 or 600 end,
          }
          local _, landed = Port.Realign(steps, ctx, st, weighed)
          local id = landed and landed.id
          expect(id).to_equal(case.ready and "turnin" or case.inLog and "objective" or nil)
        end
      )

      it(
        "the walk, "
          .. case.name
          .. (
            case.inLog and ": waits at the turn-in (RXPGuides completes it only once turned in)"
            or ": passes the turn-in"
          ),
        function()
          local steps = { turnin(), step("later", { { kind = "accept", questId = OTHER } }) }
          local first = Port.Upcoming(steps, ctx, st, 1)[1]
          expect(first and first.step.id).to_equal(case.inLog and "turnin" or "later")
        end
      )

      it(
        "the walk, a guide turn-in marked skip-if-incomplete, "
          .. case.name
          .. (case.ready and ": stops at the turn-in" or ": passes the turn-in"),
        function()
          local steps = {
            step("turnin", { { kind = "turnin", questId = Q, skipIfIncomplete = true } }),
            step("later", { { kind = "accept", questId = OTHER } }),
          }
          local first = Port.Upcoming(steps, ctx, st, 1)[1]
          expect(first and first.step.id).to_equal(case.ready and "turnin" or "later")
        end
      )

      it(
        "the turn-in highlight, " .. case.name .. (case.ready and ": the turn-in" or ": none"),
        function() expect(Port.Highlight(turnin(), ctx, st)).to_equal(case.ready and ("turnin:" .. Q .. ":") or nil) end
      )

      it("the route keeps the quest, " .. case.name, function()
        local steps = { turnin() }
        expect(Port.Ahead(steps, ctx, st, 1)[Q]).to_equal(case.inLog or nil)
      end)
    end
  end
)
