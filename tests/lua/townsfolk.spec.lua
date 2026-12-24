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

-- Towns and services on the map: each kind from QuestieDB (NPC flags, the mailbox objects), the player's faction and
-- neutral only, each kind behind its own switch, on the world map and the minimap.
local ns = __addon_ns
local api = ns.ClientApi
local memory = ns.SettingsAdapters.Memory.New()
ns.Settings:Use(memory, ns.Settings.CombatDeferred, ns.Settings.Journaled)
api.Now = function() return 1 end
api.InCombat = function() return false end
api.After = function(_, fn) fn() end
api.PlayerMapId = function() return 1442 end
api.PlayerLevel = function() return 20 end
local faction, class, className, skills = "Horde", "WARRIOR", "Warrior", {}
api.PlayerFaction = function() return faction end
api.PlayerClass = function() return class end
api.PlayerClassName = function() return className end
api.SkillRank = function(id) return skills[id] end
TauracleJournal = nil
ns.Journal:Init()

local P = function(x, y) return { uiMapId = 1442, x = x, y = y } end
local function npc(id, name, friendly, subName, x)
  return { id = id, name = name, friendly = friendly, subName = subName, points = { P(x, 0.5) } }
end
local BY_FLAG = {
  INNKEEPER = { npc(1, "Innkeeper Jayka", "H", nil, 0.1), npc(2, "Innkeeper Faralia", "A", nil, 0.2) },
  FLIGHT_MASTER = { npc(3, "Tharm", "H", nil, 0.3), npc(4, "Teloren", "A", nil, 0.4) },
  REPAIR = { npc(5, "Grawnal", "H", "General Goods", 0.5) },
  VENDOR = {
    npc(5, "Grawnal", "H", "General Goods", 0.5),
    npc(6, "Kulwia", "A", "Reagents", 0.6),
    npc(7, "Fishmonger", "AH", "Fish Vendor", 0.7),
  },
  TRAINER = {
    npc(8, "Tepa", "H", "Warrior Trainer", 0.11),
    npc(9, "Wrath", "A", "Warrior Trainer", 0.12),
    npc(10, "Holt", "H", "Hunter Trainer", 0.13),
    npc(11, "Herbalist Fen", "H", "Herbalism Trainer", 0.14),
    npc(12, "Cook Grub", "H", "Cooking Trainer", 0.15),
    npc(13, "Miner", "H", "Mining Trainer", 0.16),
    npc(14, "Pets", "H", "Pet Trainer", 0.17),
  },
  BANKER = { npc(15, "Banker", "H", nil, 0.18) },
  AUCTIONEER = { npc(16, "Auctioneer", "H", nil, 0.19) },
  STABLEMASTER = { npc(17, "Stable Master", "H", nil, 0.21) },
  SPIRIT_HEALER = { npc(18, "Spirit Healer", nil, nil, 0.22) },
  BATTLEMASTER = { npc(19, "Battlemaster", "H", nil, 0.23) },
}
local registry = ns.SourceRegistry.New()
registry:Register({
  id = "Snapshot",
  trust = "verified",
  probe = function() return true end,
  provides = {
    QuestSource = {
      NpcFlags = function()
        return {
          INNKEEPER = 1,
          FLIGHT_MASTER = 2,
          REPAIR = 4,
          VENDOR = 8,
          TRAINER = 16,
          BANKER = 32,
          AUCTIONEER = 64,
          STABLEMASTER = 128,
          SPIRIT_HEALER = 256,
          BATTLEMASTER = 512,
        }
      end,
      NpcsWithFlags = function(_, masks)
        local out = {}
        for name in pairs(masks) do
          out[name] = BY_FLAG[name] or {}
        end
        return out
      end,
      ObjectsNamed = function(_, names)
        return { Mailbox = names.Mailbox and { { id = 143981, name = "Mailbox", points = { P(0.9, 0.9) } } } or {} }
      end,
      Npc = function() return nil end,
      ItemVendors = function() return nil end,
    },
  },
})
registry:Load()
ns.Sources = registry
ns.QuestiePolicy = { supplies = { food = {}, drink = {} } }

local drawn
ns.MapPins = {
  Replace = function(_, layer, pins)
    drawn = pins
    return #pins
  end,
}

local function kinds()
  local out = {}
  for _, pin in ipairs(drawn) do
    out[#out + 1] = pin.lines[2][1] .. ":" .. pin.title
  end
  table.sort(out)
  return out
end
local function kindSet()
  local has = {}
  for _, k in ipairs(kinds()) do
    has[k] = true
  end
  return has
end

describe("Towns and services on the map", function()
  it(
    "marks the kinds switched on by default for a Horde warrior: mailbox, innkeeper, flight master, repair, class trainer, spirit healer",
    function()
      ns.Townsfolk:Refresh()
      expect(kinds()).to_equal({
        "Flight master:Tharm",
        "Innkeeper:Innkeeper Jayka",
        "Mailbox:Mailbox",
        "Repair:Grawnal",
        "Spirit healer:Spirit Healer",
        "Warrior trainer:Tepa",
      })
      local e = TauracleJournal.entries[#TauracleJournal.entries]
      expect({ e.kind, e.subject, e.data.mailbox, e.data.innkeeper, e.data.flightMaster, e.data.banker }).to_equal({
        "townsfolk-pins",
        "map:1442",
        1,
        1,
        1,
        0,
      })
    end
  )

  it("marks the Alliance's own instead, the same way", function()
    faction = "Alliance"
    ns.Townsfolk:Refresh()
    expect(kinds()).to_equal({
      "Flight master:Teloren",
      "Innkeeper:Innkeeper Faralia",
      "Mailbox:Mailbox",
      "Spirit healer:Spirit Healer",
      "Warrior trainer:Wrath",
    })
    faction = "Horde"
  end)

  it(
    "marks the other kinds once switched on: goods and reagents, profession trainers the character has or anyone may learn, bank, auctions, battlemasters",
    function()
      for _, key in ipairs({
        "mapGoods",
        "mapProfessionTrainer",
        "mapBanker",
        "mapAuctioneer",
        "mapBattlemaster",
        "mapStableMaster",
      }) do
        ns.Settings:Set(key, true)
      end
      skills[182] = 1 -- Herbalism
      ns.Townsfolk:Refresh()
      local has = kindSet()
      expect({
        has["General goods and reagents:Grawnal"],
        has["Profession trainer:Herbalist Fen"],
        has["Profession trainer:Cook Grub"],
        has["Profession trainer:Miner"],
        has["Banker:Banker"],
        has["Auctioneer:Auctioneer"],
        has["Battlemaster:Battlemaster"],
        has["Stable master:Stable Master"],
        has["Profession trainer:Pets"],
      }).to_equal({ true, true, true, nil, true, true, true, nil, nil })
      class, className = "HUNTER", "Hunter"
      ns.Townsfolk:Refresh()
      has = kindSet()
      expect({ has["Stable master:Stable Master"], has["Hunter trainer:Holt"], has["Warrior trainer:Tepa"] }).to_equal({
        true,
        true,
        nil,
      })
      class, className = "WARRIOR", "Warrior"
    end
  )

  it("draws on the world map and the minimap, each under its own switch, and nothing with both off", function()
    ns.Townsfolk:Refresh()
    expect({ drawn[1].world, drawn[1].minimap }).to_equal({ true, true })
    ns.Settings:Set("mapServicesWorld", false)
    ns.Townsfolk:Refresh()
    expect({ drawn[1].world, drawn[1].minimap }).to_equal({ false, true })
    ns.Settings:Set("mapServicesMinimap", false)
    ns.Townsfolk:Refresh()
    expect(#drawn).to_equal(0)
    ns.Settings:Set("mapServicesWorld", true)
    ns.Settings:Set("mapServicesMinimap", true)
  end)

  it(
    "keeps flight masters, innkeepers and food off for a player who had switched the old townsfolk pins off",
    function()
      local store = ns.SettingsAdapters.Memory.New()
      store:Write("townsfolkPins", false, "account")
      ns.Settings:Use(store, ns.Settings.CombatDeferred, ns.Settings.Journaled)
      ns.Townsfolk.Migrate()
      expect({
        ns.Settings:Get("mapFlightMaster"),
        ns.Settings:Get("mapInnkeeper"),
        ns.Settings:Get("mapFood"),
        ns.Settings:Get("mapMailbox"),
      }).to_equal({ false, false, false, true })
      ns.Settings:Set("mapInnkeeper", true)
      ns.Townsfolk.Migrate()
      expect(ns.Settings:Get("mapInnkeeper")).to_equal(true)
      ns.Settings:Use(memory, ns.Settings.CombatDeferred, ns.Settings.Journaled)
    end
  )
end)
