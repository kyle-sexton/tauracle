-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Features/Window/Models.lua
-- loads: tests/lua/support/Globals.lua
-- defer: addon/Tauracle/Core/Bootstrap.lua

local ns = __addon_ns
local api = ns.ClientApi
local slash = {}
api.Now = function() return 5 end
api.RegisterSlash = function(command, handler) slash[command] = handler end
api.NameWindowBinding = function() end
api.CreateFrame = function()
  return { RegisterEvent = function() end, SetScript = function() end }
end
TauracleJournal = nil
ns.Journal:Init()
local shown = {}
ns.Facade.Window =
  { Report = function(_, tab, title, lines) shown[#shown + 1] = { tab = tab, title = title, lines = lines } end }
__deferred["addon/Tauracle/Core/Bootstrap.lua"]("Tauracle", ns)

local NAMES = {
  "C_QuestLog.GetQuestsOnMap",
  "C_QuestLog.GetNextWaypoint",
  "C_QuestLog.GetDistanceSqToQuest",
  "C_QuestLog.GetMapForQuestPOIs",
  "QuestPOIGetIconInfo",
  "GetQuestPOIBlobCount",
  "GetQuestLogLeaderBoard",
}

local function fn() end

local cases = {
  {
    name = "a client with every probed function",
    game = function()
      ns.TestGlobals.C_QuestLog =
        { GetQuestsOnMap = fn, GetNextWaypoint = fn, GetDistanceSqToQuest = fn, GetMapForQuestPOIs = fn }
      ns.TestGlobals.QuestPOIGetIconInfo, ns.TestGlobals.GetQuestPOIBlobCount, ns.TestGlobals.GetQuestLogLeaderBoard =
        fn, fn, fn
    end,
    want = { "function", "function", "function", "function", "function", "function", "function" },
  },
  {
    name = "a client with only some of them (as installed addons suggest Forever is)",
    game = function()
      ns.TestGlobals.C_QuestLog = { GetQuestsOnMap = fn, GetDistanceSqToQuest = fn, GetMapForQuestPOIs = fn }
      ns.TestGlobals.QuestPOIGetIconInfo, ns.TestGlobals.GetQuestPOIBlobCount, ns.TestGlobals.GetQuestLogLeaderBoard =
        nil, nil, fn
    end,
    want = { "function", "nil", "function", "function", "nil", "nil", "function" },
  },
  {
    name = "a client without C_QuestLog at all",
    game = function()
      ns.TestGlobals.C_QuestLog = nil
      ns.TestGlobals.QuestPOIGetIconInfo, ns.TestGlobals.GetQuestPOIBlobCount, ns.TestGlobals.GetQuestLogLeaderBoard =
        nil, nil, nil
    end,
    want = { "nil", "nil", "nil", "nil", "nil", "nil", "nil" },
  },
}

describe("/taur dump api", function()
  for _, case in ipairs(cases) do
    it(
      "journals, as kind api, the type of each quest map function on "
        .. case.name
        .. ", and lists them in the Tools tab",
      function()
        case.game()
        shown = {}
        slash["/taur"]("dump api")
        local e = TauracleJournal.entries[#TauracleJournal.entries]
        local data, lines = {}, {}
        for i, name in ipairs(NAMES) do
          data[name] = case.want[i]
          lines[i] = name .. ": " .. case.want[i]
        end
        expect({ e.kind, e.subject, e.data }).to_equal({ "api", "quest-map", data })
        expect(shown).to_equal({ { tab = "tools", title = "Game API", lines = lines } })
      end
    )
  end
end)

describe("The Tools tab", function()
  it("has a Dump API button that runs /taur dump api, saying what it does and where the answer goes", function()
    local section
    for _, s in ipairs(ns.WindowModels.Tools(nil, {})) do
      for _, a in ipairs(s.actions or {}) do
        if a.command == "dump" and a.args and a.args[1] == "api" then section = s end
      end
    end
    expect(section.title).to_equal("Game API")
    expect(section.actions).to_equal({ { label = "Dump API", command = "dump", args = { "api" } } })
    expect(section.lines).to_equal({
      "Dump API lists which quest map and objective functions this game client has, here and in the Log tab (kind api).",
    })
  end)
end)
