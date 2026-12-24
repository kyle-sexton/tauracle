-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Quests/Options.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Display/MapPins.lua
-- loads: addon/Tauracle/Features/Quests/Rules.lua
-- loads: addon/Tauracle/Features/Quests/Service.lua
-- loads: addon/Tauracle/Features/Quests/Pins.lua
-- loads: tests/lua/support/QuestPins.lua

local ns = __addon_ns
ns.TestQuestPins.Use(
  5,
  function()
    return { id = 2, name = "Sharptalon's Claw", level = 30, starts = { { uiMapId = 1438, x = 0.5, y = 0.25 } } }
  end,
  function(id)
    return { id = id, name = "Quest " .. id, level = 7, starts = {}, ends = { { uiMapId = 1438, x = 0.3, y = 0.4 } } }
  end
)
local said = ns.TestQuestPins.Said

describe(
  "Quest start and turn-in pins name no data source (the aggregated data shows its winning value only)",
  function()
    for _, case in ipairs({
      { "a quest start", function() return ns.QuestPins:PinsFor(1438)[1] end, { "[30] Sharptalon's Claw" } },
      { "a turn-in", function() return ns.QuestPins:TurnInPinsFor(1438)[1] end, { "[7] Quest 5", "Ready to turn in" } },
    }) do
      it(
        case[1] .. " pin's tooltip has the quest's own lines and no Source line",
        function() expect(said(case[2]())).to_equal(case[3]) end
      )
    end
  end
)
