-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Guide.lua

-- The overnight route audit's rules (owner decisions D46-D49, status.md; audit findings 2, 3, 5, 6, 7): the absent
-- giver, Realign by experience over travel, open objectives on the way, the quests the route will act on, and the walk
-- passing a mostly grey guide. Expected values are the decisions' own numbers (40 yd, 15 s, more than half) and small
-- routes worked by hand; quest flags come from QuestieDB's rows for the Turok quests (data/quests: 6641 Vorsha the
-- Lasher flags 2, special 2; 6562 Trouble in the Deeps flags 8, special 0).
local ns = __addon_ns
local Port = ns.RoutePort

local function context(level, extra)
  local c = { class = "DRUID", race = "Tauren", faction = "Horde", level = level, game = "FOREVER", variant = "standard" }
  for k, v in pairs(extra or {}) do c[k] = v end
  return c
end

-- o = { done, inLog, complete, grey, worth = { [questId] = xp }, level }
local function stateOf(o)
  local done, inLog, complete, grey = o.done or {}, o.inLog or {}, o.complete or {}, o.grey
  local st = {
    Done = function(_, q) return done[q] == true end, InLog = function(_, q) return inLog[q] == true end,
    Complete = function(_, q) return complete[q] == true end, Objective = function() return false end,
    Level = function() return o.level or 27 end, Xp = function() return 0, 36000 end,
  }
  if grey then st.Grey = function(_, q) return grey[q] == true end end
  if o.worth then st.Worth = function(_, q) return o.worth[q] end end
  return st
end

local function step(id, guide, elements, extra)
  local s = { id = id, guide = guide, elements = elements, guards = {}, warnings = {} }
  for k, v in pairs(extra or {}) do s[k] = v end
  return s
end
local function accept(q) return { kind = "accept", questId = q, text = "Accept " .. q } end
local function complete(q) return { kind = "complete", questId = q } end
local function turnin(q) return { kind = "turnin", questId = q } end
local function ids(items)
  local out = {}
  for i, item in ipairs(items) do out[i] = item.step.id end
  return out
end

describe("D47: which quest givers may be away from their place", function()
  local plain = step("s", "g", {}, { text = "Talk to Muglash." })
  local cases = {
    -- { name, step, element, quest info, npc, expected }
    { "an escort quest by its QuestieDB flags (6641: party accept and event)", plain, accept(6641), { flags = 2, special = 2 }, nil, "escort" },
    { "a sharable quest from a standing NPC (6562: flags 8)", plain, accept(6562), { flags = 8, special = 0 }, { rank = 0 }, nil },
    { "party accept alone is no escort", plain, accept(1), { flags = 2, special = 0 }, nil, nil },
    { "the guide's text says escort", step("s", "g", {}, { text = "Escort him to the camp" }), accept(1), {}, nil, "escort" },
    { "the guide's text says another player may have started the event", step("s", "g", {}, { text = "Another player may have started the event" }),
      accept(1), {}, nil, "event" },
    { "the guide's text names a respawn timer", step("s", "g", {}, { text = "He has a 5 minute respawn" }), turnin(1), {}, nil, "respawn" },
    { "the NPC walks a QuestieDB path", plain, accept(1), {}, { paths = { {} } }, "patrol" },
    { "a rare NPC (rank 4)", plain, turnin(1), {}, { rank = 4 }, "rare" },
    { "a rare elite NPC (rank 2)", plain, turnin(1), {}, { rank = 2 }, "rare" },
    { "an objective is no giver", plain, complete(6641), { flags = 2, special = 2 }, nil, nil },
  }
  for _, c in ipairs(cases) do
    it(c[1], function() expect(Port.MayBeAbsent(c[2], c[3], c[4], c[5])).to_equal(c[6]) end)
  end
end)

describe("D47: a giver is absent after 15 s within 40 yd with no sighting", function()
  local cases = {
    -- { name, watch, now, expected }
    { "not near yet", {}, 100, nil },
    { "near 14 s, unseen", { since = 100 }, 114, nil },
    { "near 15 s, unseen", { since = 100 }, 115, "unseen" },
    { "near 15 s, seen before arriving only", { since = 100, seen = 90 }, 115, "unseen" },
    { "near 15 s, seen since arriving", { since = 100, seen = 105 }, 115, nil },
    { "found absent, walked off to the meanwhile step", { absent = 115 }, 400, "unseen" },
    { "found absent, then seen again", { absent = 115, seen = 300 }, 400, nil },
    { "a conversation without the quest: taken", { taken = 50, seen = 50 }, 51, "taken" },
    { "taken, then seen later", { taken = 50, seen = 60 }, 61, nil },
  }
  for _, c in ipairs(cases) do
    it(c[1], function() expect(Port.Absent(c[2], c[3])).to_equal(c[4]) end)
  end
  it("names the thresholds the owner set", function()
    expect({ Port.ABSENT_YARDS, Port.ABSENT_SECONDS }).to_equal({ 40, 15 })
  end)
end)

describe("D47: the Meanwhile stop while the giver is absent", function()
  -- Turok at 17-22 #268 (accept 6641 from Muglash), the walk's next step after it.
  local muglash = step("17-22#268", "17-22", { accept(6641) }, { index = 268, point = { uiMapId = 1440, zx = 0.12, zy = 0.34 } })
  local after = step("17-22#272", "17-22", { complete(6442) }, { index = 272, text = "Kill Naga", point = { uiMapId = 1440, zx = 0.1, zy = 0.3 } })
  local steps = { muglash, after }
  local st = stateOf({ inLog = { [6442] = true } })

  it("reads as the owner worded it and leads to the next step", function()
    local s = Port.Meanwhile(muglash, after, "Muglash", "escort", "Kill Naga")
    expect(s.reason).to_equal("Muglash is not here (escort under way or respawning). Meanwhile: Kill Naga")
    expect(s.label).to_equal("Meanwhile")
    expect(s.variant).to_equal("inserted")
    expect(s.point).to_equal(after.point)
    expect(s.elements).to_equal(after.elements)
    expect(s.absent).to_equal("17-22#268")
  end)

  it("keeps the mark: the walk still stands on the accept and has the next step second", function()
    expect(ids(Port.Upcoming(steps, context(27, { mark = { id = "17-22#268" } }), st, 2))).to_equal({ "17-22#268", "17-22#272" })
  end)
end)

describe("Finding 7: the quests the route will act on (Port.Ahead, the Quests tab's 'on the route')", function()
  local cases = {
    -- { name, elements ahead, state, quest, expected }
    { "a quest in the log whose only step ahead is its accept", { accept(1) }, { inLog = { [1] = true } }, 1, nil },
    { "a quest in the log with an open objective ahead", { complete(1) }, { inLog = { [1] = true } }, 1, true },
    { "a quest in the log with its turn-in ahead", { turnin(1) }, { inLog = { [1] = true } }, 1, true },
    { "a grey quest in the log ahead", { complete(1) }, { inLog = { [1] = true }, grey = { [1] = true } }, 1, nil },
    { "a quest not taken, its accept ahead", { accept(2) }, {}, 2, true },
    { "a grey quest not taken", { accept(2) }, { grey = { [2] = true } }, 2, nil },
    { "a quest done", { turnin(3) }, { done = { [3] = true } }, 3, nil },
  }
  for _, c in ipairs(cases) do
    it(c[1], function()
      local steps = { step("g#1", "g", c[2]) }
      expect(Port.Ahead(steps, context(27), stateOf(c[3]), 1)[c[4]]).to_equal(c[5])
    end)
  end

  it("names the step that first acts on each quest, the route's order", function()
    local steps = { step("g#1", "g", { accept(2) }), step("g#2", "g", { complete(1) }), step("g#3", "g", { turnin(1), accept(4) }) }
    local _, at = Port.Ahead(steps, context(27), stateOf({ inLog = { [1] = true } }), 1)
    expect(at).to_equal({ [2] = 1, [1] = 2, [4] = 3 })
  end)
end)

describe("D46 and finding 6: open objectives on the way", function()
  local player, next = { x = 0, y = 0, inst = 1 }, { x = 1000, y = 0, inst = 1 }
  local function work(o)
    local w = { questId = 6563, questName = "The Essence of Aku'Mai", world = { x = 500, y = 0, inst = 1 }, point = { uiMapId = 1440, x = 0.13, y = 0.12 },
      place = "Sapphire of Aku'Mai", why = "nearby" }
    for k, v in pairs(o or {}) do w[k] = v end
    return w
  end
  local function priority(list, extra)
    local input = { player = player, step = next, named = {}, quests = {}, trainers = {}, work = list }
    for k, v in pairs(extra or {}) do input[k] = v end
    return Port.Priority(input)
  end
  -- A point `off` yards north of the walk's midpoint adds twice the leg less the straight part (Guide.Detour).
  local function off(yards) return { x = 500, y = math.sqrt(((1000 + yards) / 2) ^ 2 - 500 ^ 2), inst = 1 } end

  it("offers an objective on the walk, named later by the guide or not", function()
    local s = priority({ work() })
    expect(s.id).to_equal("tauracle:work:6563")
    expect(s.reason).to_equal("Finish The Essence of Aku'Mai: Sapphire of Aku'Mai (on your way)")
    expect(s.elements).to_equal({ { kind = "complete", questId = 6563 } })
    expect(s.why).to_equal("nearby")
  end)

  it("offers it up to WORK_DETOUR yards off the walk, not past it", function()
    expect(Port.WORK_DETOUR).to_equal(400)
    expect(priority({ work({ world = off(399) }) }).id).to_equal("tauracle:work:6563")
    expect(priority({ work({ world = off(401) }) })).to_be_nil()
  end)

  it("names a talk objective of a quest the route never has (6981 The Glowing Shard)", function()
    local s = priority({ work({ questId = 6981, questName = "The Glowing Shard", place = "Sputtervalve", talk = true, why = "off-route" }) })
    expect(s.label).to_equal("Talk")
    expect(s.reason).to_equal("Talk to Sputtervalve: The Glowing Shard (not on the route; on your way)")
  end)

  it("takes the nearer of an objective and a turn-in", function()
    local s = priority({ work({ world = off(300) }) }, { turnIns = true, turnins = { { questId = 7, questName = "Seven", world = off(100) } } })
    expect(s.id).to_equal("tauracle:turnin:7")
  end)
end)

describe("D48: Realign weighs experience over travel", function()
  -- Five steps: a 440 xp turn-in far back (Trouble in the Deeps' case), a 1750 xp objective back, the saved mark, and two
  -- log steps after it. Quest levels keep each fit (level 27, green range 5).
  local steps = {
    step("g#1", "a", { turnin(6562) }), step("g#2", "a", { complete(6563) }),
    step("h#1", "b", { complete(1150) }), step("h#2", "b", { complete(216) }), step("h#3", "b", { turnin(5064) }),
  }
  local inLog = { [6562] = true, [6563] = true, [1150] = true, [216] = true, [5064] = true }
  local levels = { [6562] = 22, [6563] = 22, [1150] = 27, [216] = 26, [5064] = 28 }
  local xp = { [6562] = 440, [6563] = 1750, [1150] = 1800, [216] = 2000, [5064] = 2400 }
  local function look(seconds, from)
    return { greenRange = 5, level = function(q) return levels[q] end, xp = function(q) return xp[q] end, from = from, least = 1440,
      seconds = function(s) return seconds[s.id] end }
  end
  local st = stateOf({ inLog = inLog, complete = { [6562] = true, [5064] = true } })

  local function positions(aside)
    local out = {}
    for i, a in ipairs(aside) do out[i] = a.position end
    return out
  end

  it("never goes back before the mark, and sets aside nothing below the least worth or the route's rate", function()
    local at, _, _, aside = Port.Realign(steps, context(27), st, look({ ["g#1"] = 0, ["g#2"] = 6000, ["h#1"] = 600, ["h#2"] = 600, ["h#3"] = 600 }, 3))
    expect({ at, positions(aside) }).to_equal({ 5, {} })
  end)

  it("keeps the mark ahead and offers a worthwhile objective behind it as a side stop, never moving back", function()
    local at, _, why, aside = Port.Realign(steps, context(27), st, look({ ["g#1"] = 0, ["g#2"] = 0, ["h#1"] = 3000, ["h#2"] = 3000, ["h#3"] = 3000 }, 3))
    expect({ at, why, positions(aside) }).to_equal({ 5, "log", { 2 } })
  end)

  it("picks the best experience per second among the steps after the mark", function()
    -- h#2: 2000 / (100 + 60) = 12.5; h#3: 2400 / (300 + 60) = 6.7; h#1: 1800 / (600 + 60) = 2.7.
    local at = Port.Realign(steps, context(27), st, look({ ["g#1"] = 9000, ["g#2"] = 9000, ["h#1"] = 600, ["h#2"] = 100, ["h#3"] = 300 }, 3))
    expect(at).to_equal(4)
  end)

  it("keeps the earliest log step when no experience is known", function()
    local at = Port.Realign(steps, context(27), st, { greenRange = 5, level = function(q) return levels[q] end })
    expect(at).to_equal(1)
  end)
end)

describe("D49: the walk passes a guide section whose remaining quest work is mostly grey by experience", function()
  local function route()
    return {
      step("a#1", "17-22", { accept(1) }), step("a#2", "17-22", { accept(2) }), step("a#3", "17-22", { complete(9) }),
      step("a#4", "17-22", { accept(3) }), step("b#1", "26-30", { accept(4) }),
    }
  end
  local cases = {
    -- { name, grey, worth, in log, expected walk }
    { "grey worth 1500 of 2500 (60%): passed but for the log quest's step", { [1] = true, [2] = true }, { [1] = 700, [2] = 800, [3] = 1000, [4] = 900 },
      { [9] = true }, { "a#3", "b#1" } },
    { "grey worth 1000 of 2500 (40%): walked", { [1] = true }, { [1] = 1000, [2] = 500, [3] = 1000, [4] = 900 }, { [9] = true }, { "a#2", "a#3", "a#4", "b#1" } },
    { "grey worth exactly half: walked", { [1] = true, [2] = true }, { [1] = 500, [2] = 500, [3] = 1000, [4] = 900 }, {}, { "a#4", "b#1" } },
    { "no worth known: by count, two grey of three", { [1] = true, [2] = true }, nil, {}, { "b#1" } },
  }
  for _, c in ipairs(cases) do
    it(c[1], function()
      -- Grey accepts are never open themselves (Port.Element), so a walked section still passes them.
      local st = stateOf({ grey = c[2], worth = c[3], inLog = c[4] })
      if not c[4][9] then
        st.InLog = function() return false end
      end
      expect(ids(Port.Upcoming(route(), context(27), st, 5))).to_equal(c[5])
    end)
  end

  it("leaves a step RestedXP gates by level to its own gate (Skip overleveled steps), in a section it passes", function()
    local steps = {
      step("a#1", "17-22", { accept(1) }), step("a#2", "17-22", { accept(2) }),
      step("a#3", "17-22", { accept(3) }, { guards = { { kind = "maxlevel", level = 28 } } }),
      step("a#4", "17-22", { accept(5) }, { guards = { { kind = "maxlevel", level = 26 } } }),
      step("a#5", "17-22", { { kind = "xp", level = 28 } }), step("a#6", "17-22", { accept(6) }),
    }
    local st = stateOf({ grey = { [1] = true, [2] = true }, worth = { [1] = 900, [2] = 900, [3] = 500, [5] = 500, [6] = 500 }, inLog = {} })
    st.InLog = function() return false end
    -- 1800 of 2800 grey (a#4 does not apply): passed; a#3 stands by its .maxlevel 28 at 27, a#4's .maxlevel 26 is past, a#5 grinds to 28.
    expect(ids(Port.Upcoming(steps, context(27), st, 6))).to_equal({ "a#3", "a#5" })
  end)

  it("never passes a section for a state that cannot tell grey", function()
    local st = stateOf({ inLog = {} })
    expect(ids(Port.Upcoming(route(), context(27), st, 5))).to_equal({ "a#1", "a#2", "a#4", "b#1" })
  end)

  it("tells the route skip journal why", function()
    local st = stateOf({ grey = { [1] = true, [2] = true }, inLog = {} })
    local first = Port.Upcoming(route(), context(27), st, 1)[1]
    expect(first.skipped[#first.skipped]).to_equal({ position = 4, id = "a#4", why = "section" })
  end)
end)

describe("Finding 6: where a guide outside the chain finishes an objective", function()
  local guides = {
    { name = "Wailing Caverns", variant = "standard", steps = {
      step(nil, nil, { complete(6981), { kind = "target", name = "Sputtervalve" } }, { point = { uiMapId = 1413, zx = 0.63, zy = 0.37 } }),
      step(nil, nil, { complete(6981) }),
      step(nil, nil, { turnin(6981) }, { point = { uiMapId = 1413, zx = 0.48, zy = 0.33 } }),
    } },
    { name = "Alliance only", variant = "standard", faction = "Alliance", steps = {
      step(nil, nil, { complete(6981) }, { point = { uiMapId = 1, zx = 0, zy = 0 } }),
    } },
  }
  it("lists the steps with a point that complete the quest, for this character's guides only", function()
    local found = Port.Elsewhere(guides, context(27), 6981)
    expect(#found).to_equal(1)
    expect(found[1].point.uiMapId).to_equal(1413)
  end)
end)
