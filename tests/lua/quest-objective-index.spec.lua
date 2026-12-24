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
-- loads: addon/Tauracle/Features/Quests/Objectives.lua

-- The data's objective list need not be in the game's order (an override written before it kept the page's order,
-- or a source that lists them otherwise), so an open objective is tied to the game's quest log entry that names it,
-- and only an objective the log names nowhere falls back to the log's order. Finishing one objective then hides that
-- objective's pins and no other's.
local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New())
local api = ns.ClientApi

local log = {}
api.QuestObjectives = function() return log end
api.QuestObjectiveDone = function(_, i) return log[i] ~= nil and log[i].finished end

local quest
ns.Facade.Quests = { InLog = function() return { { value = quest, provenance = { sourceId = "QuestieDB" } } } end }

local function open()
  local out = {}
  for i, o in ipairs(ns.QuestObjectives:Open()) do
    out[i] = ns.QuestObjectives.Text(o.objective) .. " @" .. o.index
  end
  return out
end

local CLAW = { kind = "item", id = 400, name = "Claw" }

local KINDS = {
  {
    kind = "creature",
    o = { kind = "creature", id = 300, name = "Raptor" },
    type = "monster",
    text = "Raptor slain: 0/6",
    says = "Kill Raptor",
  },
  {
    kind = "killcredit",
    o = { kind = "killcredit", id = 302, name = "Wisp", text = "Wisp Spirit Freed" },
    type = "monster",
    text = "Wisp Spirit Freed: 0/3",
    says = "Wisp Spirit Freed",
  },
  {
    kind = "object",
    o = { kind = "object", id = 200, name = "Rune Stone" },
    type = "object",
    text = "Rune Stone: 0/1",
    says = "Use Rune Stone",
  },
  {
    kind = "event",
    o = { kind = "event", text = "Find the camp" },
    type = "event",
    text = "Find the camp",
    says = "Find the camp",
  },
  {
    kind = "spell",
    o = { kind = "spell", id = 8000, text = "Cast Purify" },
    type = "spell",
    text = "Cast Purify: 0/1",
    says = "Cast Purify",
  },
  {
    kind = "item",
    o = { kind = "item", id = 401, name = "Fang" },
    type = "item",
    text = "Fang: 2/5",
    says = "Collect Fang",
  },
}

describe("Open objectives take the game's index of the quest log line that names them", function()
  for _, c in ipairs(KINDS) do
    it(c.kind .. ": listed after Claw in the data, first in the log; Claw done hides Claw only", function()
      quest = { id = 9, name = "Old Claws", objectives = { CLAW, c.o } }
      log =
        { { type = c.type, text = c.text, finished = false }, { type = "item", text = "Claw: 4/4", finished = true } }
      expect(open()).to_equal({ c.says .. " @1" })
    end)
  end

  it(
    "a reputation objective, which the log names by faction standing only, takes the log line no other objective named",
    function()
      quest = { id = 9, name = "Old Claws", objectives = { { kind = "reputation", id = 69 }, CLAW } }
      log = {
        { type = "item", text = "Claw: 0/4", finished = false },
        { type = "reputation", text = "Darnassus: Friendly / Honored", finished = true },
      }
      expect(open()).to_equal({ "Collect Claw @1" })
    end
  )

  it("with no log lines to read, each objective keeps its place in the data's list", function()
    quest = { id = 9, name = "Old Claws", objectives = { CLAW, KINDS[1].o } }
    log = {}
    expect(open()).to_equal({ "Collect Claw @1", "Kill Raptor @2" })
  end)

  it("in the game's order already, nothing moves", function()
    quest = { id = 9, name = "Old Claws", objectives = { CLAW, KINDS[1].o } }
    log = {
      { type = "item", text = "Claw: 1/4", finished = false },
      { type = "monster", text = "Raptor slain: 6/6", finished = true },
    }
    expect(open()).to_equal({ "Collect Claw @1" })
  end)
end)
