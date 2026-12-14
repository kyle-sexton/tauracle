-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Guide.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Features/Route/Pins.lua

local ns = __addon_ns
local Port, Guide, Pins = ns.RoutePort, ns.RouteGuide, ns.RoutePins

local player, step = { x = 0, y = 0, inst = 1 }, { x = 1000, y = 0, inst = 1 }

local function trainer(id, off)
  return { id = id, name = "Trainer " .. id, point = { uiMapId = 1456, x = 0.5, y = 0.5 }, world = { x = 500, y = off, inst = 1 } }
end

local function training(o)
  local t = { key = {}, minor = {}, keyNames = {}, minorNames = {}, waited = -1, affordable = true, minorAffordable = true,
    priceText = "1g", minorPriceText = "10s", keyCost = "1 skill, 1g", minorCost = "1 skill, 10s", allCost = "2 skills, 1g 10s" }
  for k, v in pairs(o) do t[k] = v end
  return t
end

local function input(o)
  local i = { stops = true, classQuests = "way", player = player, step = step, named = {}, trainers = {}, quests = {} }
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
    expect(s.reason).to_equal("1 skill, 1g: Ferocious Bite (key for your plan)")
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
    expect(s.reason).to_equal("1 skill, 10s: Thorns")
  end)

  it("trains the minor spells too on a key stop the player can pay for, at the cost of every spell it names", function()
    local both = training({ key = bite.key, keyNames = bite.keyNames, waited = 0, minor = { { spellId = 782 } }, minorNames = { "Thorns" } })
    expect(Port.Priority(input({ training = both, trainers = { trainer(1, 100) } })).reason)
      .to_equal("2 skills, 1g 10s: Ferocious Bite (key for your plan), also Thorns")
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
    expect(s.reason).to_equal("2 skills, 1g 10s: Ferocious Bite (key for your plan), also Thorns")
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

  it("flies to the trainer nearest the flight's landing, not the one a straight line from the player favors", function()
    local landing = { x = 500, y = 20000, inst = 1 }
    local hana = far(262560, "Mulgore", { flight = "Thunder Bluff, Mulgore", landing = landing })
    hana.world = { x = 500, y = 19300, inst = 1 }
    local turak = far(3033, "Thunder Bluff", { flight = "Thunder Bluff, Mulgore", landing = landing })
    turak.world = { x = 500, y = 20100, inst = 1 }
    expect(Port.Priority(input({ training = bite, trainers = { hana, turak } })).id).to_equal("tauracle:train:3033")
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

describe("Class quests", function()
  -- The classQuests choice (Training/Options.lua). On the way, a class quest is offered by the training stops' reach
  -- rule: within KEY_DETOUR (800 yards) of the walk, a key one within twice that or a hearth or flight away; one not
  -- offered is left for later. Right away offers each one the guide does not name, however far; Off none. Fixtures
  -- span classes and both factions; the quest ids follow WhatsTraining questSpells and RestedXP's guides where they
  -- name one.
  local function quest(o)
    local q = { waited = 0, kind = "accept", point = { uiMapId = 1450, x = 0.3652, y = 0.401 }, world = { x = 500, y = 0, inst = 1 } }
    for k, v in pairs(o) do q[k] = v end
    q.chain = q.chain or { q.questId }
    return q
  end
  local fixtures = {
    -- The live case (2026-12-03): a level-26 Tauren druid in Ashenvale, the pendant at the Shrine of Remulos in Moonglade.
    { faction = "Horde", q = quest({ spellId = 1066, name = "Aquatic Form", key = true, waited = 10, questId = 30,
      questName = "Trial of the Sea Lion", town = "Moonglade", places = { Moonglade = true, Nighthaven = true }, chain = { 31, 30 } }) },
    { faction = "Alliance", q = quest({ spellId = 768, name = "Cat Form", key = true, questId = 98397, questName = "The Great Cat Spirit",
      town = "Darnassus", places = { Darnassus = true } }) },
    { faction = "Horde", q = quest({ spellId = 71, name = "Defensive Stance", key = true, questId = 1505, questName = "Veteran Uzzek",
      point = { uiMapId = 1413, x = 0.6, y = 0.4 }, town = "The Barrens", places = { ["The Crossroads"] = true } }) },
    { faction = "Alliance", q = quest({ spellId = 697, name = "Summon Voidwalker", key = false, questId = 1688, questName = "Surena Caledon",
      point = { uiMapId = 1453, x = 0.3, y = 0.7 }, town = "Stormwind City", places = { ["Stormwind City"] = true } }) },
    { faction = "Horde", q = quest({ spellId = 8946, name = "Cure Poison", key = false, questId = 6130, questName = "Power over Poison",
      point = { uiMapId = 1456, x = 0.7, y = 0.3 }, town = "Thunder Bluff", places = { ["Thunder Bluff"] = true } }) },
  }
  -- The quest `off` yards north of the walk's midpoint (detour = 2 * sqrt(500^2 + off^2) - 1000): 100 -> 20,
  -- 600 -> 562, 800 -> 887, 1100 -> 1416, 1300 -> 1785, 2000 -> 3123, 30000 -> far; nil: no point known.
  local function at(q, off, o)
    local c = {}
    for k, v in pairs(q) do c[k] = v end
    c.world = off and { x = 500, y = off, inst = 1 } or nil
    for k, v in pairs(o or {}) do c[k] = v end
    return c
  end
  -- { what, key (nil: key or not), off, quest fields, input fields, offered, trip, later }, one table per choice of the
  -- classQuests setting (Training/Options.lua); `later`: the quest is left for later (the step frame's dim line and its
  -- map pin). "@town" is the quest's town, "@chain" its chain's first quest.
  local cases = {
    way = {
      { "a key quest far off with no quick travel", true, 30000, nil, { hearth = { ready = true, place = "Orgrimmar" } }, false, nil, true },
      { "a key quest far off with the hearth on cooldown and no flight", true, 30000, nil, { hearth = { ready = false, place = "@town" } }, false, nil, true },
      { "a key quest far off whose town the hearth reaches", true, 30000, nil, { hearth = { ready = true, place = "@town" } }, true, "hearth" },
      { "a key quest far off whose town a known flight reaches", true, 30000, { flight = "Town, Zone" }, {}, true, "fly" },
      { "a key quest within KEY_DETOUR", true, 600, nil, {}, true },
      { "a key quest just beyond KEY_DETOUR, within twice it", true, 800, nil, {}, true },
      { "a key quest near twice KEY_DETOUR", true, 1100, nil, {}, true },
      { "a key quest beyond twice KEY_DETOUR", true, 1300, nil, {}, false, nil, true },
      { "a key quest with no point known", true, nil, nil, {}, false, nil, true },
      { "a non-key quest within MINOR_DETOUR", false, 100, nil, {}, true },
      { "a non-key quest within KEY_DETOUR, its limit", false, 600, nil, {}, true },
      { "a non-key quest beyond KEY_DETOUR", false, 800, nil, {}, false, nil, true },
      { "a non-key quest far off, however quick the trip", false, 30000, { flight = "Town, Zone" }, { hearth = { ready = true, place = "@town" } }, false, nil, true },
      { "a quest within reach that a later guide step names", nil, 100, nil, { named = "@chain" }, false },
      { "a far quest that a later guide step names", nil, 30000, nil, { named = "@chain" }, false },
    },
    now = {
      { "a quest far off with no quick travel", nil, 30000, nil, { hearth = { ready = true, place = "Orgrimmar" } }, true },
      { "a quest far off whose town the hearth reaches", nil, 30000, nil, { hearth = { ready = true, place = "@town" } }, true, "hearth" },
      { "a quest far off whose town a known flight reaches", nil, 30000, { flight = "Town, Zone" }, {}, true, "fly" },
      { "a quest beyond twice KEY_DETOUR", nil, 1300, { flight = "Town, Zone" }, {}, true, "fly" },
      { "a quest within KEY_DETOUR, with no trip however quick", nil, 600, { flight = "Town, Zone" }, { hearth = { ready = true, place = "@town" } }, true },
      { "a quest with no point known", nil, nil, nil, {}, true },
      { "a quest that a later guide step names", nil, 30000, nil, { named = "@chain" }, false },
    },
    off = {
      { "a quest within reach", nil, 100, nil, {}, false },
      { "a quest far off whose town the hearth reaches", nil, 30000, nil, { hearth = { ready = true, place = "@town" } }, false },
    },
  }
  local NAMES = { way = "On the way", now = "Right away", off = "Off" }

  for _, mode in ipairs({ "way", "now", "off" }) do
    for _, f in ipairs(fixtures) do
      for _, c in ipairs(cases[mode]) do
        local what, key, off, fields, extra, offered, how, left = c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8]
        if key == nil or key == f.q.key then
          it(string.format("%s: %s %s (%s, %s)", NAMES[mode], offered and "offers" or (left and "leaves for later" or "leaves"), what, f.faction, f.q.name), function()
            local q = at(f.q, off, fields)
            local o = { quests = { q }, classQuests = mode }
            for k, v in pairs(extra) do o[k] = v end
            if o.hearth and o.hearth.place == "@town" then o.hearth = { ready = o.hearth.ready, place = q.town } end
            if o.named == "@chain" then o.named = { [q.chain[1]] = true } end
            local s, _, later = Port.Priority(input(o))
            if left then
              expect({ later.questId, later.text }).to_equal({ q.questId, "Later: class quest " .. q.questName .. " (" .. q.town .. ")" })
              expect(#Pins.Later(later)).to_equal(1)
            else
              expect(later).to_be_nil()
              expect(Pins.Later(later)).to_equal({})
            end
            if not offered then
              expect(s).to_be_nil()
              return
            end
            expect({ s.id, s.label, s.reason, s.trip }).to_equal({ "tauracle:classquest:" .. q.questId, "Class quest",
              "Class quest: " .. q.name .. (q.key and " (key for your plan)" or ""), how })
            expect(s.elements).to_equal({ { kind = "accept", questId = q.questId, text = q.questName } })
            expect(s.point).to_equal({ uiMapId = q.point.uiMapId, zx = q.point.x, zy = q.point.y })
            if how == "hearth" then expect(s.travel).to_equal("Use your hearthstone: it is bound in " .. q.town) end
            if how == "fly" then
              expect({ s.travel, s.fly }).to_equal({ "Fly to " .. q.town .. " from a flight master (you know its flight path)",
                { to = "Town, Zone", town = q.town } })
            end
            if not how then expect(s.travel).to_be_nil() end
          end)
        end
      end
    end
  end

  -- The dim line names one quest: a key one over the others, then the nearest, then the lowest id; "(+n)" counts the
  -- rest left for later. A quest the route offers, or the guide names further on, is not counted.
  local later = {
    { "names the key quest over a nearer non-key one, and counts the rest",
      { { 1, 30000 }, { 4, 800 }, { 5, 30000 } }, {}, 30, "Trial of the Sea Lion (Moonglade) (+2)" },
    { "names the nearer of two non-key quests", { { 5, 30000 }, { 4, 800 } }, {}, 1688, "Surena Caledon (Stormwind City) (+1)" },
    { "names the lower id of two key quests the same way off", { { 3, 1300 }, { 2, 1300 } }, {}, 1505, "Veteran Uzzek (The Barrens) (+1)" },
    { "names the nearer key quest, both far", { { 2, 30000 }, { 3, 1300 } }, {}, 1505, "Veteran Uzzek (The Barrens) (+1)" },
    { "leaves out the quest it offers", { { 2, 600 }, { 4, 800 } }, {}, 1688, "Surena Caledon (Stormwind City)" },
    { "leaves out a quest the guide names further on", { { 1, 30000 }, { 5, 30000 } }, { named = { [31] = true } }, 6130,
      "Power over Poison (Thunder Bluff)" },
    { "names no zone when the quest's map has no name", { { 4, 800, { town = false } } }, {}, 1688, "Surena Caledon" },
  }
  for _, c in ipairs(later) do
    it("On the way: the Later line " .. c[1], function()
      local qs = {}
      for i, spec in ipairs(c[2]) do
        qs[i] = at(fixtures[spec[1]].q, spec[2], spec[3])
        if qs[i].town == false then qs[i].town = nil end
      end
      local o = { quests = qs }
      for k, v in pairs(c[3]) do o[k] = v end
      local _, _, left = Port.Priority(input(o))
      expect({ left.questId, left.text }).to_equal({ c[4], "Later: class quest " .. c[5] })
      local pin = Pins.Later(left, { sourceId = "Tauracle" })[1]
      expect({ pin.key, pin.point, pin.dim, pin.minimap, pin.lines[2][1] }).to_equal({ "route-later:" .. c[4], left.point, true, false, left.text })
    end)
  end

  it("Right away: names nothing for later, every open quest being a step", function()
    local qs = { at(fixtures[1].q, 30000), at(fixtures[4].q, 31000) }
    local s, _, left = Port.Priority(input({ quests = qs, classQuests = "now" }))
    expect(s.id).to_equal("tauracle:classquest:30")
    expect(left).to_be_nil()
  end)

  it("Right away: puts a far non-key class quest ahead of a key spell just due beside the route", function()
    local s = Port.Priority(input({ quests = { at(fixtures[5].q, 30000) }, classQuests = "now", training = bite, trainers = { trainer(1, 100) } }))
    expect(s.id).to_equal("tauracle:classquest:6130")
    expect(Port.Priority(input({ quests = { at(fixtures[5].q, 30000) }, training = bite, trainers = { trainer(1, 100) } })).id).to_equal("tauracle:train:1")
  end)

  it("ranks a reachable key class quest above a key spell just due, and a long-waited key spell's trainer above a far quest", function()
    local cat = at(fixtures[2].q, 600)
    expect(Port.Priority(input({ quests = { cat }, training = bite, trainers = { trainer(1, 100) } })).id).to_equal("tauracle:classquest:98397")
    local waited = training({ key = bite.key, keyNames = bite.keyNames, waited = 2 })
    expect(Port.Priority(input({ quests = { at(cat, 30000) }, training = waited, trainers = { trainer(1, 100) } })).id).to_equal("tauracle:train:1")
  end)

  -- Live, 2026-12-03: the Sea Lion stop and the guide's step #28 took turns. With distance now deciding, a walk back
  -- and forth across the limit must not swap them: the route feeds back the stop it shows (`shown`), which keeps its
  -- place up to STAY (1.5) times its limit; a stop not shown is judged on the plain limit, so the same input always
  -- gives the same answer. A key quest's limit is twice a non-key one's, so its camp lies farther out.
  it("keeps a shown class quest while the player walks back and forth across the limit", function()
    local walk = { { x = 0, y = 0, inst = 1 }, { x = 0, y = -60, inst = 1 }, { x = 0, y = 0, inst = 1 }, { x = 0, y = -60, inst = 1 } }
    local camps = { [true] = { x = 500, y = 1180, inst = 1 }, [false] = { x = 500, y = 736, inst = 1 } }
    expect(math.floor(Guide.Detour(walk[1], camps[false], step))).to_equal(779)
    expect(math.floor(Guide.Detour(walk[2], camps[false], step))).to_equal(827)
    expect(math.floor(Guide.Detour(walk[1], camps[true], step))).to_equal(1563)
    expect(math.floor(Guide.Detour(walk[2], camps[true], step))).to_equal(1616)
    for _, f in ipairs({ fixtures[1], fixtures[3], fixtures[4], fixtures[5] }) do
      local q = at(f.q, 0, { world = camps[f.q.key] })
      local seen, shown = {}, nil
      for i, p in ipairs(walk) do
        local s = Port.Priority(input({ player = p, quests = { q }, shown = shown }))
        shown = s and s.id or nil
        seen[i] = shown or "guide"
      end
      local id = "tauracle:classquest:" .. q.questId
      expect(seen).to_equal({ id, id, id, id })
      expect(Port.Priority(input({ player = walk[2], quests = { q } }))).to_be_nil()
      expect(Port.Priority(input({ player = walk[2], quests = { q }, shown = "tauracle:train:" .. q.questId }))).to_be_nil()
      expect(Port.Priority(input({ quests = { at(q, 2000) }, shown = id }))).to_be_nil()
    end
  end)

  it("keeps a shown training stop the same way, by the same rule", function()
    local t = trainer(1, 800)
    expect(Port.Priority(input({ training = bite, trainers = { t } }))).to_be_nil()
    expect(Port.Priority(input({ training = bite, trainers = { t }, shown = "tauracle:train:1" })).id).to_equal("tauracle:train:1")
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
    local s = Port.Priority(input({ stops = false, classQuests = "off", flightPaths = true,
      unlearned = { fm(4312, "Tharm", "Sun Rock Retreat", 20) } }))
    expect(s.id).to_equal("tauracle:fp:4312")
    expect(s.label).to_equal("Flight path")
    expect(s.reason).to_equal("Get the Sun Rock Retreat flight path (Tharm)")
    expect(s.elements).to_equal({ { kind = "fp", location = "Sun Rock Retreat, Somewhere" } })
    expect(s.point).to_equal({ uiMapId = 1442, zx = 0.45, zy = 0.6 })
  end)

  it("works the same for an Alliance flight master, and takes the nearer of two", function()
    local s = Port.Priority(input({ stops = false, classQuests = "off", flightPaths = true,
      unlearned = { fm(4407, "Teloren", "Stonetalon Peak", 150), fm(4267, "Daelyshia", "Astranaar", 50) } }))
    expect(s.reason).to_equal("Get the Astranaar flight path (Daelyshia)")
  end)

  -- A town named with "The" (the taxi node "The Sepulcher, Silverpine Forest") says the article once; a town whose
  -- name only starts with the letters keeps them.
  local towns = {
    { town = "The Sepulcher", master = "Karos Razok", want = "Get the Sepulcher flight path (Karos Razok)" },
    { town = "The Crossroads", master = "Devrak", want = "Get the Crossroads flight path (Devrak)" },
    { town = "the Crossroads", master = "Devrak", want = "Get the Crossroads flight path (Devrak)" },
    { town = "Thelsamar", master = "Thorgrum Borrelson", want = "Get the Thelsamar flight path (Thorgrum Borrelson)" },
    { town = "Theramore", master = "Baldruc", want = "Get the Theramore flight path (Baldruc)" },
    { town = "Sun Rock Retreat", master = "Tharm", want = "Get the Sun Rock Retreat flight path (Tharm)" },
  }
  for _, c in ipairs(towns) do
    it("says the article once in the stop for " .. c.town, function()
      local s = Port.Priority(input({ stops = false, classQuests = "off", flightPaths = true, unlearned = { fm(9, c.master, c.town, 20) } }))
      expect(s.reason).to_equal(c.want)
    end)
  end

  it("leaves one far off the route, and all with the switch off", function()
    expect(Port.Priority(input({ stops = false, classQuests = "off", flightPaths = true, unlearned = { fm(1, "Far", "Far Town", 2000) } })))
      .to_be_nil()
    expect(Port.Priority(input({ stops = false, classQuests = "off", flightPaths = false, unlearned = { fm(4312, "Tharm", "Sun Rock Retreat", 20) } })))
      .to_be_nil()
  end)
end)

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

describe("Stops on a map neither the player nor the next step is on", function()
  local from = { x = 0, y = 0, inst = 1 }
  local next = { x = 9000, y = 0, inst = 1 }
  local function work(map, x, zone)
    return { questId = 1062, questName = "Goblin Invaders", place = "Venture Co. Logger", why = "nearby", zone = zone,
      point = { uiMapId = map, x = 0.5, y = 0.5 }, world = { x = x, y = 10, inst = 1 } }
  end
  local function red(map, x)
    return { questId = 1136, questName = "Frostmaw", zone = "Thunder Bluff", point = { uiMapId = map, x = 0.5, y = 0.5 }, world = { x = x, y = 10, inst = 1 } }
  end
  local function case(o)
    return input({ stops = false, player = from, step = next, maps = { [1440] = true, [1441] = true }, turnIns = true, goal = "complete",
      work = o.work, red = o.red, turnins = o.turnins })
  end

  it("leaves an open objective by the straight line of a long trip, far from both ends", function()
    expect(Port.Priority(case({ work = { work(1442, 4500, "Stonetalon Mountains") } }))).to_be_nil()
  end)

  it("keeps one across a border near the player and names its zone", function()
    local s = Port.Priority(case({ work = { work(1442, 300, "Stonetalon Mountains") } }))
    expect(s.id).to_equal("tauracle:work:1062")
    expect(s.reason).to_equal("Finish Goblin Invaders: Venture Co. Logger (in Stonetalon Mountains, on your way)")
  end)

  it("keeps one on the player's or the step's map as before", function()
    expect(Port.Priority(case({ work = { work(1440, 4500, "Ashenvale") } })).reason).to_equal("Finish Goblin Invaders: Venture Co. Logger (on your way)")
  end)

  it("puts a far passed red quest on the Later: line, not on the way", function()
    local s, _, later = Port.Priority(case({ red = { red(1456, 4500) } }))
    expect(s).to_be_nil()
    expect(later.text).to_equal("Later: pick up Frostmaw (Thunder Bluff)")
    expect(Port.Priority(case({ red = { red(1456, 8700) } })).reason).to_equal("Pick up Frostmaw (passed when it was too high; in Thunder Bluff, on your way)")
  end)

  it("says a passed follow-up came after another quest, not that it was too high", function()
    local follow = red(1441, 300)
    follow.why = "waits"
    expect(Port.Priority(case({ red = { follow } })).reason).to_equal("Pick up Frostmaw (passed while another quest came first; on your way)")
  end)

  it("leaves a turn-in far from both ends", function()
    local keg = { questId = 819, questName = "Chen's Empty Keg", point = { uiMapId = 1413, x = 0.5, y = 0.5 }, world = { x = 4500, y = 10, inst = 1 } }
    expect(Port.Priority(case({ turnins = { keg } }))).to_be_nil()
  end)
end)
