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
-- loads: addon/Tauracle/Display/Arrow.lua

-- Audit finding 9: "440 xp +2" read as bonus experience. The line shows the step's open quests' experience summed, and
-- the count after it says it counts the step's other actions.
local ns = __addon_ns
local api = ns.ClientApi
api.Now = function() return 1 end
api.InCombat = function() return false end
TauracleJournal = nil
ns.Journal:Init()
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)

local RouteLine = ns.RouteLine
local DOT = " \194\183 "

-- Quests 10, 13 and 14 open, worth 500, 750 and 1200 at the player's level; 15 open with no XP known; 16 closed (600).
local xp = { [10] = 500, [13] = 750, [14] = 1200, [16] = 600 }
local look = {
  status = function(e) return e.questId == 16 and "done" or "open" end,
  xp = function(q) return xp[q] end,
  name = function() return nil end, waits = function() return nil end, inLog = function() return false end,
  objectives = function() return 0 end, progress = function() return nil end,
}

describe("The step frame's experience", function()
  it("sums the experience of every open accept and turn-in, and names the other actions as more actions", function()
    local m = RouteLine.Describe({ index = 268, elements = {
      { kind = "turnin", questId = 14, text = "Turn in C" },
      { kind = "accept", questId = 10, text = "Accept A" },
      { kind = "accept", questId = 13, text = "Accept B" },
      { kind = "accept", questId = 16, text = "Accept D" },
    } }, { text = "C, A, B" }, look)
    expect(m.xp).to_equal(2450)
    expect(RouteLine.Headline(m)).to_equal("|cffffd100268|r" .. DOT .. "Turn in C" .. DOT .. "2450 xp +2 more actions")
  end)

  it("counts a quest once though the step names it twice, and says one more action in the singular", function()
    local m = RouteLine.Describe({ index = 9, elements = {
      { kind = "accept", questId = 15, text = "Accept E" },
      { kind = "turnin", questId = 10, text = "Turn in A" },
      { kind = "turnin", questId = 10, text = "Turn in A" },
    } }, { text = "E, A" }, look)
    expect(m.xp).to_equal(500)
    expect(RouteLine.Headline(m)).to_equal("|cffffd1009|r" .. DOT .. "Accept E" .. DOT .. "500 xp +2 more actions")
    m = RouteLine.Describe({ index = 9, elements = {
      { kind = "accept", questId = 15, text = "Accept E (90 xp)" },
      { kind = "accept", questId = 13, text = "Accept B" },
    } }, { text = "E, B" }, look)
    -- No XP known for 15: the guide's own "(90 xp)" stands in for it.
    expect(m.xp).to_equal(840)
    expect(RouteLine.Headline(m)).to_equal("|cffffd1009|r" .. DOT .. "Accept E" .. DOT .. "840 xp +1 more action")
  end)
end)
