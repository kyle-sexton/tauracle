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
-- loads: addon/Tauracle/Display/Arrow.lua

local ns = __addon_ns
local api = ns.ClientApi
api.Now = function() return 1 end
local inCombat = false
api.InCombat = function() return inCombat end
TauracleJournal = nil
ns.Journal:Init()
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)

local RouteLine = ns.RouteLine
local DOT = " \194\183 "

local function look()
  local status = { [10] = "open", [11] = "open", [12] = "unavailable" }
  local names = { [10] = "Betrayal from Within", [12] = "Second Thoughts" }
  local progress = { ["11:1"] = { "Weapons of Choice: 2/3", 2, 3 }, ["11:2"] = { "Torn Banner: 1/1", 1, 1 } }
  return {
    status = function(e) return e.questId and status[e.questId] or (e.kind == "xp" and "open") or nil end,
    xp = function(q) return q == 10 and 500 or nil end,
    name = function(q) return names[q] end,
    waits = function(q) return q == 12 and { needs = 10 } or nil end,
    inLog = function() return false end,
    objectives = function(q) return q == 11 and 2 or 0 end,
    progress = function(q, i)
      local p = progress[q .. ":" .. i]
      if p then return p[1], p[2], p[3] end
    end,
  }
end

describe("The step frame's short texts", function()
  it("cuts a long text to its length with dots, never inside a UTF-8 character", function()
    expect(RouteLine.Short("short", 10)).to_equal("short")
    expect(RouteLine.Short("Take the zeppelin at Grommash Hold", 20)).to_equal("Take the zeppelin...")
    expect(RouteLine.Short("ab\194\183cdef", 6)).to_equal("ab...")
    expect(RouteLine.Short(nil, 5)).to_be_nil()
  end)

  it("names an objective's count once, whether or not the game's text carries it", function()
    expect(RouteLine.Progress("Weapons of Choice: 2/3", 2, 3)).to_equal("Weapons of Choice 2/3")
    expect(RouteLine.Progress("Plainstrider Beak", 0, 7)).to_equal("Plainstrider Beak 0/7")
    expect(RouteLine.Progress(nil, 1, 4)).to_equal("1/4")
    expect(RouteLine.Progress("0/1 Razormane Backstabber", 0, 1)).to_equal("Razormane Backstabber 0/1")
    expect(RouteLine.Progress("Kolkar Bloodcharger slain: 0/15", 0, 15)).to_equal("Kolkar Bloodcharger 0/15")
  end)
end)

describe("The step frame's reasons an accept is closed", function()
  local names = {
    [20] = "Washed Ashore",
    [21] = "Beached Sea Creature",
    [22] = "Beached Sea Creature",
    [30] = "Call of Water",
    [31] = "Call of Water",
  }
  local waits = { [21] = { needs = 20 }, [22] = { needs = 20 }, [31] = { needs = 30 } }
  local closed = {
    status = function() return "unavailable" end,
    xp = function() return nil end,
    name = function(q) return names[q] end,
    waits = function(q) return waits[q] end,
    inLog = function(q) return q == 30 end,
    objectives = function() return 0 end,
    progress = function() return nil end,
  }
  local function why(...)
    local elements = {}
    for i, q in ipairs({ ... }) do
      elements[i] = { kind = "accept", questId = q, text = "Accept " .. names[q] }
    end
    return RouteLine.Describe({ index = 1, elements = elements }, { text = "x" }, closed).why
  end

  it("says each reason once, and names a quest of the same name as its earlier part", function()
    expect(why(21, 22)).to_equal({ "Beached Sea Creature needs Washed Ashore first" })
    expect(why(31)).to_equal({ "Call of Water opens after you turn in its earlier part" })
  end)
end)

describe("The step frame's model of a step", function()
  local step = {
    index = 107,
    text = "Talk to Grull. He is by the tent.",
    elements = {
      { kind = "accept", questId = 10, text = "Accept Betrayal from Within (120 xp)" },
      { kind = "complete", questId = 11 },
      { kind = "accept", questId = 12, text = "Accept Second Thoughts" },
    },
  }
  local view = {
    text = "Talk to Grull. He is by the tent. - Accept Betrayal from Within (500 xp)",
    where = "Mulgore 44.9, 77.1",
    careful = { "Stay away from the Battleboars", "Elites nearby" },
    travel = "Take the zeppelin at Grommash Hold to Tirisfal Glades",
  }

  it(
    "takes the first open action with the experience at the player's level, open objectives' counts and the reasons",
    function()
      local m = RouteLine.Describe(step, view, look())
      expect({ m.number, m.action, m.xp, m.more }).to_equal({ 107, "Accept Betrayal from Within", 500, 0 })
      expect(m.progress).to_equal({ "Weapons of Choice 2/3" })
      expect(m.why).to_equal({ "Second Thoughts needs Betrayal from Within first" })
    end
  )

  it(
    "draws one line, then the travel leg and the first warning, each short, a closed accept's reason left to the hover",
    function()
      local m = RouteLine.Describe(step, view, look())
      expect(RouteLine.Compact(m)).to_equal(table.concat({
        "|cffffd100107|r" .. DOT .. "Accept Betrayal from Within" .. DOT .. "500 xp" .. DOT .. "Weapons of Choice 2/3",
        "|cffffd100First:|r Take the zeppelin at Grommash Hold to Tirisfal Glades",
        "|cffff8040Careful:|r Stay away from the Battleboars (+1)",
      }, "\n"))
    end
  )

  it(
    "puts a dangerous mob near in the warning's place, dimmed, the step's warnings counted after it and all of them in the hover",
    function()
      local m = RouteLine.Describe(step, view, look())
      m.danger = { name = "Sunscale Scytheclaw", text = "Sunscale Scytheclaw (elite, lvl 18) near" }
      local lines = {}
      for line in string.gmatch(RouteLine.Compact(m), "[^\n]+") do
        lines[#lines + 1] = line
      end
      expect(lines[3]).to_equal("|cffff8040Careful:|r |cff9d9d9dSunscale Scytheclaw (elite, lvl 18) near|r (+2)")
      expect(#lines).to_equal(3)
      expect(
        string.find(
          RouteLine.Detail(m),
          "\n|cffff8040Careful:|r |cff9d9d9dSunscale Scytheclaw (elite, lvl 18) near|r\n|cffff8040Careful:|r Stay away",
          1,
          true
        ) ~= nil
      ).to_equal(true)
      m.careful = { "Sunscale Scytheclaw (level 18 elite) nearby" }
      expect(select(2, string.match(RouteLine.Compact(m), "^(.*)\n(.-)$"))).to_equal(
        "|cffff8040Careful:|r |cff9d9d9dSunscale Scytheclaw (elite, lvl 18) near|r"
      )
      expect(select(2, string.gsub(RouteLine.Detail(m), "Scytheclaw", ""))).to_equal(1)
    end
  )

  it("says how to get an item that starts the quest, not to accept it from someone", function()
    local accept =
      { index = 137, elements = { { kind = "accept", questId = 4881, text = "Accept Assassination Plot (2300 xp)" } } }
    local l = look()
    l.status, l.start =
      function() return "open" end,
      function(q) return q == 4881 and "Kill Galak Messenger, loot and use Assassination Note" end
    expect(RouteLine.Describe(accept, { text = "Search" }, l).action).to_equal(
      "Kill Galak Messenger, loot and use Assassination Note"
    )
  end)

  it("repaints when the dangerous mob near changes, and only then", function()
    local painted = 0
    local line = setmetatable({ Paint = function() painted = painted + 1 end }, { __index = RouteLine })
    local d = { name = "Ogre", text = "Ogre (elite, lvl 7) near" }
    line:SetDanger(d)
    line:SetDanger({ name = "Ogre", text = "Ogre (elite, lvl 7) near" })
    line:SetDanger(nil)
    line:SetDanger(nil)
    expect(painted).to_equal(2)
  end)

  it("is one line alone for a step with nothing else to say", function()
    local m = RouteLine.Describe({
      index = 3,
      text = "Grind to level 6 here.",
      elements = { { kind = "xp", level = 6, text = "Grind to level 6" } },
    }, { text = "Grind to level 6 here. - Grind to level 6" }, look())
    expect(RouteLine.Compact(m)).to_equal("|cffffd1003|r" .. DOT .. "Grind to level 6")
  end)

  it("falls back to the guide text's first sentence, and counts the other open actions", function()
    local m = RouteLine.Describe(
      { index = 4, text = "Kill boars. Loot their tusks.", elements = { { kind = "complete", questId = 11 } } },
      { text = "Kill boars. Loot their tusks." },
      look()
    )
    expect(RouteLine.Headline(m)).to_equal("|cffffd1004|r" .. DOT .. "Kill boars." .. DOT .. "Weapons of Choice 2/3")
    m = RouteLine.Describe({
      index = 5,
      elements = {
        { kind = "accept", questId = 10, text = "Accept A" },
        { kind = "turnin", questId = 11, text = "Turn in B" },
      },
    }, { text = "Accept A, Turn in B" }, look())
    expect(RouteLine.Headline(m)).to_equal("|cffffd1005|r" .. DOT .. "Accept A" .. DOT .. "500 xp +1 more action")
  end)

  it(
    "names an area step by its quest and every open objective once, each short, the guide's sentence kept for the hover",
    function()
      local l = look()
      local game = { "0/1 Razormane Backstabber", "0/1 Charred Razormane Wand", "Razormane War Shield: 0/1" }
      l.name = function(q) return q == 893 and "Weapons of Choice" or nil end
      l.status = function() return "open" end
      l.objectives = function() return 3 end
      l.progress = function(_, i) return game[i], 0, 1 end
      local text = "Kill mobs in the area for Weapons of Choice. Backstabber from Stalkers or Pathfinders"
      local m = RouteLine.Describe({
        index = 112,
        text = text,
        elements = {
          { kind = "complete", questId = 893, objective = 1 },
          { kind = "complete", questId = 893, objective = 2 },
          { kind = "complete", questId = 893, objective = 3 },
        },
      }, { text = text }, l)
      expect(m.progress).to_equal({
        "Razormane Backstabber 0/1",
        "Charred Razormane Wand 0/1",
        "Razormane War Shield 0/1",
      })
      expect(RouteLine.Headline(m)).to_equal(
        "|cffffd100112|r"
          .. DOT
          .. "Weapons of Choice"
          .. DOT
          .. "Backstabber 0/1"
          .. DOT
          .. "Wand 0/1"
          .. DOT
          .. "Shield 0/1"
      )
      expect(string.sub(RouteLine.Detail(m), 1, #text)).to_equal(text)
    end
  )

  it(
    "says where each open objective's item comes from in the hover, and in short on the line when only one is open",
    function()
      local l = look()
      local game = {
        { "Bael'dun Excavator slain: 15/15", 15, 15 },
        { "Bael'dun Foreman slain: 5/5", 5, 5 },
        { "Khazgorm's Journal: 0/1", 0, 1 },
      }
      local where = {
        [3] = {
          text = "Khazgorm's Journal: drops from Prospector Khazgorm at 47.4, 85.8, 92.5% chance",
          brief = "from Prospector Khazgorm",
        },
      }
      l.name = function(q) return q == 843 and "Gann's Reclamation" or nil end
      l.status = function() return "open" end
      l.objectives = function() return 3 end
      l.progress = function(_, i) return game[i][1], game[i][2], game[i][3] end
      l.source = function(q, i) return q == 843 and where[i] or nil end
      local dig =
        { index = 120, text = "Kill dwarves at the digsite.", elements = { { kind = "complete", questId = 843 } } }
      local m = RouteLine.Describe(dig, { text = "Kill dwarves at the digsite." }, l)
      expect(RouteLine.Headline(m)).to_equal(
        "|cffffd100120|r"
          .. DOT
          .. "Gann's Reclamation"
          .. DOT
          .. "Khazgorm's Journal 0/1"
          .. DOT
          .. "from Prospector Khazgorm"
      )
      expect(RouteLine.Detail(m)).to_equal(
        "Kill dwarves at the digsite.\n|cffffd100Where:|r Khazgorm's Journal: drops from Prospector Khazgorm at 47.4, 85.8, 92.5% chance"
      )
      game[2] = { "Bael'dun Foreman slain: 3/5", 3, 5 }
      where[2] = { text = "Bael'dun Foreman: no source", brief = "x" }
      m = RouteLine.Describe(dig, { text = "Kill dwarves at the digsite." }, l)
      expect(RouteLine.Headline(m)).to_equal(
        "|cffffd100120|r" .. DOT .. "Gann's Reclamation" .. DOT .. "Foreman 3/5" .. DOT .. "Journal 0/1"
      )
      expect(m.sources).to_equal({
        "Bael'dun Foreman: no source",
        "Khazgorm's Journal: drops from Prospector Khazgorm at 47.4, 85.8, 92.5% chance",
      })
    end
  )

  it("says where the arrow aims when it is not the guide's point, on the line and in the hover", function()
    local m = RouteLine.Describe(
      { index = 9, text = "Talk to Gann Stonespire", elements = {} },
      { text = "Talk to Gann Stonespire", where = "The Barrens 46.0, 76.2", aim = "Gann Stonespire walks a path" },
      look()
    )
    expect(RouteLine.Compact(m)).to_equal(
      "|cffffd1009|r" .. DOT .. "Talk to Gann Stonespire\n|cffffd100Arrow:|r Gann Stonespire walks a path"
    )
    expect(RouteLine.Detail(m)).to_equal(
      "Talk to Gann Stonespire (guide point The Barrens 46.0, 76.2)\n|cffffd100Arrow:|r Gann Stonespire walks a path"
    )
  end)

  it("puts the aim's short form on the compact line, whole, and the full one in the hover", function()
    local full =
      "Gann Stonespire walks a path: the arrow points at its nearest point until you reach it, then leads along its walk; the line on the map shows the rest"
    local m = RouteLine.Describe(
      { index = 9, text = "Talk to Gann Stonespire", elements = {} },
      { text = "Talk to Gann Stonespire", aim = full, aimBrief = "Gann Stonespire walks a path, following it" },
      look()
    )
    local arrow = select(2, string.match(RouteLine.Compact(m), "^(.-)\n(.*)$"))
    expect(arrow).to_equal("|cffffd100Arrow:|r Gann Stonespire walks a path, following it")
    expect(select(2, string.match(RouteLine.Detail(m), "^(.-)\n(.*)$"))).to_equal("|cffffd100Arrow:|r " .. full)
  end)

  it("shows a training stop's reason and the route's note with the reasons", function()
    local m = RouteLine.Describe(
      { text = "Train at Gennia Runetotem", reason = "Bear Form is due", elements = {} },
      { text = "Train at Gennia Runetotem - Bear Form is due" },
      look(),
      nil,
      "You need 2s more"
    )
    expect(m.number).to_be_nil()
    expect(m.why).to_equal({ "Bear Form is due", "You need 2s more" })
    expect(RouteLine.Headline(m)).to_equal("Train at Gennia Runetotem")
  end)

  it("shows an inserted turn-in's reason once, as its line, when the reason is all the step says", function()
    local reason = "Turn in: Ziz Fizziks (near your next step)"
    local m = RouteLine.Describe(
      { index = 0, variant = "inserted", label = "Turn in", reason = reason, elements = {} },
      { text = reason },
      look()
    )
    m.travel = "Fly to Thunder Bluff from Devrak, The Barrens"
    expect(RouteLine.Compact(m)).to_equal(
      reason .. "\n|cffffd100First:|r Fly to Thunder Bluff from Devrak, The Barrens"
    )
  end)

  it("never repeats an inserted stop's line under it when the view adds a note to its reason", function()
    local reason = "Turn in Ziz Fizziks in Stonetalon Mountains (near your next step)"
    local m = RouteLine.Describe(
      { index = 0, variant = "inserted", label = "Turn in", reason = reason, elements = {} },
      { text = reason .. " - You need 2s more" },
      look(),
      nil,
      "You need 2s more"
    )
    expect(m.why).to_equal({ "You need 2s more" })
    expect(RouteLine.Compact(m)).to_equal(RouteLine.Short(reason, 56) .. "\n|cff9d9d9dYou need 2s more|r")
  end)

  it("labels an inserted stop by what it is instead of its step number 0, on the line and the arrow", function()
    local m = RouteLine.Describe({
      index = 0,
      variant = "inserted",
      label = "Class quest",
      reason = "Class quest: Cat Form",
      elements = { { kind = "accept", questId = 10, text = "The Great Cat Spirit" } },
    }, { text = "Class quest: Cat Form" }, look())
    expect(m.number).to_be_nil()
    expect(RouteLine.Headline(m)).to_equal(
      "|cffffd100Class quest|r" .. DOT .. "The Great Cat Spirit" .. DOT .. "500 xp"
    )
    local train = RouteLine.Describe(
      { index = 0, variant = "inserted", label = "Train", text = "Train at Sheal Runetotem", elements = {} },
      { text = "Train at Sheal Runetotem" },
      look()
    )
    expect(RouteLine.Headline(train)).to_equal("Train at Sheal Runetotem")
    expect(RouteLine.ArrowLabel(train)).to_equal("Train")
    expect(RouteLine.ArrowLabel(RouteLine.Describe(step, view, look()))).to_equal("Step 107")
  end)

  it("opens on hover to the full text with its place, every warning, the travel leg and the next steps", function()
    local m = RouteLine.Describe(step, view, look())
    local nextStep = RouteLine.Plain({ text = "Turn in Betrayal from Within" })
    nextStep.number = 108
    expect(RouteLine.Detail(m, { nextStep })).to_equal(table.concat({
      view.text .. " (Mulgore 44.9, 77.1)",
      "|cffff8040Careful:|r Stay away from the Battleboars",
      "|cffff8040Careful:|r Elites nearby",
      "|cffffd100First:|r " .. view.travel,
      "|cff9d9d9dSecond Thoughts needs Betrayal from Within first|r",
      "|cffffd100Next|r",
      "|cff9d9d9d108" .. DOT .. "Turn in Betrayal from Within|r",
    }, "\n"))
  end)
end)

describe("The step frame's switches", function()
  it("are off by default, in the Route group", function()
    expect({ ns.Features:IsOn("stepFrameLocked"), ns.Settings:Option("stepFrameLocked").group }).to_equal({
      false,
      "Route",
    })
    expect({ ns.Features:IsOn("stepFrameCombatHide"), ns.Settings:Option("stepFrameCombatHide").group }).to_equal({
      false,
      "Route",
    })
  end)
end)
