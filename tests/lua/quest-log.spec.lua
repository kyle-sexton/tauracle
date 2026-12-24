-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Automation.lua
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
-- loads: addon/Tauracle/Features/Quests/Objectives.lua
-- loads: addon/Tauracle/Features/Quests/Tooltips.lua
-- loads: addon/Tauracle/Features/Quests/Nameplates.lua
-- loads: addon/Tauracle/Features/Quests/Breadcrumbs.lua
-- loads: addon/Tauracle/Features/Quests/Townsfolk.lua
-- loads: tests/lua/support/Journal.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
local done, log, objectiveDone, progress = {}, { [50] = true, [51] = true }, {}, { ["50:1"] = { 2, 6 } }
api.Now = function() return 1 end
api.InCombat = function() return false end
api.InInstance = function() return false end
api.PlayerMapId = function() return 1413 end
api.PlayerLevel = function() return 12 end
api.PlayerRaceId = function() return 6 end
api.PlayerClassId = function() return 11 end
api.PlayerFaction = function() return "Horde" end
api.PlayerClassName = function() return "Druid" end
api.SkillRank = function() return nil end
api.HasBit = function(mask, bitValue) return math.floor(mask / bitValue) % 2 == 1 end
api.QuestLogIds = function()
  local ids = {}
  for id in pairs(log) do
    ids[#ids + 1] = id
  end
  table.sort(ids)
  return ids
end
api.IsQuestInLog = function(id) return log[id] == true end
api.IsQuestCompleted = function(id) return done[id] == true end
api.IsQuestComplete = function(id) return id == 51 end
api.QuestObjectiveDone = function(q, i) return objectiveDone[q .. ":" .. i] == true end
api.QuestObjectiveProgress = function(q, i)
  local p = progress[q .. ":" .. i]
  if p then return "x", p[1], p[2] end
end
api.QuestTagId = function() return nil end
api.After = function(_, fn) fn() end
local printed = {}
local errors = {}
api.OnError = function(where, message) errors[#errors + 1] = where .. ": " .. message end
api.Print = function(text) printed[#printed + 1] = text end
ns.Notices = { Say = function(_, text) api.Print(text) end }

local drawn = {}
ns.MapPins.renderer = {
  Clear = function(_, layer) drawn[layer] = {} end,
  Draw = function(_, layer, pin)
    drawn[layer] = drawn[layer] or {}
    table.insert(drawn[layer], pin)
  end,
}

local P = function(x, y) return { uiMapId = 1413, x = x, y = y } end
local function questRow(id, name, fields)
  local q = {
    id = id,
    name = name,
    level = 12,
    requiredLevel = 10,
    starts = {},
    ends = {},
    objectives = {},
    extraObjectives = {},
  }
  for key, value in pairs(fields or {}) do
    q[key] = value
  end
  return q
end
local quests = {
  [50] = questRow(50, "Raptor Hunt", {
    objectives = {
      {
        kind = "creature",
        id = 300,
        name = "Sunscale Raptor",
        points = { P(0.3, 0.3), { uiMapId = 1412, x = 0.1, y = 0.1 } },
        npcs = { 300 },
      },
      { kind = "item", id = 400, name = "Raptor Claw", points = { P(0.4, 0.4) }, npcs = { 301 } },
    },
    extraObjectives = { { kind = "extra", text = "Light the signal fire", index = 2, points = { P(0.6, 0.6) } } },
  }),
  [51] = questRow(51, "Follow-up"),
  [52] = questRow(52, "Breadcrumb", { level = 10, requiredLevel = 8 }),
  [53] = questRow(53, "Help the Camp", { level = 11, requiredLevel = 9 }),
  [54] = questRow(54, "Alliance Breadcrumb", { level = 10, requiredLevel = 8, races = 1 }),
}
local rules = { [51] = { breadcrumbs = { 52, 54 } } }
local npcs = {
  [500] = { id = 500, name = "Innkeeper Boorand", friendly = "H", points = { P(0.52, 0.3) } },
  [501] = { id = 501, name = "Innkeeper Sorn", friendly = "A", points = { P(0.1, 0.9) } },
  [600] = { id = 600, name = "Grub Vendor", friendly = "AH", points = { P(0.55, 0.32) } },
  [300] = { id = 300, name = "Sunscale Raptor", rank = 0, points = { P(0.3, 0.3), P(0.32, 0.3) } },
  [301] = { id = 301, name = "Sunscale Scytheclaw", rank = 4, points = { P(0.4, 0.4) } },
  [302] = { id = 302, name = "Sunscale Lashtail", rank = 0, points = { P(0.35, 0.3), P(0.36, 0.3) } },
  [304] = { id = 304, name = "Sunscale Hatchling", rank = 1, points = { P(0.3, 0.35), P(0.3, 0.36) } },
  [305] = { id = 305, name = "Burning Ember", rank = 0, points = { P(0.7, 0.7), P(0.72, 0.7) } },
}
local rates = { ["400:301"] = 35.5, ["402:301"] = 4, ["402:304"] = 12, ["403:301"] = 4 }
TauracleJournal = nil
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
registry:Register({
  id = "Snapshot",
  trust = "verified",
  probe = function() return true end,
  provides = {
    QuestSource = {
      Quest = function(_, id) return quests[id] end,
      Rules = function(_, id) return rules[id] or {} end,
      NpcQuests = function(_, id)
        if id == 500 then return { starts = { 53, 52 }, ends = { 51, 50 } } end
      end,
      DropRate = function(_, item, npc) return rates[item .. ":" .. npc] end,
      NpcFlags = function() return { FLIGHT_MASTER = 8, INNKEEPER = 128 } end,
      NpcsWithFlags = function(_, masks)
        return { FLIGHT_MASTER = {}, INNKEEPER = masks.INNKEEPER == 128 and { npcs[500], npcs[501] } or {} }
      end,
      Npc = function(_, id) return npcs[id] end,
      ItemVendors = function(_, id)
        local items =
          { [4540] = { vendors = { 600 }, requiredLevel = 5 }, [4542] = { vendors = { 601 }, requiredLevel = 25 } }
        return items[id]
      end,
    },
  },
})
registry:Load()
ns.Sources = registry
ns.QuestiePolicy = { supplies = { food = { 4540, 4542 }, drink = {} } }

local function pinEntries() return ns.TestJournal.Entries("objective-pins") end

describe("Objective pins", function()
  it("marks each open objective's spots on the player's map, extra objectives too, on the minimap as well", function()
    ns.QuestObjectives:Refresh()
    expect(errors).to_equal({})
    local keys = {}
    for i, pin in ipairs(drawn.objectives) do
      keys[i] = pin.key
    end
    expect(keys).to_equal({
      "objective:50:1:1413:0.300:0.300",
      "objective:50:2:1413:0.400:0.400",
      "objective:50:2:1413:0.600:0.600",
    })
    expect(drawn.objectives[1].minimap).to_equal(true)
    expect(drawn.objectives[1].lines).to_equal({
      { "Raptor Hunt" },
      { "|TInterface\\GossipFrame\\BattleMasterGossipIcon:12|t Kill Sunscale Raptor", 1, 1, 1 },
    })
  end)

  it(
    "draws each objective as a small dot in its quest's color, collapsing repeats and naming no source in the tooltip",
    function()
      local pin = drawn.objectives[1]
      expect(pin.icon).to_be_nil()
      expect(pin.dot).to_equal(ns.QuestObjectives.Color(50))
      expect({ pin.collapse, pin.noSource }).to_equal({ true, true })
      expect(drawn.objectives[2].lines[2][1]).to_equal(
        "|TInterface\\GossipFrame\\VendorGossipIcon:12|t Collect Raptor Claw"
      )
      expect(drawn.objectives[3].lines[2][1]).to_equal(
        "|TInterface\\GossipFrame\\TaxiGossipIcon:12|t Light the signal fire"
      )
    end
  )

  it("says in a collect objective's pin tooltip where the item comes from, once for every merged repeat", function()
    expect(drawn.objectives[2].lines[3]).to_equal({
      "drops from Sunscale Scytheclaw (rare, one spawn), 35.5% chance",
      0.7,
      0.7,
      0.7,
      once = true,
    })
    expect(#drawn.objectives[1].lines).to_equal(2)
    local merged = ns.MapPins.TooltipLines({ drawn.objectives[2], drawn.objectives[2] })
    expect(merged[3][1]).to_equal("drops from Sunscale Scytheclaw (rare, one spawn), 35.5% chance")
  end)

  it("names an object that holds the item, and its nearest spawn on the player's map", function()
    local o = {
      kind = "item",
      id = 401,
      name = "Khazgorm's Journal",
      npcs = {},
      objects = {
        {
          id = 200,
          name = "Dusty Crate",
          points = { P(0.2, 0.2), P(0.489, 0.853), { uiMapId = 1412, x = 0.5, y = 0.85 } },
        },
      },
    }
    expect(ns.QuestObjectives.Where(o, 1413, 0.5, 0.86)).to_equal({
      text = "on Dusty Crate at 48.9, 85.3",
      brief = "on Dusty Crate",
    })
    expect(ns.QuestObjectives.Where(o).text).to_equal("on Dusty Crate")
    expect(ns.QuestObjectives.Where(o, 1411, 0.5, 0.5).text).to_equal("on Dusty Crate")
  end)

  local repeated = {
    {
      why = "an object named as the item",
      o = {
        kind = "item",
        id = 410,
        name = "Sapphire of Aku'Mai",
        npcs = {},
        objects = { { id = 210, name = "Sapphire of Aku'Mai", points = { P(0.489, 0.853) } } },
      },
      want = { text = "an object you click at 48.9, 85.3" },
    },
    {
      why = "an object named as the item in another case",
      o = {
        kind = "item",
        id = 411,
        name = "Sapphire of Aku'Mai",
        npcs = {},
        objects = { { id = 211, name = "sapphire of aku'mai", points = { P(0.489, 0.853) } } },
      },
      want = { text = "an object you click at 48.9, 85.3" },
    },
    {
      why = "an object named as the objective's text",
      o = {
        kind = "item",
        id = 412,
        name = "Scrap Metal",
        text = "Rusted Strongbox",
        npcs = {},
        objects = { { id = 212, name = "Rusted Strongbox", points = { P(0.489, 0.853) } } },
      },
      want = { text = "an object you click at 48.9, 85.3" },
    },
    {
      why = "an object of another name",
      o = {
        kind = "item",
        id = 413,
        name = "Khazgorm's Journal",
        npcs = {},
        objects = { { id = 213, name = "Dusty Crate", points = { P(0.489, 0.853) } } },
      },
      want = { text = "on Dusty Crate at 48.9, 85.3", brief = "on Dusty Crate" },
    },
    {
      why = "the one NPC named as the item",
      o = { kind = "item", id = 414, name = "Burning Ember", npcs = { 305 } },
      want = { text = "drops from Burning Ember at 70.0, 70.0" },
    },
    {
      why = "the one NPC of another name",
      o = { kind = "item", id = 415, name = "Ember Shard", npcs = { 305 } },
      want = { text = "drops from Burning Ember at 70.0, 70.0", brief = "from Burning Ember" },
    },
  }
  for _, case in ipairs(repeated) do
    it(
      "leaves out the short source when it only repeats the objective's name: " .. case.why,
      function() expect(ns.QuestObjectives.Where(case.o, 1413, 0.5, 0.86)).to_equal(case.want) end
    )
  end

  it(
    "names the one NPC that drops it, rare, elite or with one spawn, where he stands and the drop chance QuestieDB holds",
    function()
      local o = { kind = "item", id = 400, name = "Raptor Claw", npcs = { 301 } }
      expect(ns.QuestObjectives.Where(o, 1413, 0.1, 0.1)).to_equal({
        text = "drops from Sunscale Scytheclaw (rare, one spawn) at 40.0, 40.0, 35.5% chance",
        brief = "from Sunscale Scytheclaw",
      })
      expect(ns.QuestObjectives.Where({ kind = "item", id = 404, npcs = { 304 } }, 1413, 0.3, 0.37).text).to_equal(
        "drops from Sunscale Hatchling (elite) at 30.0, 36.0"
      )
    end
  )

  it(
    "calls a drop from several mobs random, names two and counts the rest, with a chance only when QuestieDB holds every one",
    function()
      expect(ns.QuestObjectives.Where({ kind = "item", id = 402, npcs = { 301, 304 } })).to_equal({
        text = "random drop from Sunscale Scytheclaw, Sunscale Hatchling, 4-12% chance",
        brief = "random drop",
      })
      expect(ns.QuestObjectives.Where({ kind = "item", id = 403, npcs = { 300, 301, 302, 304 } }, 1413, 0.3, 0.3).text).to_equal(
        "random drop from Sunscale Raptor, Sunscale Scytheclaw + 2 more"
      )
      expect(ns.QuestObjectives.Where({ kind = "creature", id = 300, npcs = { 300 } })).to_be_nil()
    end
  )

  it("gives each quest a steady color that reads on the parchment map and is never danger red", function()
    local Color = ns.QuestObjectives.Color
    expect(Color(50)).to_equal(Color(50))
    expect(Color(50) == Color(51)).to_equal(false)
    local distinct, n = {}, 0
    for q = 1, 60 do
      local c = Color(q)
      local red = c[1] > 0.7 and c[2] < 0.45 and c[3] < 0.45
      local parchment = c[1] > 0.6 and c[2] > 0.4 and c[3] < 0.35
      expect({ q, red, parchment }).to_equal({ q, false, false })
      local key = c[1] .. "," .. c[2] .. "," .. c[3]
      if not distinct[key] then
        distinct[key], n = true, n + 1
      end
    end
    expect(n >= 6).to_equal(true)
  end)

  it(
    "journals how many objective pins show once the world map opens on the player's map, and again only when that changes",
    function()
      ns.QuestObjectives:Refresh()
      local shown, real = 0, ns.MapPins.Shown
      ns.MapPins.Shown = function(_, layer) return layer == "objectives" and shown or 0 end
      local before = #pinEntries()
      shown = 3
      ns.QuestObjectives:CheckShown(1412)
      local otherMap = #pinEntries()
      ns.QuestObjectives:CheckShown(1413)
      local opened = pinEntries()
      ns.QuestObjectives:CheckShown(1413)
      local again = #pinEntries()
      ns.QuestObjectives:CheckShown(nil)
      local closed = #pinEntries()
      ns.MapPins.Shown = real
      expect({ otherMap, #opened, again, closed }).to_equal({ before, before + 1, before + 1, before + 1 })
      expect({ opened[#opened].subject, opened[#opened].data.shown, opened[#opened].data.uiMapId }).to_equal({
        "map:1413",
        3,
        1413,
      })
      expect(opened[#opened].data.count).to_equal(ns.QuestObjectives.count)
    end
  )

  it("keeps the objective pins' sources in the journal", function()
    ns.QuestObjectives.count = nil
    ns.QuestObjectives:Refresh()
    local all = pinEntries()
    expect(all[#all].data.sources).to_equal("Snapshot")
  end)

  it("drops an objective's pins once the game marks it done", function()
    objectiveDone["50:1"] = true
    ns.Events:Dispatch("QUEST_LOG_UPDATE")
    expect(#drawn.objectives).to_equal(2)
    objectiveDone["50:1"] = nil
    ns.Features:Set("questObjectives", false)
    expect(#drawn.objectives).to_equal(0)
    ns.Features:Set("questObjectives", true)
    expect(#drawn.objectives).to_equal(3)
  end)

  it(
    "groups an objective's spawns within the cluster radius of the first into one spot at their center, far ones apart",
    function()
      local Cluster, r = ns.QuestObjectives.Cluster, ns.QuestObjectives.CLUSTER_RADIUS
      expect(r).to_equal(0.05)
      local near = Cluster({ P(0.5, 0.5), P(0.52, 0.5), P(0.5, 0.52), P(0.48, 0.5), P(0.5, 0.48) }, r)
      expect({ #near, near[1].uiMapId, near[1].n, string.format("%.3f:%.3f", near[1].x, near[1].y) }).to_equal({
        1,
        1413,
        5,
        "0.500:0.500",
      })
      local apart = Cluster({ P(0.1, 0.1), P(0.9, 0.9), P(0.12, 0.1), P(0.1, 0.2) }, r)
      expect(#apart).to_equal(3)
      expect({ apart[1].n, apart[2].n, apart[3].n }).to_equal({ 2, 1, 1 })
      expect(
        string.format(
          "%.3f:%.3f %.3f:%.3f %.3f:%.3f",
          apart[1].x,
          apart[1].y,
          apart[2].x,
          apart[2].y,
          apart[3].x,
          apart[3].y
        )
      ).to_equal("0.110:0.100 0.900:0.900 0.100:0.200")
      expect(Cluster({}, r)).to_equal({})
    end
  )

  it(
    "pins a pack of spawns once at its center, saying how many spawns it covers, and keeps far packs as their own pins",
    function()
      local pack = {}
      for i = 0, 24 do
        pack[#pack + 1] = P(0.2 + (i % 5) * 0.005, 0.7 + math.floor(i / 5) * 0.005)
      end
      pack[#pack + 1] = P(0.9, 0.1)
      quests[57] = questRow(57, "Plainstrider Menace", {
        objectives = { { kind = "creature", id = 302, name = "Plainstrider", points = pack, npcs = { 302 } } },
      })
      log[57] = true
      local pins = {}
      for _, pin in ipairs(ns.QuestObjectives:PinsFor(1413)) do
        if pin.title == "Plainstrider Menace" then pins[#pins + 1] = pin end
      end
      log[57], quests[57] = nil, nil
      expect(#pins).to_equal(2)
      expect({ pins[1].key, pins[2].key }).to_equal({
        "objective:57:1:1413:0.210:0.710",
        "objective:57:1:1413:0.900:0.100",
      })
      expect(pins[1].lines[2][1]).to_equal(
        "|TInterface\\GossipFrame\\BattleMasterGossipIcon:12|t Kill Plainstrider (25 spawns)"
      )
      expect(pins[2].lines[2][1]).to_equal("|TInterface\\GossipFrame\\BattleMasterGossipIcon:12|t Kill Plainstrider")
      expect(#pins[2].lines).to_equal(2)
    end
  )

  describe("with a route", function()
    quests[55] = questRow(55, "Off Route", {
      objectives = {
        { kind = "creature", id = 302, name = "Zhevra", points = { P(0.8, 0.8), P(0.95, 0.95) }, npcs = { 302 } },
      },
    })
    quests[56] = questRow(56, "Next Step", {
      objectives = { { kind = "object", id = 303, name = "Water Pool", points = { P(0.302, 0.3) }, npcs = {} } },
    })
    local window
    local function withRoute(fn)
      log[55], log[56] = true, true
      window = {
        { part = 1, step = { elements = { { kind = "complete", questId = 50, objective = 1 } } } },
        {
          part = 2,
          step = {
            elements = { { kind = "text", text = "Run east" }, { kind = "complete", questId = 56, objective = 1 } },
          },
        },
      }
      rawset(ns.Facade, "Route", { Window = function() return window end })
      fn()
      ns.Facade.Route, log[55], log[56] = nil, nil, nil
      ns.QuestObjectives:Refresh()
    end
    local function last() return ns.TestJournal.Last("objective-pins") end

    local function routeOnly(fn)
      ns.Features:Set("questObjectivesAll", false)
      withRoute(fn)
      ns.Features:Set("questObjectivesAll", true)
    end

    it(
      "marks every quest in the log by default, the route's in full color and the others dimmed, and journals how many are dimmed",
      function()
        expect(ns.Settings:Option("questObjectivesAll").default).to_equal(true)
        expect(ns.Settings:Option("questObjectivesAll").recommended).to_equal({
          fast = true,
          safe = true,
          complete = true,
        })
        withRoute(function()
          ns.QuestObjectives:Refresh()
          local dim = {}
          for _, pin in ipairs(ns.QuestObjectives:PinsFor(1413, ns.QuestObjectives:Scope())) do
            dim[pin.title] = dim[pin.title] or {}
            table.insert(dim[pin.title], pin.dim or false)
          end
          expect(dim).to_equal({
            ["Raptor Hunt"] = { false, false, false },
            ["Next Step"] = { false },
            ["Off Route"] = { true, true },
          })
          expect(last().data).to_equal({
            uiMapId = 1413,
            count = 6,
            dimmed = 2,
            scope = "all",
            sources = "Snapshot",
            shown = 0,
          })
        end)
      end
    )

    it("names the quest and the objective in a dimmed pin's tooltip, as on a route quest's", function()
      withRoute(function()
        local pin = ns.QuestObjectives:PinsFor(1413, ns.QuestObjectives:Scope())[5]
        expect({ pin.key, pin.dim }).to_equal({ "objective:55:1:1413:0.800:0.800", true })
        expect(pin.lines).to_equal({
          { "Off Route" },
          { "|TInterface\\GossipFrame\\BattleMasterGossipIcon:12|t Kill Zhevra", 1, 1, 1 },
        })
      end)
    end)

    it("puts route quests' pins first, so a merged pin holding a route quest's spot draws in full color", function()
      quests[49] = questRow(49, "Early Off Route", {
        objectives = { { kind = "creature", id = 302, name = "Zhevra", points = { P(0.401, 0.4) }, npcs = { 302 } } },
      })
      withRoute(function()
        log[49] = true
        ns.QuestObjectives:Refresh()
        local byKey = {}
        for _, pin in ipairs(drawn.objectives) do
          byKey[pin.key] = pin
        end
        local front = byKey["objective:50:2:1413:0.400:0.400"]
        expect(front.dim).to_be_nil()
        expect(front.members[1].key).to_equal("objective:49:1:1413:0.401:0.400")
        expect(last().data.dimmed).to_equal(3)
        log[49] = nil
      end)
      quests[49] = nil
    end)

    it("journals no more dimmed pins than pins when two of an off-route quest's pins share a spot", function()
      quests[58] = questRow(58, "Doubled", {
        objectives = { { kind = "creature", id = 302, name = "Zhevra", points = { P(0.7, 0.2) }, npcs = { 302 } } },
        extraObjectives = { { kind = "extra", text = "Find the den", index = 1, points = { P(0.7, 0.2) } } },
      })
      withRoute(function()
        log[58] = true
        ns.QuestObjectives:Refresh()
        expect({ last().data.count, last().data.dimmed }).to_equal({ 7, 3 })
        log[58] = nil
      end)
      quests[58] = nil
    end)

    it(
      "marks only the current and next route steps' quests with the switch off, and journals the count with scope=route",
      function()
        routeOnly(function()
          ns.QuestObjectives:Refresh()
          local titles = {}
          for _, pin in ipairs(ns.QuestObjectives:PinsFor(1413, ns.QuestObjectives:Scope())) do
            titles[pin.title] = (titles[pin.title] or 0) + 1
          end
          expect(titles).to_equal({ ["Raptor Hunt"] = 3, ["Next Step"] = 1 })
          expect(last().kind).to_equal("objective-pins")
          expect(last().data).to_equal({
            uiMapId = 1413,
            count = 4,
            dimmed = 0,
            scope = "route",
            sources = "Snapshot",
            shown = 0,
          })
        end)
      end
    )

    it("draws a route quest's pin within the merge radius of another as one pin holding both", function()
      routeOnly(function()
        ns.QuestObjectives:Refresh()
        expect(#drawn.objectives).to_equal(3)
        local front = drawn.objectives[1]
        expect(front.key).to_equal("objective:50:1:1413:0.300:0.300")
        expect(#front.members).to_equal(1)
        expect(front.members[1].key).to_equal("objective:56:1:1413:0.302:0.300")
      end)
    end)

    it("switches between every quest and the route's only with Objective areas for every quest in your log", function()
      withRoute(function()
        ns.Features:Set("questObjectivesAll", false)
        expect(last().data).to_equal({
          uiMapId = 1413,
          count = 4,
          dimmed = 0,
          scope = "route",
          sources = "Snapshot",
          shown = 0,
        })
        ns.Features:Set("questObjectivesAll", true)
        expect(last().data).to_equal({
          uiMapId = 1413,
          count = 6,
          dimmed = 2,
          scope = "all",
          sources = "Snapshot",
          shown = 0,
        })
      end)
    end)

    it(
      "marks none with the switch off while the route data is still loading, then the route's once it has loaded",
      function()
        routeOnly(function()
          ns.Facade.Route.Loading = function() return true end
          ns.QuestObjectives:Refresh()
          expect(#drawn.objectives).to_equal(0)
          ns.Facade.Route.Loading = function() return false end
          ns.QuestObjectives:Refresh()
          expect(#drawn.objectives).to_equal(3)
        end)
      end
    )

    it("marks every quest dimmed while the route data is still loading, then the route's in full color", function()
      withRoute(function()
        ns.Facade.Route.Loading = function() return true end
        ns.QuestObjectives:Refresh()
        expect({ last().data.count, last().data.dimmed }).to_equal({ 6, 6 })
        ns.Facade.Route.Loading = function() return false end
        ns.QuestObjectives:Refresh()
        expect({ last().data.count, last().data.dimmed }).to_equal({ 6, 2 })
      end)
    end)

    it(
      "marks every quest in the log, none dimmed, when the route gives no steps (complete mode, no route source)",
      function()
        routeOnly(function()
          window = nil
          ns.QuestObjectives:Refresh()
          expect(last().data).to_equal({
            uiMapId = 1413,
            count = 6,
            dimmed = 0,
            scope = "all",
            sources = "Snapshot",
            shown = 0,
          })
        end)
      end
    )
  end)
end)

describe("Quest tooltips", function()
  it("names the quest a mob is needed for with the objective's progress, and a drop with its chance", function()
    expect(ns.QuestTooltips:NpcLines(300)).to_equal({ { "Raptor Hunt: Kill Sunscale Raptor (2/6)", 1, 0.82, 0 } })
    expect(ns.QuestTooltips:NpcLines(301)).to_equal({ { "Raptor Hunt: Collect Raptor Claw, 35.5% drop", 1, 0.82, 0 } })
    expect(ns.QuestTooltips:NpcLines(999)).to_equal({})
  end)

  it(
    "lists the quests an NPC starts that the player can take, and the ones in the log it takes back",
    function()
      expect(ns.QuestTooltips:NpcLines(500)).to_equal({
        { "Starts [11] Help the Camp", 1, 1, 0 },
        { "Starts [10] Breadcrumb", 1, 1, 0 },
        { "Turn in Follow-up", 0.4, 1, 0.4 },
        { "Takes back Raptor Hunt", 0.7, 0.7, 0.7 },
      })
    end
  )
end)

describe("Quest nameplates", function()
  local plate = {}
  local function frame()
    local f = {}
    setmetatable(f, {
      __index = function()
        return function() return f end
      end,
    })
    return f
  end
  api.CreateFrame = function() return frame() end
  api.NameplateFor = function(unit)
    if unit == "nameplate1" then
      return plate, 300
    elseif unit == "nameplate2" then
      return plate, 999
    end
  end

  it("puts the icon on a needed mob's plate only, and never in an instance", function()
    ns.Events:Dispatch("NAME_PLATE_UNIT_ADDED", "nameplate1")
    ns.Events:Dispatch("NAME_PLATE_UNIT_ADDED", "nameplate2")
    expect({
      ns.QuestNameplates.icons.nameplate1 ~= nil,
      ns.QuestNameplates.icons.nameplate2 ~= nil,
      ns.QuestNameplates.count,
    }).to_equal({ true, false, 1 })
    ns.Events:Dispatch("NAME_PLATE_UNIT_REMOVED", "nameplate1")
    expect(ns.QuestNameplates.count).to_equal(0)
    api.InInstance = function() return true end
    ns.Events:Dispatch("NAME_PLATE_UNIT_ADDED", "nameplate1")
    api.InInstance = function() return false end
    expect(ns.QuestNameplates.count).to_equal(0)
  end)

  it("takes the icon off when its objective is done", function()
    ns.Events:Dispatch("NAME_PLATE_UNIT_ADDED", "nameplate1")
    objectiveDone["50:1"] = true
    ns.Events:Dispatch("QUEST_LOG_UPDATE")
    expect(ns.QuestNameplates.count).to_equal(0)
    objectiveDone["50:1"] = nil
  end)
end)

describe("Breadcrumb warning", function()
  it(
    "says once that taking the follow-up lost a breadcrumb the player could have taken, not one for another race",
    function()
      printed = {}
      ns.Events:Dispatch("QUEST_ACCEPTED", 51)
      ns.Events:Dispatch("QUEST_ACCEPTED", 51)
      expect(printed).to_equal({
        "Tauracle: you took Follow-up before its breadcrumb Breadcrumb; that breadcrumb's experience is now lost.",
      })
      local last = TauracleJournal.entries[#TauracleJournal.entries]
      expect({ last.kind, last.data.breadcrumb }).to_equal({ "breadcrumb-lost", 52 })
    end
  )

  it("says nothing when the breadcrumb is done or in the log", function()
    done[52] = true
    expect(ns.QuestBreadcrumbs:Missed(51)).to_equal({})
    done[52] = nil
  end)
end)

describe("Why a quest is or is not available", function()
  it("gives the quest and every rule it fails", function()
    local q, reasons = Tauracle.Quests:Why(54)
    expect(q.name).to_equal("Alliance Breadcrumb")
    expect(reasons).to_equal({ { "race", "not for your race" } })
    local _, none = Tauracle.Quests:Why(53)
    expect(none).to_equal({})
    expect(Tauracle.Quests:Why(9999)).to_be_nil()
  end)
end)

describe("Townsfolk pins", function()
  it("marks innkeepers friendly to the player and food vendors for the player's level", function()
    ns.Townsfolk:Refresh()
    local titles = {}
    for i, pin in ipairs(drawn.townsfolk) do
      titles[i] = pin.title
    end
    expect(titles).to_equal({ "Innkeeper Boorand", "Grub Vendor" })
    expect(drawn.townsfolk[2].lines[2][1]).to_equal("Food and drink for your level")
  end)

  it("counts a supply while its required level is within 20 below the player's", function()
    expect(ns.Townsfolk.SupplyVendors({ 4540, 4542 }, 12)).to_equal({ [600] = true })
    expect(ns.Townsfolk.SupplyVendors({ 4540, 4542 }, 25)).to_equal({ [600] = true, [601] = true })
    expect(ns.Townsfolk.SupplyVendors({ 4540, 4542 }, 26)).to_equal({ [601] = true })
  end)
end)
