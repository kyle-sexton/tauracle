-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua

local ns = __addon_ns
local Port = ns.RoutePort
local ctx = { class = "DRUID", race = "Tauren", faction = "Horde", level = 28, game = "FOREVER" }
local HELD, SAFE, GREY_BY_THEN, FOR_GOOD = 1131, 1132, 1104, 5147
local LEVEL = { [HELD] = 30, [GREY_BY_THEN] = 30, [FOR_GOOD] = 29 }

local function stateWith(log, complete, held)
  local s = {}
  s.Done = function() return false end
  s.InLog = function(_, q) return log[q] == true end
  s.Complete = function(_, q) return complete[q] == true end
  s.Objective = function() return false end
  s.Objectives = function() return 1 end
  s.Level = function() return 28 end
  s.Xp = function() return 0, 1000 end
  s.Held = function(_, q) return held[q] end
  s.GreyAt = function(_, q, level) return LEVEL[q] ~= nil and LEVEL[q] < level - 7 end
  return s
end

local function el(kind, q) return { kind = kind, questId = q } end

describe("A quest the threat check holds (Survival Threat.Quest)", function()
  local CASES = {
    { "its objectives, in the log, unfinished: left as threat", el("complete", HELD), { [HELD] = true }, {}, nil, "threat" },
    { "its turn-in, not ready: left as threat", el("turnin", HELD), { [HELD] = true }, {}, nil, "threat" },
    { "its turn-in once finished: open", el("turnin", HELD), { [HELD] = true }, { [HELD] = true }, "open", nil },
    { "its accept, held until before it turns grey: open (taking it costs nothing)", el("accept", HELD), {}, {}, "open", nil },
    { "its accept, held until it is grey: left as threat", el("accept", GREY_BY_THEN), {}, {}, nil, "threat" },
    { "its accept, held with no level that frees it: left as threat", el("accept", FOR_GOOD), {}, {}, nil, "threat" },
    { "a quest not held: its objectives open", el("complete", SAFE), { [SAFE] = true }, {}, "open", nil },
  }
  for _, c in ipairs(CASES) do
    it(c[1], function()
      local status, why = Port.Element(c[2], ctx, stateWith(c[3], c[4], { [HELD] = 32, [GREY_BY_THEN] = 38, [FOR_GOOD] = true }))
      expect({ status or "nil", why or "nil" }).to_equal({ c[5] or "nil", c[6] or "nil" })
    end)
  end

  it("the walk passes the held step and its waiting turn-in, naming them threat, and stops at the next open step", function()
    local steps = {
      { id = "g#1", guide = "g", elements = { el("complete", HELD) }, guards = {}, warnings = {} },
      { id = "g#2", guide = "g", elements = { el("turnin", HELD) }, guards = {}, warnings = {} },
      { id = "g#3", guide = "g", elements = { el("complete", SAFE) }, guards = {}, warnings = {} },
    }
    local st = stateWith({ [HELD] = true, [SAFE] = true }, {}, { [HELD] = 32 })
    local step, position, _, skipped = Port.Current(steps, ctx, st)
    expect({ step.id, position }).to_equal({ "g#3", 3 })
    expect(skipped).to_equal({ { position = 1, id = "g#1", why = "threat" }, { position = 2, id = "g#2", why = "threat" } })
    local unheld = stateWith({ [HELD] = true, [SAFE] = true }, {}, {})
    expect((Port.Current(steps, ctx, unheld)).id).to_equal("g#1")
  end)
end)
