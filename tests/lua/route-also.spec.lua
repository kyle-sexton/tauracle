-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua
-- loads: addon/Tauracle/Display/RouteLine.lua

local ns = __addon_ns
local Port, RouteLine = ns.RoutePort, ns.RouteLine
local DIM = "|cff9d9d9d"

local NEEDLES, BLUFF, ELWYNN = 1441, 1456, 1429
local STEELSNAP, GRIMTOTEM, WYVERN, BOAR = 1131, 5064, 4767, 2178
local STEELSNAP_TEXT = "Keep an eye out for Steelsnap. He patrols around the zone."
local WYVERN_TEXT = "Loot Highperch Wyvern Eggs as you pass the nests."
local BOAR_TEXT = "Kill Stonetusk Boars. Loot them for their [Chunks of Boar Meat]"

local horde =
  { class = "DRUID", race = "Tauren", faction = "Horde", level = 28, game = "FOREVER", variant = "standard" }
local alliance =
  { class = "WARRIOR", race = "Human", faction = "Alliance", level = 10, game = "FOREVER", variant = "standard" }

local function step(id, elements, extra)
  local s = { id = id, guide = "G", elements = elements, guards = {}, warnings = {} }
  for k, v in pairs(extra or {}) do
    s[k] = v
  end
  return s
end
local function at(map) return { uiMapId = map, zx = 0.5, zy = 0.5 } end
local function complete(q, i) return { kind = "complete", questId = q, objective = i } end

local function stateOf(inLog, done)
  return {
    Done = function() return false end,
    InLog = function(_, q) return inLog[q] == true end,
    Complete = function() return false end,
    Objective = function(_, q, i) return done[q .. ":" .. i] == true end,
    Level = function() return 28 end,
    Xp = function() return 0, 1000 end,
  }
end

local function needles(cw, label)
  return {
    step("camp", { { kind = "accept", questId = GRIMTOTEM } }, { point = at(NEEDLES) }),
    step("hint", { complete(STEELSNAP, 1) }, { completewith = cw or "steelsnap", text = STEELSNAP_TEXT }),
    step("walk", {}, { point = at(NEEDLES) }),
    step("search", { complete(STEELSNAP, 1) }, { point = at(NEEDLES), label = label or "messenger" }),
    step("spying", { complete(GRIMTOTEM, 1) }, { point = at(NEEDLES) }),
  }
end

local function closed(turnin)
  local steps = needles("walk", "walk")
  if turnin then
    steps[#steps + 1] = step("melor", { { kind = "turnin", questId = STEELSNAP } }, { point = at(BLUFF) })
  end
  return steps
end

local function closedTurninBehind()
  local steps = closed(false)
  table.insert(steps, 2, step("melor", { { kind = "turnin", questId = STEELSNAP } }, { point = at(NEEDLES) }))
  return steps
end

local function closedAndOpen()
  local steps = closed(true)
  table.insert(steps, 2, step("eggs", { complete(WYVERN, 1) }, { completewith = "nests", text = WYVERN_TEXT }))
  return steps
end

local function twoHints()
  local steps = needles()
  table.insert(steps, 4, step("eggs", { complete(WYVERN, 1) }, { completewith = "nests", text = WYVERN_TEXT }))
  return steps
end

local function elwynn()
  return {
    step("goldshire", { { kind = "accept", questId = BOAR } }, { point = at(ELWYNN) }),
    step("boars", { complete(BOAR, 1) }, { completewith = "Garrison", text = BOAR_TEXT }),
    step("farm", { { kind = "accept", questId = 9 } }, { point = at(ELWYNN) }),
  }
end

local CASES = {
  {
    name = "Horde: Steelsnap's hint behind the mark, in Thousand Needles, 0/1",
    steps = needles,
    ctx = horde,
    inLog = { [STEELSNAP] = true },
    mark = 5,
    map = NEEDLES,
    want = { "hint", STEELSNAP_TEXT },
  },
  {
    name = "Horde: out of the zone (Thunder Bluff)",
    steps = needles,
    ctx = horde,
    inLog = { [STEELSNAP] = true },
    mark = 5,
    map = BLUFF,
    want = nil,
  },
  {
    name = "Horde: the objective is done",
    steps = needles,
    ctx = horde,
    inLog = { [STEELSNAP] = true },
    done = { [STEELSNAP .. ":1"] = true },
    mark = 5,
    map = NEEDLES,
    want = nil,
  },
  {
    name = "Horde: the quest is not in the log",
    steps = needles,
    ctx = horde,
    inLog = {},
    mark = 5,
    map = NEEDLES,
    want = nil,
  },
  {
    name = "Horde: its completewith target is reached",
    steps = function() return needles("search", "search") end,
    ctx = horde,
    inLog = { [STEELSNAP] = true },
    mark = 5,
    map = NEEDLES,
    want = nil,
  },
  {
    name = "Horde: closed, still 0/1, in its zone, its turn-in ahead (D69: so you don't miss the XP)",
    steps = function() return closed(true) end,
    ctx = horde,
    inLog = { [STEELSNAP] = true },
    mark = 5,
    map = NEEDLES,
    want = { "hint", STEELSNAP_TEXT },
  },
  {
    name = "Horde: closed, its turn-in behind the mark (offered on the way once finished)",
    steps = closedTurninBehind,
    ctx = horde,
    inLog = { [STEELSNAP] = true },
    mark = 6,
    map = NEEDLES,
    want = { "hint", STEELSNAP_TEXT },
  },
  {
    name = "Horde: closed with no turn-in on the route",
    steps = function() return closed(false) end,
    ctx = horde,
    inLog = { [STEELSNAP] = true },
    mark = 5,
    map = NEEDLES,
    want = nil,
  },
  {
    name = "Horde: closed and the objective done",
    steps = function() return closed(true) end,
    ctx = horde,
    inLog = { [STEELSNAP] = true },
    done = { [STEELSNAP .. ":1"] = true },
    mark = 5,
    map = NEEDLES,
    want = nil,
  },
  {
    name = "Horde: closed and out of its zone",
    steps = function() return closed(true) end,
    ctx = horde,
    inLog = { [STEELSNAP] = true },
    mark = 5,
    map = BLUFF,
    want = nil,
  },
  {
    name = "Horde: an open hint wins over a more recent closed one",
    steps = closedAndOpen,
    ctx = horde,
    inLog = { [STEELSNAP] = true, [WYVERN] = true },
    mark = 6,
    map = NEEDLES,
    want = { "eggs", WYVERN_TEXT },
  },
  {
    name = "Horde: its completewith target is ahead",
    steps = function() return needles("search", "search") end,
    ctx = horde,
    inLog = { [STEELSNAP] = true },
    mark = 3,
    map = NEEDLES,
    want = { "hint", STEELSNAP_TEXT },
  },
  {
    name = "Horde: the hint is ahead of the mark",
    steps = needles,
    ctx = horde,
    inLog = { [STEELSNAP] = true },
    mark = 1,
    map = NEEDLES,
    want = nil,
  },
  {
    name = "Horde: two hints open, the most recent is the one line",
    steps = twoHints,
    ctx = horde,
    inLog = { [STEELSNAP] = true, [WYVERN] = true },
    mark = 6,
    map = NEEDLES,
    want = { "eggs", WYVERN_TEXT },
  },
  {
    name = "Alliance: the boar meat hint in Elwynn Forest",
    steps = elwynn,
    ctx = alliance,
    inLog = { [BOAR] = true },
    mark = 3,
    map = ELWYNN,
    want = { "boars", BOAR_TEXT },
  },
  {
    name = "Alliance: out of Elwynn Forest",
    steps = elwynn,
    ctx = alliance,
    inLog = { [BOAR] = true },
    mark = 3,
    map = 1436,
    want = nil,
  },
}

describe("Route Also: one guide step left open while the player quests its zone", function()
  for _, case in ipairs(CASES) do
    it(case.name, function()
      local also = Port.Also(case.steps(), case.ctx, stateOf(case.inLog, case.done or {}), case.mark, case.map)
      if case.want then
        expect({ also and also.step.id, also and also.text }).to_equal(case.want)
      else
        expect(also).to_equal(nil)
      end
    end)
  end
end)

describe("Route Also: the step frame's dimmed line", function()
  local look = {
    progress = function(q, i)
      if q == STEELSNAP and i == 1 then return "Steelsnap's Rib: 0/1", 0, 1 end
    end,
  }
  local also = { text = STEELSNAP_TEXT, questId = STEELSNAP, objective = 1 }

  it(
    "is the guide's text and the live objective count",
    function()
      expect(RouteLine.AlsoLine(also, look)).to_equal("Also: " .. STEELSNAP_TEXT .. " \194\183 Steelsnap's Rib 0/1")
    end
  )

  it("is one dimmed line under the frame's reason, which stays the stop's reason or route note (D33)", function()
    local model = RouteLine.Plain({ text = "Climb up the mountain" })
    model.reason, model.also = "Muglash is not here", RouteLine.AlsoLine(also, look)
    local dimmed = {}
    for line in string.gmatch(RouteLine.Compact(model), "[^\n]+") do
      if string.sub(line, 1, #DIM) == DIM then dimmed[#dimmed + 1] = line end
    end
    expect(#dimmed).to_equal(2)
    expect(dimmed[1]).to_equal(DIM .. "Muglash is not here|r")
    expect(string.find(dimmed[2], "Also: Keep an eye out for Steelsnap.", 1, true) ~= nil).to_equal(true)
    expect(string.find(dimmed[2], "Steelsnap's Rib 0/1|r", 1, true) ~= nil).to_equal(true)
  end)

  it("is absent with no Also", function()
    local model = RouteLine.Plain({ text = "Climb up the mountain" })
    expect(string.find(RouteLine.Compact(model), "Also:", 1, true)).to_equal(nil)
  end)
end)
