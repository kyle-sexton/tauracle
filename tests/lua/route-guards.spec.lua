-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua

local ns = __addon_ns
local Port = ns.RoutePort
local orc = { class = "WARRIOR", race = "Orc", faction = "Horde", level = 14, game = "FOREVER" }
local shaman = { class = "SHAMAN", race = "Tauren", faction = "Horde", level = 14, game = "FOREVER" }

local function state(opts)
  opts = opts or {}
  local done, log = opts.done or {}, opts.log or {}
  return {
    Done = function(_, q) return done[q] == true end,
    InLog = function(_, q) return log[q] == true end,
    Complete = function() return false end,
    Objective = function() return false end,
    Level = function() return opts.level or 14 end,
    Xp = function() return 0, 1000 end,
    Money = opts.money and function() return opts.money end or nil,
    Items = opts.items and function(_, id) return opts.items[id] or 0 end or nil,
    Skill = opts.skills and function(_, name) return opts.skills[name] or -1 end or nil,
    KnowsSpell = opts.spells and function(_, id) return opts.spells[id] == true end or nil,
    GroupQuests = opts.group ~= nil and function() return opts.group end or nil,
    MapId = opts.map ~= nil and function() return opts.map end or nil,
    InArea = opts.areas and function(_, id, mapless)
      if mapless and opts.map then return false end
      return opts.areas[id] == true
    end or nil,
  }
end

local function guarded(...)
  return { id = "s", elements = { { kind = "accept", questId = 1 } }, guards = { ... }, warnings = {} }
end
local function applies(guard, st, ctx) return Port.Applies(guarded(guard), ctx or orc, st) end

describe("Route guards as RestedXP reads them", function()
  it("drops a guard line whose filter does not fit the character", function()
    local g = { kind = "isOnQuest", questId = 842, filter = "Tauren Shaman" }
    expect(applies(g, state(), orc)).to_equal(true)
    expect(applies(g, state(), shaman)).to_equal(false)
    expect(applies(g, state({ log = { [842] = true } }), shaman)).to_equal(true)
  end)

  it("reads every listed quest: on any of them, on none of them, any turned in, any not turned in", function()
    local ids = { 872, 5041, 845 }
    local st = state({ log = { [845] = true }, done = { [5041] = true } })
    expect(applies({ kind = "isOnQuest", questId = 872, questIds = ids }, st)).to_equal(true)
    expect(applies({ kind = "isNotOnQuest", questId = 872, questIds = ids }, st)).to_equal(false)
    expect(applies({ kind = "isQuestTurnedIn", questId = 872, questIds = ids }, st)).to_equal(true)
    expect(applies({ kind = "isQuestAvailable", questId = 872, questIds = ids }, st)).to_equal(true)
    local all = state({ done = { [872] = true, [5041] = true, [845] = true } })
    expect(applies({ kind = "isQuestAvailable", questId = 872, questIds = ids }, all)).to_equal(false)
  end)

  it("keeps a step for the quest that follows once the one it hands in is done, and only for that", function()
    local function step(kind)
      return {
        id = "s",
        warnings = {},
        guards = { { kind = "isOnQuest", questId = 1145 } },
        elements = { { kind = kind, questId = 1145 }, { kind = "accept", questId = 1432 } },
      }
    end
    local function on(s, opts) return Port.Applies(s, orc, state(opts)) end
    expect(on(step("turnin"), { done = { [1145] = true } })).to_equal(true)
    expect(on(step("turnin"), { done = { [1145] = true }, log = { [1432] = true } })).to_equal(false)
    expect(on(step("turnin"), {})).to_equal(false)
    expect(on(step("target"), { done = { [1145] = true } })).to_equal(false)
  end)

  it("keeps an isQuestAvailable step while its quest is in the log", function()
    expect(applies({ kind = "isQuestAvailable", questId = 38 }, state({ log = { [38] = true } }))).to_equal(true)
    expect(applies({ kind = "isQuestAvailable", questId = 38 }, state({ done = { [38] = true } }))).to_equal(false)
  end)

  it(
    "skips a step on money: below the amount for <, at or above it for >, and keeps it when money is unknown",
    function()
      local below = { kind = "money", op = "<", copper = 460 }
      local above = { kind = "money", op = ">", copper = 15000 }
      expect(applies(below, state({ money = 459 }))).to_equal(false)
      expect(applies(below, state({ money = 460 }))).to_equal(true)
      expect(applies(above, state({ money = 15000 }))).to_equal(false)
      expect(applies(above, state({ money = 14999 }))).to_equal(true)
      expect(applies(below, state())).to_equal(true)
    end
  )

  it("skips a step on an item count with RestedXP's operators", function()
    expect(applies({ kind = "itemcount", items = { 5100 }, count = 1, op = "<" }, state({ items = { [5100] = 1 } }))).to_equal(
      false
    )
    expect(applies({ kind = "itemcount", items = { 5100 }, count = 1, op = "<" }, state({ items = {} }))).to_equal(true)
    expect(applies({ kind = "itemcount", items = { 4471 }, count = 1 }, state({ items = {} }))).to_equal(false)
    expect(applies({ kind = "itemcount", items = { 4471 }, count = 1 }, state({ items = { [4471] = 2 } }))).to_equal(
      true
    )
    expect(
      applies({ kind = "itemcount", items = { 1, 2 }, count = 3, op = ">" }, state({ items = { [1] = 2, [2] = 2 } }))
    ).to_equal(true)
    expect(applies({ kind = "itemcount", items = { 9 }, count = 10, eq = true }, state({ items = { [9] = 11 } }))).to_equal(
      false
    )
    expect(applies({ kind = "itemcount", items = { 9 }, count = 10, eq = true }, state())).to_equal(true)
  end)

  it(
    "skips a step on a skill, an unlearned one counting below every threshold, and keeps it when skills are unknown",
    function()
      local need = { kind = "skill", skill = "skinning", level = 1, below = true }
      local under = { kind = "skill", skill = "cooking", level = 10 }
      expect(applies(need, state({ skills = {} }))).to_equal(false)
      expect(applies(need, state({ skills = { skinning = 1 } }))).to_equal(true)
      expect(applies(under, state({ skills = { cooking = 9 } }))).to_equal(true)
      expect(applies(under, state({ skills = { cooking = 10 } }))).to_equal(false)
      expect(applies(need, state())).to_equal(true)
    end
  )

  it("skips a training step once the spell is known, or with reverse until it is", function()
    expect(applies({ kind = "train", spellId = 5487 }, state({ spells = { [5487] = true } }))).to_equal(false)
    expect(applies({ kind = "train", spellId = 5487 }, state({ spells = {} }))).to_equal(true)
    expect(applies({ kind = "train", spellId = 7620, reverse = true }, state({ spells = {} }))).to_equal(false)
    expect(applies({ kind = "train", spellId = 5487 }, state())).to_equal(true)
  end)

  it("hides dungeon steps and shows their dungeon-less alternatives", function()
    expect(applies({ kind = "dungeon", name = "RFC" }, state())).to_equal(false)
    expect(applies({ kind = "dungeon", name = "RFC", without = true }, state())).to_equal(true)
  end)

  it("shows group steps only with group quests on, and solo steps only with them off", function()
    expect(applies({ kind = "group" }, state())).to_equal(false)
    expect(applies({ kind = "group" }, state({ group = true }))).to_equal(true)
    expect(applies({ kind = "solo" }, state())).to_equal(true)
    expect(applies({ kind = "solo" }, state({ group = true }))).to_equal(false)
    expect(applies({ kind = "group", filter = "Rogue/Warrior" }, state(), shaman)).to_equal(true)
  end)

  it(
    "skips a step in a listed zone, or with reverse outside all of them, and keeps it when the zone is unknown",
    function()
      local inside = { kind = "zoneskip", maps = { 1456, 1412 } }
      local outside = { kind = "zoneskip", maps = { 1458 }, reverse = true }
      expect(applies(inside, state({ map = 1456 }))).to_equal(false)
      expect(applies(inside, state({ map = 1412 }))).to_equal(false)
      expect(applies(inside, state({ map = 1413 }))).to_equal(true)
      expect(applies(outside, state({ map = 1458 }))).to_equal(true)
      expect(applies(outside, state({ map = 1420 }))).to_equal(false)
      expect(applies(inside, state())).to_equal(true)
      expect(applies(outside, state())).to_equal(true)
    end
  )

  it(
    "skips a step in a subzone, or with reverse outside it, and reads a mapless subzone only where the map is unknown",
    function()
      local here = { kind = "subzoneskip", areaId = 87 }
      local away = { kind = "subzoneskip", areaId = 16624, reverse = true }
      expect(applies(here, state({ areas = { [87] = true } }))).to_equal(false)
      expect(applies(here, state({ areas = {} }))).to_equal(true)
      expect(applies(away, state({ areas = { [16624] = true } }))).to_equal(true)
      expect(applies(away, state({ areas = {} }))).to_equal(false)
      expect(applies(here, state())).to_equal(true)
      local mapless = { kind = "subzoneskip", areaId = 87, mapless = true }
      expect(applies(mapless, state({ map = 1429, areas = { [87] = true } }))).to_equal(true)
    end
  )

  it("counts a level guard as the step's own gate only for the characters its filter fits", function()
    local step = guarded({ kind = "maxlevel", level = 20, filter = "!Druid" })
    local druid = { class = "DRUID", race = "Tauren", faction = "Horde", level = 24, game = "FOREVER" }
    expect(Port.Kept(step, orc, state({ level = 24 }))).to_equal(true)
    expect(Port.Kept(step, druid, state({ level = 24 }))).to_equal(false)
  end)

  it("makes a step optional for the characters an #optional line fits", function()
    local guides = {
      {
        name = "1-6 Test",
        variant = "standard",
        defaultfor = "Horde",
        steps = {
          {
            elements = { { kind = "turnin", questId = 99144 } },
            guards = {},
            warnings = {},
            optionalIf = { { filter = "Paladin" } },
          },
        },
      },
    }
    local paladin =
      { class = "PALADIN", race = "Scourge", faction = "Horde", level = 8, game = "FOREVER", variant = "standard" }
    local warrior =
      { class = "WARRIOR", race = "Scourge", faction = "Horde", level = 8, game = "FOREVER", variant = "standard" }
    expect(Port.Chain(guides, paladin)[1].optional).to_equal(true)
    expect(Port.Chain(guides, warrior)[1].optional).to_be_nil()
  end)
end)
