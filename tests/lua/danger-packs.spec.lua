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
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Settings/Options.lua
-- loads: addon/Tauracle/Features/Quests/Options.lua
-- loads: addon/Tauracle/Features/Survival/Options.lua
-- loads: addon/Tauracle/Display/MapPins.lua
-- loads: addon/Tauracle/Features/Quests/Objectives.lua
-- loads: addon/Tauracle/Sources/RestedXP/Survival.lua
-- loads: addon/Tauracle/Features/Survival/Dangers.lua
-- loads: addon/Tauracle/Features/Survival/Threat.lua

local ns = __addon_ns
local api = ns.ClientApi
local MAP = 1442
local clock, level, faction = 1000, 25, "Horde"
api.Now = function() return clock end
api.InCombat = function() return false end
api.PlayerLevel = function() return level end
api.PlayerMapId = function() return MAP end
api.PlayerFaction = function() return faction end
api.AlertSound = function() end
-- 1000 yards across the map in these tests: the cluster radius (0.05) is 50 yards.
api.YardsBetween = function(a, b)
  if a.uiMapId ~= b.uiMapId then return nil end
  return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) * 1000
end

-- An elite of each faction's own data stands by the pack at 70, 70 only.
ns.RXPEmergency = { items = {}, spells = {} }
ns.RXPDangers = {
  Alliance = { [MAP] = { { name = "Ironfist Brute", min = 27, max = 27, class = "Elite", x = 0.72, y = 0.70 } } },
  Horde = { [MAP] = { { name = "Grimtotem Brute", min = 27, max = 27, class = "Elite", x = 0.72, y = 0.70 } } },
}

TauracleJournal = nil
ns.Journal:Init()
ns.Settings:Use(ns.SettingsAdapters.Memory.New())
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.RestedXPSurvival)
registry:Load()
ns.Sources = registry

-- `count` spawns of one mob in a ring 10 yards around (x, y).
local function spawns(count, x, y)
  local out = {}
  for i = 1, count do
    local a = i * 2 * math.pi / count
    out[i] = { uiMapId = MAP, x = x + 0.01 * math.cos(a), y = y + 0.01 * math.sin(a) }
  end
  return out
end
local function at(x, y) return { uiMapId = MAP, x = x, y = y } end
local function kill(name, ...)
  local points = {}
  for _, spot in ipairs({ ... }) do for _, p in ipairs(spot) do points[#points + 1] = p end end
  return { name = name, points = points }
end

local harpy = "Bloodfury Harpy"
-- The cases: the mobs the step asks to kill (Route:Kills), where the player and the step's aim are, and the step
-- frame's danger line (false: none).
local CASES = {
  { name = "no kill objective", kills = {}, player = at(0.30, 0.30), shown = false },
  { name = "a spot below the threshold", kills = { kill(harpy, spawns(3, 0.30, 0.30)) }, player = at(0.30, 0.30), shown = false },
  { name = "a spot at the threshold", kills = { kill(harpy, spawns(4, 0.30, 0.30)) }, player = at(0.30, 0.30),
    shown = "Bloodfury Harpy pack (4 spawns) near" },
  { name = "two spots, the nearest wins", kills = { kill(harpy, spawns(6, 0.30, 0.30)), kill("Bloodfury Slayer", spawns(5, 0.30, 0.45)) },
    player = at(0.30, 0.36), shown = "Bloodfury Harpy pack (6 spawns) near" },
  { name = "a mixed spot names its commonest mob and how many kinds",
    kills = { kill(harpy, spawns(3, 0.30, 0.30)), kill("Bloodfury Slayer", spawns(5, 0.30, 0.30)), kill("Bloodfury Ambusher", spawns(2, 0.30, 0.30)) },
    player = at(0.30, 0.30), shown = "Bloodfury Slayer pack (10 spawns, 3 kinds) near" },
  { name = "a spot beyond 100 yards", kills = { kill(harpy, spawns(6, 0.30, 0.30)) }, player = at(0.30, 0.42), shown = false },
  { name = "a spot near the step's aim but not the player", kills = { kill(harpy, spawns(6, 0.30, 0.30)) }, player = at(0.90, 0.90),
    aim = at(0.31, 0.31), shown = "Bloodfury Harpy pack (6 spawns) near" },
  { name = "an elite and a pack both near: the elite wins", kills = { kill(harpy, spawns(5, 0.70, 0.70)) }, player = at(0.70, 0.70),
    shown = { Alliance = "Ironfist Brute (elite, lvl 27) near", Horde = "Grimtotem Brute (elite, lvl 27) near" } },
  { name = "the objective done: Route:Kills leaves it out", kills = {}, player = at(0.30, 0.30), shown = false },
  { name = "a spot on another map", kills = { { name = harpy, points = { { uiMapId = 1, x = 0.3, y = 0.3 }, { uiMapId = 1, x = 0.3, y = 0.3 },
    { uiMapId = 1, x = 0.3, y = 0.3 }, { uiMapId = 1, x = 0.3, y = 0.3 } } } }, player = at(0.30, 0.30), shown = false },
}

-- Characters of both factions and several classes: the warning reads neither class nor race.
local CHARACTERS = {
  { faction = "Alliance", class = "WARRIOR", race = "Human", level = 25 },
  { faction = "Alliance", class = "MAGE", race = "Gnome", level = 24 },
  { faction = "Horde", class = "DRUID", race = "Tauren", level = 25 },
  { faction = "Horde", class = "ROGUE", race = "Scourge", level = 26 },
}

local shown, alerts
local function drive(case, character)
  faction, level = character.faction, character.level
  api.PlayerClass = function() return character.class end
  api.PlayerRaceFile = function() return character.race end
  api.PlayerMapPosition = function() return case.player.uiMapId, case.player.x, case.player.y end
  ns.Arrow = case.aim and { target = case.aim } or nil
  ns.Facade.Route = { Kills = function(_, step) return step.kills end, Point = function() return nil end }
  ns.RouteLine = { step = { kills = case.kills }, SetDanger = function(_, d) shown = d and d.text or false end }
  ns.DangerPins.level = level
  ns.DangerPins:Check()
  return shown
end

ns.Alert = { Show = function(_, text) alerts[#alerts + 1] = text end }

describe("A pack of the step's kill mobs near", function()
  for _, character in ipairs(CHARACTERS) do
    for _, case in ipairs(CASES) do
      it(string.format("%s (%s %s %s)", case.name, character.faction, character.race, character.class), function()
        alerts, clock = {}, clock + 1000
        local want = type(case.shown) == "table" and case.shown[character.faction] or case.shown
        expect(drive(case, character)).to_equal(want)
        local isPack = want and string.find(want, " pack ", 1, true) ~= nil
        expect(alerts).to_equal(isPack and { want } or {})
      end)
    end
  end

  it("shows the alert once per spot every five minutes, and journals the spot named when it changes", function()
    local character, near, other = CHARACTERS[3], CASES[3], CASES[5]
    alerts, clock = {}, clock + 1000
    local before = #TauracleJournal.entries
    drive(near, character)
    clock = clock + 299
    drive(near, character)
    expect(#alerts).to_equal(1)
    clock = clock + 1
    drive(near, character)
    expect(#alerts).to_equal(2)
    drive(other, character)
    local named = {}
    for i = before + 1, #TauracleJournal.entries do
      local e = TauracleJournal.entries[i]
      if e.kind == "danger-pack" then named[#named + 1] = e.subject .. ":" .. e.data.spawns .. ":" .. e.data.kinds end
    end
    expect(named).to_equal({ harpy .. ":4:1", "Bloodfury Slayer:10:3" })
  end)

  it("clears with Warn me near a pack of quest mobs off, and comes back with it on", function()
    alerts = {}
    expect(ns.Settings:Get("dangerPackWarning")).to_equal(true)
    ns.Settings:Set("dangerPackWarning", false)
    expect(drive(CASES[3], CHARACTERS[2])).to_equal(false)
    ns.Settings:Set("dangerPackWarning", true)
    expect(drive(CASES[3], CHARACTERS[2])).to_equal("Bloodfury Harpy pack (4 spawns) near")
  end)

  it("counts a pack from PACK_SPAWNS spawns, a judgment to tune in play", function()
    expect(ns.DangerPins.PACK_SPAWNS).to_equal(4)
  end)
end)

describe("The death entry", function()
  local harpies = { id = "harpies-25", index = 14 }
  -- Each case: the danger case shown before the death, the route step, the fight (seconds from its start to the
  -- death, and from its end, nil while it lasts), and the entry's fields.
  local DEATHS = {
    { name = "in a fight by a pack on a route step", danger = CASES[4], current = { value = harpies, position = 31 }, fight = { 12 },
      want = { subject = "harpies-25", step = "harpies-25", index = 14, position = 31, danger = "Bloodfury Harpy pack (6 spawns) near", combatSeconds = 12 } },
    { name = "by an elite", danger = CASES[8], current = { value = harpies, position = 31 }, fight = { 5 },
      want = { subject = "harpies-25", step = "harpies-25", index = 14, position = 31, danger = { Alliance = "Ironfist Brute (elite, lvl 27) near",
        Horde = "Grimtotem Brute (elite, lvl 27) near" }, combatSeconds = 5 } },
    { name = "with no danger shown and no route step", danger = CASES[1], fight = { 3 },
      want = { subject = "no step", danger = "none", combatSeconds = 3 } },
    { name = "just after the game ended the fight", danger = CASES[1], fight = { 9, 2 }, want = { subject = "no step", danger = "none", combatSeconds = 9 } },
    { name = "long after the last fight", danger = CASES[1], fight = { 40, 30 }, want = { subject = "no step", danger = "none" } },
    { name = "with no fight this session", danger = CASES[1], want = { subject = "no step", danger = "none" } },
  }

  for _, character in ipairs({ CHARACTERS[2], CHARACTERS[3] }) do
    for _, case in ipairs(DEATHS) do
      it(string.format("%s (%s %s %s)", case.name, character.faction, character.race, character.class), function()
        clock = clock + 1000
        alerts = {}
        drive(case.danger, character)
        ns.DangerPins.combatFrom, ns.DangerPins.combatTo = nil, nil
        if case.fight then
          clock = clock - case.fight[1]
          ns.Events:Dispatch("PLAYER_REGEN_DISABLED")
          clock = clock + case.fight[1]
          if case.fight[2] then
            clock = clock - case.fight[2]
            ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
            clock = clock + case.fight[2]
          end
        end
        ns.Facade.Route.current = case.current
        ns.Events:Dispatch("PLAYER_DEAD")
        local e = TauracleJournal.entries[#TauracleJournal.entries]
        local d = e.data
        local want = case.want
        local danger = type(want.danger) == "table" and want.danger[character.faction] or want.danger
        expect({ e.kind, e.subject, d.step, d.index, d.position, d.danger, d.combatSeconds, d.level, d.uiMapId, d.x, d.y }).to_equal({
          "death", want.subject, want.step, want.index, want.position, danger, want.combatSeconds, character.level, MAP,
          case.danger.player.x, case.danger.player.y })
      end)
    end
  end
end)

describe("The death entry with the curated mobs loaded", function()
  local MOBS = {
    [10] = { id = 10, name = "Steelsnap", maxLevel = 30, rank = "normal", family = "Hyena", react = { Horde = "hostile", Alliance = "hostile" } },
    [11] = { id = 11, name = "Pesterhide Snarler", maxLevel = 29, rank = "normal", family = "Hyena", react = { Horde = "hostile", Alliance = "hostile" } },
  }
  local SPAWNS = { { npcId = 10, x = 0.30, y = 0.30 }, { npcId = 11, x = 0.305, y = 0.30 }, { npcId = 11, x = 0.30, y = 0.305 } }

  for _, character in ipairs({ CHARACTERS[2], CHARACTERS[3] }) do
    it("names the hostile mobs within reach of where the player fell (" .. character.faction .. ")", function()
      clock = clock + 1000
      drive(CASES[1], character)
      ns.Mobs = { Mob = function(_, id) return MOBS[id] end, Near = function() return SPAWNS end }
      api.MapSize = function(uiMapId) if uiMapId == MAP then return 1000, 1000 end end
      ns.Facade.Route.current = nil
      ns.Events:Dispatch("PLAYER_DEAD")
      ns.Mobs, api.MapSize = nil, nil
      local d = TauracleJournal.entries[#TauracleJournal.entries].data
      local want = "3 hostile mobs within reach: 1 Steelsnap (30), 2 Pesterhide Snarler (29)"
      expect(tostring(d.threat)).to_equal(want)
      expect(tostring(d.danger)).to_equal(want)
      expect(d.threatScore > ns.Threat.SOLO_MAX).to_equal(true)
    end)
  end
end)

describe("A marked mob beside the step's kill pull", function()
  local THREAT = "Murloc is level 35 (+1) with 1 Naga (35) close by: likely a 2-mob pull. Come back at 35."
  local GIANT = { name = "Giant", min = 38, max = 39, class = "Elite", move = "Patrol", x = 0.30, y = 0.50 }
  local WALKER = { id = 42, name = "Giant", minLevel = 38, maxLevel = 39, rank = "elite" }
  local SEARCHER = { id = 43, name = "Searcher", minLevel = 39, maxLevel = 40, rank = "elite" }
  local SCOUT = { id = 44, name = "Scout", minLevel = 39, maxLevel = 40, rank = "normal" }
  local CASES_BOTH = {
    { "a marked elite near comes first, the pull after it", { GIANT }, nil, true, "Giant (elite patrol, lvl 38-39) near. " .. THREAT },
    { "a patrol near the arrow no list marks", {}, { WALKER, 37, {} }, true, "Giant (elite patrol, lvl 38-39) near. " .. THREAT },
    { "two patrols there", {}, { WALKER, 37, { SEARCHER } }, true, "Giant and Searcher (elite patrols, lvl 38-40) near. " .. THREAT },
    { "three patrols there", {}, { WALKER, 37, { SEARCHER, WALKER } }, true, "Giant (elite patrol, lvl 38-39) and 2 more near. " .. THREAT },
    { "a patrol of another rank beside it", {}, { WALKER, 37, { SCOUT } }, true, "Giant (elite patrol, lvl 38-39) and 1 more near. " .. THREAT },
    { "a patrol and no kill pull", {}, { WALKER, 37, {} }, false, "Giant (elite patrol, lvl 38-39) near" },
    { "neither", {}, nil, true, THREAT },
  }
  for _, c in ipairs(CASES_BOTH) do
    it(c[1], function()
      clock = clock + 1000
      local ask, near = ns.Sources, ns.Threat and ns.Threat.PatrolNear
      ns.Sources = { Ask = function() return { value = c[2] } end }
      ns.Threat = ns.Threat or {}
      ns.Threat.PatrolNear = function() if c[3] then return c[3][1], c[3][2], c[3][3] end end
      ns.Mobs, api.MapSize = {}, function() return 1000, 1000 end
      ns.ThreatHolds = { Assess = function(_, q)
        return c[4] and { questId = q, text = THREAT, score = 9, pull = { target = { name = "Murloc" }, adds = { {} } }, spot = { uiMapId = MAP, x = 0.9, y = 0.9 } } or nil
      end }
      api.IsQuestInLog = function() return true end
      faction, level = "Horde", 34
      api.PlayerMapPosition = function() return MAP, 0.30, 0.45 end
      ns.Arrow = { target = { uiMapId = MAP, x = 0.30, y = 0.47 } }
      ns.Facade.Route = { Kills = function() return {} end, Point = function() return nil end }
      ns.RouteLine = { step = { elements = { { kind = "complete", questId = 1 } } }, SetDanger = function(_, d) shown = d and d.text or false end }
      ns.DangerPins:Check()
      ns.ThreatHolds, ns.Mobs, ns.Arrow, api.MapSize, ns.Sources, ns.Threat.PatrolNear = nil, nil, nil, nil, ask, near
      expect(shown).to_equal(c[5])
    end)
  end
end)

describe("The step's kill pull named on the step frame (Survival Threat)", function()
  local TEXT = "Steelsnap is level 30 (+2) with 2 Pesterhide Snarler (29) close by: likely a 3-mob pull. Come back at 32, pull the Pesterhide Snarlers first, or bring help."
  local function assessed(q)
    return { questId = q, text = TEXT, score = 9.85, back = 32, pull = { target = { name = "Steelsnap" }, adds = { {}, {} } },
      spot = { uiMapId = MAP, x = 0.30, y = 0.30 } }
  end
  local CASES_NEAR = {
    { "before arriving, 150 yards off: named, no alert", at(0.30, 0.45), TEXT, 0 },
    { "within 100 yards of the spot: named and alerted once", at(0.30, 0.36), TEXT, 1 },
  }
  for _, c in ipairs(CASES_NEAR) do
    it(c[1], function()
      clock = clock + 1000
      alerts = {}
      ns.ThreatHolds = { Assess = function(_, q) return assessed(q) end }
      api.IsQuestInLog = function() return true end
      faction, level = "Horde", 28
      api.PlayerMapPosition = function() return c[2].uiMapId, c[2].x, c[2].y end
      ns.Arrow = nil
      ns.Facade.Route = { Kills = function() return {} end, Point = function() return nil end }
      ns.RouteLine = { step = { elements = { { kind = "complete", questId = 1131 } } }, SetDanger = function(_, d) shown = d and d.text or false end }
      ns.DangerPins:Check()
      ns.ThreatHolds = nil
      expect(shown).to_equal(c[3])
      expect(#alerts).to_equal(c[4])
    end)
  end

  local SCORES = { [1131] = 9.85, [4000] = 3.2 }
  for _, order in ipairs({ { 4000, 1131 }, { 1131, 4000 } }) do
    it("names the hardest pull of a step with several kill quests (listed " .. order[1] .. ", " .. order[2] .. ")", function()
      clock = clock + 1000
      ns.ThreatHolds = { Assess = function(_, q)
        local a = assessed(q)
        a.score, a.text = SCORES[q], "Quest " .. q
        return a
      end }
      api.IsQuestInLog = function() return true end
      faction, level = "Horde", 28
      api.PlayerMapPosition = function() return MAP, 0.30, 0.45 end
      ns.Arrow = nil
      ns.Facade.Route = { Kills = function() return {} end, Point = function() return nil end }
      ns.RouteLine = { step = { elements = { { kind = "complete", questId = order[1] }, { kind = "complete", questId = order[2] } } },
        SetDanger = function(_, d) shown = d and d.text or false end }
      ns.DangerPins:Check()
      ns.ThreatHolds = nil
      expect(shown).to_equal("Quest 1131")
    end)
  end
end)
