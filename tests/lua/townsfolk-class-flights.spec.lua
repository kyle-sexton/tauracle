-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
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
-- loads: addon/Tauracle/Features/Quests/Townsfolk.lua
-- loads: addon/Tauracle/Features/Travel/Flights.lua

-- Moonglade's flight master pins: QuestieDB marks Bunthen Plainswind and Silva Fil'naveth friendly to both factions,
-- but each flies only druids of one faction, so the pin shows to that faction's druids only.
local ns = __addon_ns
local api = ns.ClientApi
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
api.Now = function() return 1 end
api.InCombat = function() return false end
api.After = function() end
api.PlayerMapId = function() return 1450 end
api.PlayerLevel = function() return 26 end
local faction, class = "Horde", "DRUID"
api.PlayerFaction = function() return faction end
api.PlayerClass = function() return class end
api.PlayerClassName = function() return class end
api.SkillRank = function() return nil end
TauracleJournal = nil
ns.Journal:Init()

local function row(id, name, friendly, x, y)
  return { id = id, name = name, friendly = friendly, points = { { uiMapId = 1450, x = x / 100, y = y / 100 } } }
end
local FLIGHT_MASTER = {
  row(12740, "Faustron", "H", 32.09, 66.61),
  row(10897, "Sindrayl", "A", 48.10, 67.34),
  row(11798, "Bunthen Plainswind", "AH", 44.28, 45.87),
  row(11800, "Silva Fil'naveth", "AH", 44.15, 45.23),
}
local registry = ns.SourceRegistry.New()
registry:Register({
  id = "Snapshot",
  trust = "verified",
  probe = function() return true end,
  provides = {
    QuestSource = {
      NpcFlags = function() return { FLIGHT_MASTER = 8 } end,
      NpcsWithFlags = function(_, masks)
        local out = {}
        for name in pairs(masks) do
          out[name] = name == "FLIGHT_MASTER" and FLIGHT_MASTER or {}
        end
        return out
      end,
      ObjectsNamed = function() return { Mailbox = {} } end,
      Npc = function() return nil end,
      ItemVendors = function() return nil end,
    },
  },
})
registry:Load()
ns.Sources = registry
ns.QuestiePolicy = { supplies = { food = {}, drink = {} } }

local function flightPins()
  local pins = ns.Townsfolk:PinsFor(1450)
  local out = {}
  for _, pin in ipairs(pins) do
    if pin.lines[2][1] == "Flight master" then out[#out + 1] = pin.title end
  end
  table.sort(out)
  return out
end

describe("Moonglade's flight master pins", function()
  local ROWS = {
    { "Horde", "DRUID", { "Bunthen Plainswind", "Faustron" } },
    { "Horde", "WARRIOR", { "Faustron" } },
    { "Alliance", "DRUID", { "Silva Fil'naveth", "Sindrayl" } },
    { "Alliance", "HUNTER", { "Sindrayl" } },
  }
  for _, r in ipairs(ROWS) do
    it(r[1] .. " " .. r[2] .. ": " .. table.concat(r[3], ", "), function()
      faction, class = r[1], r[2]
      expect(flightPins()).to_equal(r[3])
    end)
  end
end)
