-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Guide.lua

-- Training stops and class quests put ahead of the guide's step (RoutePort.Priority). World points in yards; the
-- player stands at 0,0 and the guide's next step is 1000 yards east, so a point on that line is no detour at all.
local ns = __addon_ns
local Port, Guide = ns.RoutePort, ns.RouteGuide

local player, step = { x = 0, y = 0, inst = 1 }, { x = 1000, y = 0, inst = 1 }

-- A trainer `off` yards north of the walk's midpoint: the detour is twice the leg to it, less the straight part.
local function trainer(id, off)
  return { id = id, name = "Trainer " .. id, point = { uiMapId = 1456, x = 0.5, y = 0.5 }, world = { x = 500, y = off, inst = 1 } }
end

local function training(o)
  local t = { key = {}, minor = {}, keyNames = {}, minorNames = {}, waited = -1, affordable = true, minorAffordable = true,
    priceText = "1g", minorPriceText = "10s" }
  for k, v in pairs(o) do t[k] = v end
  return t
end

local function input(o)
  local i = { stops = true, classQuests = true, player = player, step = step, named = {}, trainers = {}, quests = {} }
  for k, v in pairs(o) do i[k] = v end
  return i
end

local bite = training({ key = { { spellId = 1328618, level = 24 } }, keyNames = { "Ferocious Bite" }, waited = 0 })

describe("Training stops", function()
  it("measures a detour as the extra walk through a point", function()
    expect(Guide.Detour(player, { x = 500, y = 0, inst = 1 }, step)).to_equal(0)
    expect(Guide.Detour(player, { x = 0, y = 0, inst = 2 }, step)).to_equal(math.huge)
    expect(Guide.Detour(player, { x = 300, y = 400, inst = 1 }, nil)).to_equal(500)
  end)

  it("sends the player to the trainer at once when a key spell has waited three levels, however far", function()
    local waited = training({ key = bite.key, keyNames = bite.keyNames, waited = 3 })
    local s = Port.Priority(input({ training = waited, trainers = { trainer(3033, 20000) } }))
    expect(s.id).to_equal("tauracle:train:3033")
    expect(s.text).to_equal("Train at Trainer 3033")
    expect(s.reason).to_equal("Train: Ferocious Bite (key for your plan), 1g")
    expect(s.point).to_equal({ uiMapId = 1456, zx = 0.5, zy = 0.5 })
    expect(s.elements).to_equal({})
  end)

  it("stops for a key spell just due only when a trainer is a short detour away", function()
    expect(Port.Priority(input({ training = bite, trainers = { trainer(1, 300) } })).id).to_equal("tauracle:train:1")
    expect(Port.Priority(input({ training = bite, trainers = { trainer(1, 3000) } }))).to_be_nil()
  end)

  it("picks the trainer with the shortest detour", function()
    local s = Port.Priority(input({ training = bite, trainers = { trainer(7, 300), trainer(9, 100) } }))
    expect(s.id).to_equal("tauracle:train:9")
  end)

  it("leaves a minor spell for a trainer on the way: none for one across town, a stop for one beside the route", function()
    local thorns = training({ minor = { { spellId = 782, level = 24 } }, minorNames = { "Thorns" } })
    expect(Port.Priority(input({ training = thorns, trainers = { trainer(1, 400) } }))).to_be_nil()
    local s = Port.Priority(input({ training = thorns, trainers = { trainer(1, 50) } }))
    expect(s.reason).to_equal("Train: Thorns, 10s")
  end)

  it("trains the minor spells too on a key stop the player can pay for", function()
    local both = training({ key = bite.key, keyNames = bite.keyNames, waited = 0, minor = { { spellId = 782 } }, minorNames = { "Thorns" } })
    expect(Port.Priority(input({ training = both, trainers = { trainer(1, 100) } })).reason).to_equal("Train: Ferocious Bite, Thorns (key for your plan), 1g")
  end)

  it("makes no stop without the money, and says how much is missing", function()
    local poor = training({ key = bite.key, keyNames = bite.keyNames, waited = 3, affordable = false, needText = "40s" })
    local s, note = Port.Priority(input({ training = poor, trainers = { trainer(1, 0) } }))
    expect(s).to_be_nil()
    expect(note).to_equal("Train Ferocious Bite once you have 1g (need 40s more)")
  end)

  it("inserts nothing with the switch off", function()
    local waited = training({ key = bite.key, keyNames = bite.keyNames, waited = 3 })
    expect(Port.Priority(input({ stops = false, training = waited, trainers = { trainer(1, 0) } }))).to_be_nil()
  end)
end)

describe("The trainer the player asks for in the Training tab", function()
  it("is the one on the player's own map, else the shortest detour, with no money or switch needed", function()
    local here = trainer(5, 900)
    here.here = true
    local s = Port.TrainerStop(input({ stops = false, trainers = { trainer(7, 300), here } }), "Frostbolt")
    expect({ s.id, s.text, s.reason, s.trip }).to_equal({ "tauracle:chosen-train:5", "Train at Trainer 5",
      "Train: Frostbolt (you chose it in the Training tab)", nil })
    expect(Port.TrainerStop(input({ trainers = { trainer(7, 300), trainer(9, 100) } }), "Frostbolt").id).to_equal("tauracle:chosen-train:9")
  end)

  it("names the hearth to a trainer's town off the player's map, and is nil with no trainer known", function()
    local t = trainer(331, 20000)
    t.town, t.places = "Orgrimmar", { Orgrimmar = true }
    local s = Port.TrainerStop(input({ hearth = { ready = true, place = "Orgrimmar" }, trainers = { t } }), "Charge")
    expect({ s.text, s.trip, s.travel }).to_equal({ "Train Charge: hearth to Orgrimmar", "hearth", "Use your hearthstone: it is bound in Orgrimmar" })
    expect(Port.TrainerStop(input({}), "Charge")).to_be_nil()
  end)
end)

describe("Training stops a hearth or flight away", function()
  -- Druid trainers stand in Thunder Bluff and Moonglade only: far from the route, so only a quick trip brings them close.
  local function far(id, town, o)
    local t = trainer(id, 20000)
    t.town, t.places = town, { [town] = true }
    for k, v in pairs(o or {}) do t[k] = v end
    return t
  end
  local both = training({ key = bite.key, keyNames = bite.keyNames, waited = 0, minor = { { spellId = 782 } }, minorNames = { "Thorns" } })

  it("takes the trainer on the player's own map over a nearer one on another map, however far, with no trip", function()
    -- In Thunder Bluff: Sheal Runetotem on its map (1456), Hana Lighthoof's spawn on Mulgore's (1412) nearer the player.
    local sheal = far(3034, "Thunder Bluff", { here = true, flight = "Thunder Bluff, Mulgore" })
    local hana = trainer(262560, 10)
    hana.town = "Mulgore"
    local s = Port.Priority(input({ training = bite, trainers = { hana, sheal } }))
    expect({ s.id, s.text, s.travel, s.trip }).to_equal({ "tauracle:train:3034", "Train at Trainer 3034", nil, nil })
    expect(s.fly).to_equal({ to = "Thunder Bluff, Mulgore", town = "Thunder Bluff" })
    expect(Port.Priority(input({ training = bite, trainers = { hana, far(3034, "Thunder Bluff") } })).id).to_equal("tauracle:train:262560")
  end)

  it("tells the flight automation where a stop reached by flight lands, for any class and faction", function()
    local mage = training({ key = { { spellId = 10 } }, keyNames = { "Blizzard" }, waited = 0 })
    local s = Port.Priority(input({ training = mage, trainers = { far(331, "Stormwind City", { flight = "Stormwind, Elwynn" }) } }))
    expect({ s.trip, s.fly }).to_equal({ "fly", { to = "Stormwind, Elwynn", town = "Stormwind City" } })
  end)

  it("stops at the level-up when the hearth is ready and bound in the trainer's town", function()
    local s = Port.Priority(input({ training = both, hearth = { ready = true, place = "Thunder Bluff" }, trainers = { far(3033, "Thunder Bluff") } }))
    expect(s.id).to_equal("tauracle:train:3033")
    expect(s.text).to_equal("Train Ferocious Bite: hearth to Thunder Bluff")
    expect(s.reason).to_equal("Train: Ferocious Bite, Thorns (key for your plan), 1g")
    expect(s.point).to_equal({ uiMapId = 1456, zx = 0.5, zy = 0.5 })
  end)

  it("counts a bind in a place on the trainer's map, such as Nighthaven for Moonglade", function()
    local moonglade = far(12042, "Moonglade", { places = { Moonglade = true, Nighthaven = true } })
    local s = Port.Priority(input({ training = bite, hearth = { ready = true, place = "Nighthaven" }, trainers = { moonglade } }))
    expect(s.text).to_equal("Train Ferocious Bite: hearth to Moonglade")
  end)

  it("waits while the hearth is on cooldown and no flight path to the town is known", function()
    expect(Port.Priority(input({ training = bite, hearth = { ready = false, place = "Thunder Bluff" }, trainers = { far(3033, "Thunder Bluff") } })))
      .to_be_nil()
    expect(Port.Priority(input({ training = bite, hearth = { ready = true, place = "The Crossroads" }, trainers = { far(3033, "Thunder Bluff") } })))
      .to_be_nil()
  end)

  it("stops with a flight when the player knows the flight path to the trainer's town", function()
    local s = Port.Priority(input({ training = bite, hearth = { ready = false, place = "The Crossroads" },
      trainers = { far(3033, "Thunder Bluff", { flight = true }) } }))
    expect(s.text).to_equal("Train Ferocious Bite: fly to Thunder Bluff")
  end)

  it("takes the hearth over a flight, to the trainer the hearth reaches", function()
    local s = Port.Priority(input({ training = bite, hearth = { ready = true, place = "Nighthaven" },
      trainers = { far(3033, "Thunder Bluff", { flight = true }), far(12042, "Moonglade", { places = { Nighthaven = true } }) } }))
    expect(s.id).to_equal("tauracle:train:12042")
  end)

  it("still offers the quick trip a level after the spell came due, and keeps a near trainer's plain stop", function()
    local later = training({ key = bite.key, keyNames = bite.keyNames, waited = 1 })
    expect(Port.Priority(input({ training = later, trainers = { far(3033, "Thunder Bluff", { flight = true }) } })).text)
      .to_equal("Train Ferocious Bite: fly to Thunder Bluff")
    local near = far(1, "Thunder Bluff", { flight = true })
    near.world = { x = 500, y = 100, inst = 1 }
    expect(Port.Priority(input({ training = bite, trainers = { near } })).text).to_equal("Train at Trainer 1")
  end)

  it("says the hearth or flight first for a long-waited key spell whose trainer is far, and names the travel leg", function()
    local waited = training({ key = bite.key, keyNames = bite.keyNames, waited = 3 })
    local s = Port.Priority(input({ training = waited, hearth = { ready = true, place = "Thunder Bluff" }, trainers = { far(3034, "Thunder Bluff") } }))
    expect({ s.text, s.travel }).to_equal({ "Train Ferocious Bite: hearth to Thunder Bluff",
      "Use your hearthstone: it is bound in Thunder Bluff" })
    local flown = Port.Priority(input({ training = waited, trainers = { far(3034, "Thunder Bluff", { flight = true }) } }))
    expect({ flown.text, flown.travel }).to_equal({ "Train Ferocious Bite: fly to Thunder Bluff",
      "Fly to Thunder Bluff from a flight master (you know its flight path)" })
    local walked = Port.Priority(input({ training = waited, trainers = { far(3034, "Thunder Bluff") } }))
    expect({ walked.text, walked.travel }).to_equal({ "Train at Trainer 3034", nil })
  end)

  it("labels an inserted stop by what it is instead of a step number", function()
    local waited = training({ key = bite.key, keyNames = bite.keyNames, waited = 3 })
    expect(Port.Priority(input({ training = waited, trainers = { trainer(1, 0) } })).label).to_equal("Train")
  end)

  it("makes no quick trip for minor spells alone", function()
    local thorns = training({ minor = { { spellId = 782, level = 24 } }, minorNames = { "Thorns" } })
    expect(Port.Priority(input({ training = thorns, hearth = { ready = true, place = "Thunder Bluff" }, trainers = { far(1, "Thunder Bluff") } })))
      .to_be_nil()
  end)
end)

describe("Class quests first", function()
  -- Cat Form is quest-taught on Forever (WhatsTraining questSpells DRUID[768]: quest 98362 for Tauren, level 20).
  local cat = { spellId = 768, name = "Cat Form", key = true, waited = 3, questId = 98362, kind = "accept", questName = "The Great Cat Spirit",
    point = { uiMapId = 1450, x = 0.4, y = 0.5 }, world = { x = 0, y = 30000, inst = 1 }, chain = { 98362 } }
  local poison = { spellId = 8946, name = "Cure Poison", key = false, waited = 9, questId = 6130, kind = "accept", questName = "Power over Poison",
    point = { uiMapId = 1456, x = 0.7, y = 0.3 }, world = { x = 500, y = 2000, inst = 1 }, chain = { 6130 } }

  it("puts a key class quest the player can take ahead of the guide, however far", function()
    local s = Port.Priority(input({ quests = { cat } }))
    expect(s.id).to_equal("tauracle:classquest:98362")
    expect(s.text).to_be_nil()
    expect(s.reason).to_equal("Class quest: Cat Form (key for your plan)")
    expect(s.elements).to_equal({ { kind = "accept", questId = 98362, text = "The Great Cat Spirit" } })
    expect(s.point).to_equal({ uiMapId = 1450, zx = 0.4, zy = 0.5 })
    expect(s.label).to_equal("Class quest")
  end)

  it("takes a minor class quest only near the route", function()
    expect(Port.Priority(input({ quests = { poison } }))).to_be_nil()
    local near = {}
    for k, v in pairs(poison) do near[k] = v end
    near.world = { x = 500, y = 100, inst = 1 }
    expect(Port.Priority(input({ quests = { near } })).reason).to_equal("Class quest: Cure Poison")
  end)

  it("leaves a class quest to the guide when a step further on names any quest of its chain", function()
    expect(Port.Priority(input({ quests = { cat }, named = { [98362] = true } }))).to_be_nil()
  end)

  it("ranks a key class quest above a key spell just due, and a long-waited key spell's nearer trainer above a far quest", function()
    expect(Port.Priority(input({ quests = { cat }, training = bite, trainers = { trainer(1, 100) } })).id).to_equal("tauracle:classquest:98362")
    local waited = training({ key = bite.key, keyNames = bite.keyNames, waited = 2 })
    expect(Port.Priority(input({ quests = { cat }, training = waited, trainers = { trainer(1, 100) } })).id).to_equal("tauracle:train:1")
  end)

  it("inserts nothing with the switch off", function()
    expect(Port.Priority(input({ classQuests = false, quests = { cat } }))).to_be_nil()
  end)
end)

-- A flight path the character lacks, put ahead of the guide's step when its flight master is a short detour (owner,
-- 2026-11-22: "hey grab the flight path nearby, cause I totally would have missed this"). Faction, class and race play
-- no part here: Flights:Unlearned hands over only the masters the character's faction can use.
describe("Flight paths on the way", function()
  local function fm(id, name, town, off)
    return { id = id, name = name, town = town, location = town .. ", Somewhere", point = { uiMapId = 1442, x = 0.45, y = 0.6 },
      world = { x = 500, y = off, inst = 1 } }
  end

  it("gets a flight path the character lacks whose flight master is a short detour, the arrow on him", function()
    local s = Port.Priority(input({ stops = false, classQuests = false, flightPaths = true,
      unlearned = { fm(4312, "Tharm", "Sun Rock Retreat", 20) } }))
    expect(s.id).to_equal("tauracle:fp:4312")
    expect(s.label).to_equal("Flight path")
    expect(s.reason).to_equal("Get the Sun Rock Retreat flight path (Tharm)")
    expect(s.elements).to_equal({ { kind = "fp", location = "Sun Rock Retreat, Somewhere" } })
    expect(s.point).to_equal({ uiMapId = 1442, zx = 0.45, zy = 0.6 })
  end)

  it("works the same for an Alliance flight master, and takes the nearer of two", function()
    local s = Port.Priority(input({ stops = false, classQuests = false, flightPaths = true,
      unlearned = { fm(4407, "Teloren", "Stonetalon Peak", 150), fm(4267, "Daelyshia", "Astranaar", 50) } }))
    expect(s.reason).to_equal("Get the Astranaar flight path (Daelyshia)")
  end)

  it("leaves one far off the route, and all with the switch off", function()
    expect(Port.Priority(input({ stops = false, classQuests = false, flightPaths = true, unlearned = { fm(1, "Far", "Far Town", 2000) } })))
      .to_be_nil()
    expect(Port.Priority(input({ stops = false, classQuests = false, flightPaths = false, unlearned = { fm(4312, "Tharm", "Sun Rock Retreat", 20) } })))
      .to_be_nil()
  end)
end)

-- A finished quest's turn-in, put ahead of the guide's step when its finisher is a short detour (owner, 2026-11-19:
-- "Turn in on the way"). The finisher stands `off` yards north of the walk's midpoint.
describe("Turn-ins on the way", function()
  local function keg(off)
    return { questId = 819, questName = "Chen's Empty Keg", point = { uiMapId = 1413, x = 0.52, y = 0.3 }, world = { x = 500, y = off, inst = 1 } }
  end

  it("turns in a finished quest whose finisher is a short detour, as a step before the guide's", function()
    local s = Port.Priority(input({ turnIns = true, turnins = { keg(150) } }))
    expect(s.id).to_equal("tauracle:turnin:819")
    expect(s.reason).to_equal("Turn in: Chen's Empty Keg (on the way)")
    expect(s.elements).to_equal({ { kind = "turnin", questId = 819 } })
    expect(s.point).to_equal({ uiMapId = 1413, zx = 0.52, zy = 0.3 })
    expect(s.label).to_equal("Turn in")
  end)

  it("names who takes the quest and in which zone, when the data knows the finisher", function()
    local kaya = { questId = 6523, questName = "Protect Kaya", by = "Kaya Flathoof", zone = "The Barrens",
      point = { uiMapId = 1413, x = 0.352, y = 0.278 }, world = { x = 500, y = 150, inst = 1 } }
    local s = Port.Priority(input({ turnIns = true, turnins = { kaya } }))
    expect(s.reason).to_equal("Turn in Protect Kaya to Kaya Flathoof in The Barrens (on the way)")
  end)

  it("names no finisher the quest's own name already names", function()
    local ziz = { questId = 1483, questName = "Ziz Fizziks", by = "Ziz Fizziks", zone = "Stonetalon Mountains",
      point = { uiMapId = 1442, x = 0.59, y = 0.626 }, world = { x = 500, y = 150, inst = 1 } }
    expect(Port.Priority(input({ turnIns = true, turnins = { ziz } })).reason).to_equal("Turn in Ziz Fizziks in Stonetalon Mountains (on the way)")
  end)

  it("names the zone when the data knows no finisher", function()
    local keg = keg(150)
    keg.zone = "The Barrens"
    expect(Port.Priority(input({ turnIns = true, turnins = { keg } })).reason).to_equal("Turn in Chen's Empty Keg in The Barrens (on the way)")
  end)

  it("says on the way only for a finisher near the player, not one by a far next step", function()
    local far = { questId = 6629, questName = "Kill Grundig Darkcloud", point = { uiMapId = 1442, x = 0.6, y = 0.6 },
      world = { x = 4000, y = 50, inst = 1 } }
    local s = Port.Priority(input({ turnIns = true, turnins = { far }, step = { x = 5000, y = 0, inst = 1 } }))
    expect(s.reason).to_equal("Turn in: Kill Grundig Darkcloud (near your next step)")
  end)

  it("leaves one far off the route, one the guide turns in further on, and all with the switch off", function()
    expect(Port.Priority(input({ turnIns = true, turnins = { keg(2000) } }))).to_be_nil()
    expect(Port.Priority(input({ turnIns = true, turnins = { keg(150) }, named = { [819] = true } }))).to_be_nil()
    expect(Port.Priority(input({ turnIns = false, turnins = { keg(150) } }))).to_be_nil()
  end)

  it("ranks below a key spell's training stop and beside the minor stops by detour", function()
    expect(Port.Priority(input({ turnIns = true, turnins = { keg(150) }, training = bite, trainers = { trainer(1, 300) } })).id)
      .to_equal("tauracle:train:1")
  end)

  it("measures how far off a walk through the next steps a finisher stands", function()
    local walk = { player, step, { x = 1000, y = 1000, inst = 1 } }
    expect(Port.OnTheWay(walk, { { x = 1000, y = 500, inst = 1 } })).to_equal(0)
    expect(Port.OnTheWay(walk, { { x = 0, y = 0, inst = 2 } })).to_equal(math.huge)
    expect(Port.TURNIN_DETOUR).to_equal(400)
  end)
end)
