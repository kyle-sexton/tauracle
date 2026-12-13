-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Display/RouteLine.lua

local ns = __addon_ns
local RouteLine = ns.RouteLine
local DIM = "|cff9d9d9d"

-- Stonetalon, step 11: Cycle of Rebirth (1) is in the log with Gaea Seed 0/10; Gerenzo Wrenchwhistle (2) waits on Further
-- Instructions (3); quest 5 is closed by quest 4, taken instead; quest 6 waits on quest 3 too.
local names = { [1] = "Cycle of Rebirth", [2] = "Gerenzo Wrenchwhistle", [3] = "Further Instructions", [4] = "Jin'Zil's Forest Magic",
  [5] = "Ziz Fizziks", [6] = "Elemental War" }
local function look(waits, inLog)
  return {
    status = function(e)
      if e.kind == "complete" then return "open" end
      return waits[e.questId] and "unavailable" or "open"
    end,
    xp = function() return nil end,
    name = function(q) return names[q] end,
    waits = function(q) return waits[q] end,
    inLog = function(q) return inLog[q] == true end,
    objectives = function(q) return q == 1 and 1 or 0 end,
    progress = function(q, i) if q == 1 and i == 1 then return "Gaea Seed: 0/10", 0, 10 end end,
  }
end

local GUIDE = "Loot Gaea Seeds as you pass through the lake and around the lake."
local SEEDS = { kind = "complete", questId = 1 }
local GERENZO = { kind = "accept", questId = 2, text = "Accept Gerenzo Wrenchwhistle" }
local ZIZ = { kind = "accept", questId = 5, text = "Accept Ziz Fizziks" }
local WAR = { kind = "accept", questId = 6, text = "Accept Elemental War" }
local NEEDS = "Gerenzo Wrenchwhistle needs Further Instructions first"
local OPENS = "Gerenzo Wrenchwhistle opens after you turn in Further Instructions"
local TOOK = "Ziz Fizziks is closed: you took Jin'Zil's Forest Magic"
local WAR_NEEDS = "Elemental War needs Further Instructions first"
local TRAIN = "Train: Bear Form (key for your plan), 1s"
local NOTE = "Train Bear Form once you have 1s (need 40c more)"

local function step(elements, extra)
  local s = { index = 11, text = GUIDE, elements = elements }
  for k, v in pairs(extra or {}) do s[k] = v end
  return s
end

-- { name, step, waits, inLog, waiting (accepts passed on the way), note, the frame's reason line (nil: none), every
-- reason the hover lists }. A closed accept is never what to do now while the step has something open, so its reason
-- stays off the frame; a stop's own reason and the route's note are about now and stay on it.
local CASES = {
  { "no reason", step({ SEEDS }), {}, {}, nil, nil, nil, {} },
  { "an accept that needs another quest first", step({ SEEDS, GERENZO }), { [2] = { needs = 3 } }, {}, nil, nil, nil, { NEEDS } },
  { "an accept that opens after a turn-in", step({ SEEDS, GERENZO }), { [2] = { needs = 3 } }, { [3] = true }, nil, nil, nil, { OPENS } },
  { "an accept closed by a quest taken instead", step({ SEEDS, ZIZ }), { [5] = { took = 4 } }, {}, nil, nil, nil, { TOOK } },
  { "two closed accepts", step({ SEEDS, GERENZO, ZIZ }), { [2] = { needs = 3 }, [5] = { took = 4 } }, {}, nil, nil, nil, { NEEDS, TOOK } },
  { "an accept passed on the way", step({ SEEDS }), { [6] = { needs = 3 } }, {}, { WAR }, nil, nil, { WAR_NEEDS } },
  { "the route's note", step({ SEEDS }), {}, {}, nil, NOTE, NOTE, { NOTE } },
  { "the route's note beside a closed accept", step({ SEEDS, GERENZO }), { [2] = { needs = 3 } }, {}, nil, NOTE, NOTE, { NEEDS, NOTE } },
  { "an inserted stop's reason", { index = 0, variant = "inserted", label = "Train", text = "Train at Gennia Runetotem", reason = TRAIN,
    elements = {} }, {}, {}, nil, nil, TRAIN, { TRAIN } },
  { "a stop's reason beside a closed accept", step({ SEEDS, GERENZO }, { reason = TRAIN }), { [2] = { needs = 3 } }, {}, nil, nil, TRAIN,
    { TRAIN, NEEDS } },
  { "a step with nothing open but a closed accept", step({ GERENZO }), { [2] = { needs = 3 } }, {}, nil, nil, NEEDS, { NEEDS } },
}

-- The dimmed lines of a text: the reasons the step frame and the hover panel show.
local function dimmed(text)
  local out = {}
  for line in string.gmatch(text, "[^\n]+") do
    local reason = string.match(line, "^" .. DIM .. "(.-)|r$")
    if reason then out[#out + 1] = reason end
  end
  return out
end

describe("The step frame's reasons", function()
  for _, c in ipairs(CASES) do
    local name, s, waits, inLog, waiting, note, frame, hover = c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8]
    it("with " .. name .. ": the frame says " .. (frame and "it" or "none") .. ", the hover every reason once", function()
      local m = RouteLine.Describe(s, { text = s.text or "" }, look(waits, inLog), waiting, note)
      expect(dimmed(RouteLine.Compact(m))).to_equal(frame and { frame } or {})
      expect(dimmed(RouteLine.Detail(m))).to_equal(hover)
    end)
  end
end)

-- The class quest the route leaves for later (RoutePort.Later, the classQuests choice On the way): one dim line under
-- the step's own reason, on the frame and last in the hover; none without one.
describe("The step frame's class quest for later", function()
  local LATER = "Later: class quest The Great Cat Spirit (Darnassus) (+1)"
  for _, c in ipairs(CASES) do
    local name, s, waits, inLog, waiting, note, frame, hover = c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8]
    it("with " .. name .. ": the frame and the hover name it once, after the step's reasons", function()
      local m = RouteLine.Describe(s, { text = s.text or "" }, look(waits, inLog), waiting, note)
      m.later = LATER
      local framed, hovered = frame and { frame, LATER } or { LATER }, {}
      for i, h in ipairs(hover) do hovered[i] = h end
      hovered[#hovered + 1] = LATER
      expect(dimmed(RouteLine.Compact(m))).to_equal(framed)
      expect(dimmed(RouteLine.Detail(m))).to_equal(hovered)
    end)
  end
end)

describe("A step that accepts a quest too dangerous for now", function()
  it("says to take it and when to do it, only while the accept is open", function()
    local s = { index = 1, elements = { { kind = "accept", questId = 5147, text = "Accept Arnak" }, { kind = "accept", questId = 4821, text = "Accept Alien Egg" } } }
    local l = look({}, {})
    l.name = function(q) return q == 5147 and "Arnak" or "Alien Egg" end
    l.status = function() return "open" end
    l.held = function(q) return q == 5147 and 30 or nil end
    expect(ns.RouteLine.Describe(s, { text = "" }, l).why).to_equal({ "Take Arnak now, do it at level 30: too dangerous before" })
    l.held = function(q) return q == 5147 and true or nil end
    expect(ns.RouteLine.Describe(s, { text = "" }, l).why).to_equal({ "Take Arnak now, do it only with help" })
    l.status = function() return "done" end
    expect(ns.RouteLine.Describe(s, { text = "" }, l).why).to_equal({})
  end)
end)
