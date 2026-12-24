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
-- loads: addon/Tauracle/Sources/NextStep/Adapter.lua
-- loads: addon/Tauracle/Features/Quests/Objectives.lua
-- loads: addon/Tauracle/Features/Quests/Spots.lua
-- loads: addon/Tauracle/Features/Quests/Share.lua
-- loads: addon/Tauracle/Features/Quests/Learn.lua
-- loads: addon/Tauracle/Sources/TauracleData/Adapter.lua
-- loads: tests/lua/support/Journal.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
local clock = 1000
api.Now = function() return clock end
api.InCombat = function() return false end
api.InInstance = function() return false end
api.After = function(_, fn) fn() end
api.PlayerMapId = function() return 1413 end

api.WorldToMap = function(inst, x, y, uiMapId)
  if inst ~= 1 or uiMapId ~= 1413 or x < 0 or x > 1000 or y < 0 or y > 1000 then return nil end
  return x / 1000, y / 1000
end
api.MapToWorld = function(uiMapId, x, y)
  if uiMapId == 1413 then return x * 1000, y * 1000, 1 end
end
local position, sub = { 520, 530, 1 }, "Field"
api.PlayerWorldPosition = function() return position[1], position[2], position[3] end
api.SubZoneText = function() return sub end

local log, objectives = { 50 }, { [50] = { { finished = false }, { finished = false } } }
api.QuestLogIds = function() return log end
api.QuestObjectives = function(q) return objectives[q] or {} end
api.QuestObjectiveDone = function(q, i) return objectives[q] and objectives[q][i] and objectives[q][i].finished end

TauracleData = { zones = { [17] = { 1413 }, [16593] = { 2400 } } }
ns.NextStepSeed = {
  version = "test",
  spots = {
    ["50:o1"] = { x = 500, y = 500, inst = 1, zone = 17 },
    ["50:o2"] = { x = 5, y = 6, inst = 2991, zone = 16593 },
    ["60:o1"] = { x = 100, y = 100, inst = 1, zone = 17, sub = "Fake Cave" },
  },
  entrances = { ["Fake Cave"] = { { x = 150, y = 150, inst = 1 } } },
  notes = { ["50:o1"] = "Up the hill" },
  ports = {},
  crossings = {},
}

local drawn = {}
ns.MapPins.renderer = {
  Clear = function(_, layer) drawn[layer] = {} end,
  Draw = function(_, layer, pin)
    drawn[layer] = drawn[layer] or {}
    table.insert(drawn[layer], pin)
  end,
}

local P = function(x, y) return { uiMapId = 1413, x = x, y = y } end
local quest = {
  id = 50,
  name = "Raptor Hunt",
  objectives = {
    { kind = "creature", name = "Raptor", count = 6, points = { P(0.3, 0.3), P(0.31, 0.3) } },
    { kind = "item", name = "Claw", count = 4, points = { P(0.4, 0.4) } },
  },
}
ns.Facade.Quests = { InLog = function() return { { value = quest, provenance = { sourceId = "Test" } } } end }

TauracleJournal = nil
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.NextStep)
registry:Load()
ns.Sources = registry

local last = ns.TestJournal.Last

local function pinsOn(map)
  local out = {}
  for _, pin in ipairs(ns.QuestObjectives:PinsFor(map)) do
    out[#out + 1] = pin.key
  end
  return out
end

describe("Next Step's shipped spots", function()
  it("are up as a source, counting the spots HereBeDragons cannot place, per instance", function()
    local e = last("source-status")
    expect(e.subject).to_equal("NextStep")
    expect(e.data.detail).to_equal("version=test spots=2/3 skipped=inst2991=1 caves=1 docks=0 crossings=0")
  end)

  it("answer for a placeable spot only, in world yards", function()
    expect(ns.QuestSpots:Best(50, 1)).to_equal({ x = 500, y = 500, inst = 1 })
    expect(ns.QuestSpots:Best(50, 2)).to_be_nil()
  end)

  it(
    "give the hints shipped for a quest",
    function() expect(registry:Ask("SpotSource", "Hints", 50).value).to_equal({ "Up the hill" }) end
  )
end)

describe("Next Step's shipped travel", function()
  it("places the ports and crossings whose areas have a map, and drops the rest", function()
    local seed, zones = ns.NextStepSeed, TauracleData.zones
    local ports, crossings = seed.ports, seed.crossings
    TauracleData.zones = { [17] = { 1413 }, [14] = { 1411 }, [209] = { 0 } }
    seed.ports = {
      { name = "Dock", kind = "boat", zone = 17, x = 50, y = 40 },
      { name = "Lost", kind = "boat", zone = 209, x = 1, y = 1 },
    }
    seed.crossings = {
      { a = 17, b = 14, zone = 17, x = 60, y = 20 },
      { a = 17, b = 209, zone = 17, x = 1, y = 1 },
      { a = 17, b = 14, zone = 99, x = 1, y = 1 },
    }
    local source = ns.SourceAdapters.NextStep.provides.SpotSource
    local placed = { source:Ports("Horde"), source:Crossings() }
    seed.ports, seed.crossings, TauracleData.zones = ports, crossings, zones
    expect(placed).to_equal({
      { { name = "Dock", kind = "boat", to = {}, point = { uiMapId = 1413, x = 0.5, y = 0.4 } } },
      { { a = 1413, b = 1411, point = { uiMapId = 1413, x = 0.6, y = 0.2 } } },
    })
  end)
end)

describe("Objective pins with a learned spot", function()
  it("show one pin at Next Step's spot instead of the spawn area, and the spawns where no spot is known", function()
    expect(pinsOn(1413)).to_equal({ "objective:50:1:spot", "objective:50:2:1413:0.400:0.400" })
    local pin = ns.QuestObjectives:PinsFor(1413)[1]
    expect({ pin.point.x, pin.point.y, pin.learned }).to_equal({ 0.5, 0.5, "seed" })
  end)

  it("show nothing for that objective on a map the spot is not on", function() expect(pinsOn(1412)).to_equal({}) end)

  it("prefer the player's own spot over Next Step's", function()
    ns.QuestSpots:Record(50, 1, { x = 600, y = 700, inst = 1 })
    local pin = ns.QuestObjectives:PinsFor(1413)[1]
    expect({ pin.point.x, pin.point.y, pin.learned }).to_equal({ 0.6, 0.7, "own" })
  end)
end)

describe("Own learning", function()
  it("notes a quest's objectives on the first look and records nothing", function()
    ns.QuestLearn.seen = {}
    ns.QuestLearn:Scan()
    expect(last("spot-learned")).to_be_nil()
  end)

  it("records where the player stands when an objective turns finished, with the spot's name", function()
    objectives[50][2].finished = true
    ns.QuestLearn:Scan()
    local e = last("spot-learned")
    expect({ e.subject, e.data.x, e.data.y, e.data.inst, e.data.sub, e.data.n }).to_equal({
      "50:o2",
      520,
      530,
      1,
      "Field",
      1,
    })
    expect(ns.QuestSpots:Best(50, 2)).to_equal({ x = 520, y = 530, inst = 1, sub = "Field", n = 1, t = 1000 })
  end)

  it("moves a spot towards a new one within 60 yards and replaces it from farther away", function()
    ns.QuestSpots:Record(50, 2, { x = 540, y = 530, inst = 1 })
    local spot = ns.QuestSpots:Best(50, 2)
    expect({ spot.x, spot.y, spot.n }).to_equal({ 530, 530, 2 })
    ns.QuestSpots:Record(50, 2, { x = 900, y = 900, inst = 1 })
    spot = ns.QuestSpots:Best(50, 2)
    expect({ spot.x, spot.y, spot.n }).to_equal({ 900, 900, 1 })
  end)

  it("learns nothing inside an instance", function()
    objectives[50][1].finished = false
    ns.QuestLearn:Scan()
    api.InInstance = function() return true end
    objectives[50][1].finished = true
    local before = #TauracleJournal.entries
    ns.QuestLearn:Scan()
    expect(#TauracleJournal.entries).to_equal(before)
    api.InInstance = function() return false end
  end)

  it("keeps at most CAP spots, dropping the oldest", function()
    local cap = ns.QuestSpots.CAP
    ns.QuestSpots.CAP = 3
    for key in pairs(ns.QuestSpots:Own()) do
      ns.QuestSpots:Own()[key] = nil
    end
    for q = 1, 4 do
      clock = 2000 + q
      ns.QuestSpots:Record(100 + q, 1, { x = q * 100, y = 0, inst = 1 })
    end
    local keys = {}
    for key in pairs(ns.QuestSpots:Own()) do
      keys[#keys + 1] = key
    end
    table.sort(keys)
    expect(keys).to_equal({ "102:o1", "103:o1", "104:o1" })
    ns.QuestSpots.CAP = cap
  end)

  it(
    "records a cave's entrance when the sub-zone turns into a cave's name, and Next Step's entrance otherwise",
    function()
      ns.QuestLearn.sub = nil
      sub = "Field"
      ns.QuestLearn:SubZone()
      expect(ns.QuestSpots:Entrance("Fake Cave", { x = 0, y = 0, inst = 1 })).to_equal({ x = 150, y = 150, inst = 1 })
      position, sub = { 200, 210, 1 }, "Fake Cave"
      ns.QuestLearn:SubZone()
      expect(last("cave-learned").subject).to_equal("Fake Cave")
      expect(ns.QuestSpots:Entrance("Fake Cave", { x = 0, y = 0, inst = 1 })).to_equal({
        x = 200,
        y = 210,
        inst = 1,
        n = 1,
      })
    end
  )

  it("never takes a sub-zone without a cave word for a cave", function()
    sub = "Field"
    ns.QuestLearn:SubZone()
    sub = "Crossroads"
    ns.QuestLearn:SubZone()
    expect(ns.QuestSpots:OwnEntrances()["Crossroads"]).to_be_nil()
    expect(ns.QuestSpots.IsCaveName("Jangolode Mine")).to_equal(true)
    expect(ns.QuestSpots.IsCaveName("Mineral Fields")).to_equal(false)
  end)
end)

describe("A shared spot's pin", function()
  local wolves = {
    id = 70,
    name = "Wolf Pelts",
    objectives = { { kind = "creature", name = "Wolf", count = 5, points = { P(0.9, 0.9) } } },
  }
  api.PlayerName = function() return "Me" end
  local function setup()
    ns.Facade.Quests = { InLog = function() return { { value = wolves, provenance = { sourceId = "Test" } } } end }
    ns.QuestShare:Clear()
    ns.QuestShare:Store()["70:o1"] = { Ann = { x = 300, y = 300, inst = 1, t = clock } }
  end
  local function texts(items)
    local out = {}
    for i, item in ipairs(items or {}) do
      out[i] = item.text
    end
    return out
  end

  it("shows one sender's spot at once, dimmed, saying who shared it", function()
    setup()
    local pin = ns.QuestObjectives:PinsFor(1413)[1]
    expect({ pin.key, pin.point.x, pin.learned, pin.dim }).to_equal({ "objective:70:1:spot", 0.3, "unverified", true })
    expect(pin.lines[3]).to_equal({ "Unverified: shared by Ann", 0.7, 0.7, 0.7 })
  end)

  it("offers Seen it only within the agree radius, which verifies the spot after the confirm", function()
    setup()
    position = { 400, 300, 1 }
    local pin = ns.QuestObjectives:PinsFor(1413)[1]
    expect(texts(select(2, ns.MapPins.Menu(pin)))).to_equal({ "Wrong spot" })
    position = { 340, 330, 1 }
    local title, items = ns.MapPins.Menu(pin)
    expect({ title, texts(items) }).to_equal({ "Wolf Pelts", { "Seen it", "Wrong spot" } })
    local asked, confirm = nil, ns.QuestObjectives.confirm
    ns.QuestObjectives.confirm = function(_, yes, onAnswer)
      asked = yes
      onAnswer(true)
    end
    items[1].run()
    ns.QuestObjectives.confirm = confirm
    pin = ns.QuestObjectives:PinsFor(1413)[1]
    expect({ asked, pin.learned, pin.dim, pin.lines[3][1] }).to_equal({
      "Seen it",
      "shared",
      nil,
      "Learned spot: where Ann finished it, checked by you",
    })
    expect(texts(select(2, ns.MapPins.Menu(pin)))).to_equal({ "Wrong spot" })
  end)

  it("Wrong spot hides it for the player and sends the dispute", function()
    setup()
    local offered
    ns.QuestSync = { Offer = function(_, e) offered = e end }
    local _, items = ns.MapPins.Menu(ns.QuestObjectives:PinsFor(1413)[1])
    items[#items].run()
    ns.QuestSync = nil
    expect(offered).to_equal({ questId = 70, index = 1, inst = 1, x = 300, y = 300, dispute = true })
    expect(pinsOn(1413)).to_equal({ "objective:70:1:1413:0.900:0.900" })
  end)

  it("turns verified when the player finishes the objective there", function()
    setup()
    log, objectives[70] = { 70 }, { { finished = false } }
    ns.QuestLearn.seen = {}
    ns.QuestLearn:Scan()
    position, objectives[70][1].finished = { 320, 310, 1 }, true
    ns.QuestLearn:Scan()
    expect(ns.QuestShare:Spot("70:o1").verified).to_equal(true)
    log = { 50 }
  end)
end)
