-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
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
-- loads: addon/Tauracle/Features/Survival/Options.lua
-- loads: addon/Tauracle/Display/MapPins.lua
-- loads: addon/Tauracle/Sources/RestedXP/Survival.lua
-- loads: addon/Tauracle/Features/Survival/Dangers.lua

local ns = __addon_ns
local api = ns.ClientApi
api.Now = function() return 1 end
api.InCombat = function() return false end
local level, map, faction = 10, 1429, "Alliance"
api.PlayerLevel = function() return level end
api.PlayerMapId = function() return map end
api.PlayerFaction = function() return faction end

local drawn = {}
ns.MapPins.renderer = {
  Clear = function(_, layer) drawn[layer] = {} end,
  Draw = function(_, layer, pin) drawn[layer][#drawn[layer] + 1] = pin end,
}

ns.RXPEmergency = { items = {}, spells = {} }
ns.RXPDangers = {
  Alliance = {
    [1429] = {
      { name = "Low Murloc", min = 7, max = 8, class = "Normal", x = 0.1, y = 0.1 },
      {
        name = "Even Murloc",
        min = 9,
        max = 9,
        class = "Normal",
        move = "Slow Patrol",
        x = 0.2,
        y = 0.2,
        patrol = true,
      },
      { name = "Old Ogre", min = 6, max = 6, class = "Elite", x = 0.3, y = 0.3 },
      { name = "Ogre", min = 7, max = 7, class = "Elite", move = "Idle", notes = "Charge / Stun", x = 0.4, y = 0.4 },
      { name = "Ogre Mate", min = 12, max = 12, class = "Rare Elite", x = 0.403, y = 0.402 },
    },
  },
  Horde = { [1429] = { { name = "Horde Only", min = 20, max = 20, class = "Elite", x = 0.5, y = 0.5 } } },
}

TauracleJournal = nil
ns.Journal:Init()
ns.Settings:Use(ns.SettingsAdapters.Memory.New())
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.RestedXPSurvival)
registry:Load()
ns.Sources = registry

local function names(pins)
  local out = {}
  for i, pin in ipairs(pins) do
    out[i] = pin.title
  end
  return out
end

describe("Dangerous mobs on the map", function()
  it("keep only the mobs that threaten the player's level", function()
    local pins = ns.DangerPins:PinsFor(1429, 10, "Alliance")
    expect(names(pins)).to_equal({ "Even Murloc", "Ogre", "Ogre Mate" })
    expect(ns.DangerPins.Threat({ class = "Boss", max = 30 }, 33)).to_equal(true)
    expect(ns.DangerPins.Threat({ class = "Boss", max = 30 }, 34)).to_equal(false)
  end)

  it(
    "show the player's faction's mobs only",
    function() expect(names(ns.DangerPins:PinsFor(1429, 10, "Horde"))).to_equal({ "Horde Only" }) end
  )

  it("draw one pin per place, merging the mobs within the merge radius, each marked unverified", function()
    ns.DangerPins:Refresh()
    local pins = drawn.dangers
    expect(names(pins)).to_equal({ "Even Murloc", "Ogre" })
    expect(#pins[2].members).to_equal(1)
    expect(pins[2].members[1].title).to_equal("Ogre Mate")
    expect({ pins[1].unverified, pins[2].unverified }).to_equal({ true, true })
    expect(pins[2].lines).to_equal({ { "Ogre (7)" }, { "Elite - Idle", 1, 1, 1 }, { "Charge / Stun", 1, 0.82, 0 } })
    expect(pins[2].label).to_equal("7")
    expect(ns.DangerPins:PinsFor(1429, 10, "Alliance")[3].label).to_equal("12")
    expect(ns.DangerPins.count).to_equal(3)
  end)

  it("show on the world map only", function()
    for _, pin in ipairs(drawn.dangers) do
      expect(pin.minimap).to_be_nil()
    end
  end)

  it("follow the level the level-up event gives before the game's level catches up", function()
    ns.Events:Dispatch("PLAYER_LEVEL_UP", 12)
    expect(names(drawn.dangers)).to_equal({ "Ogre Mate" })
  end)

  it("clear with the switch off and come back with it on", function()
    ns.Settings:Set("dangerPins", false)
    expect(#drawn.dangers).to_equal(0)
    ns.Settings:Set("dangerPins", true)
    expect(names(drawn.dangers)).to_equal({ "Even Murloc", "Ogre" })
  end)

  it("journal the number of mobs marked when the map or the number changes", function()
    local counts = {}
    for _, e in ipairs(TauracleJournal.entries) do
      if e.kind == "danger-pins" then counts[#counts + 1] = e.data.count end
    end
    expect(counts).to_equal({ 3, 1, 0, 3 })
  end)
end)

local function yards(a, b)
  if a.uiMapId ~= b.uiMapId then return nil end
  return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) * 1000
end

local function rows() return ns.RXPDangers.Alliance[1429] end
local function at(x, y) return { uiMapId = 1429, x = x, y = y } end

describe("Dangerous mob near the step", function()
  it("names a marked mob by its kind and level: elites, rares and patrols, never a plain mob", function()
    local r = rows()
    expect({ ns.DangerPins.Warning(r[4]), ns.DangerPins.Warning(r[2]), ns.DangerPins.Warning(r[5]) }).to_equal({
      "Ogre (elite, lvl 7) near",
      "Even Murloc (patrol, lvl 9) near",
      "Ogre Mate (rare elite, lvl 12) near",
    })
    expect({ ns.DangerPins.Marked(r[1]), ns.DangerPins.Marked(r[2]), ns.DangerPins.Marked(r[3]) }).to_equal({
      false,
      true,
      true,
    })
  end)

  it("finds the nearest threatening marked mob within 100 yards of the player or of the step's aim", function()
    local nearest = function(playerLevel, places)
      local row = ns.DangerPins.Nearest(rows(), 1429, playerLevel, places, yards)
      return row and row.name
    end
    expect(nearest(10, { at(0.41, 0.41) })).to_equal("Ogre Mate")
    expect(nearest(10, { at(0.2, 0.25) })).to_equal("Even Murloc")
    expect(nearest(10, { at(0.1, 0.1) })).to_be_nil()
    expect(nearest(10, { at(0.1, 0.1), at(0.39, 0.36) })).to_equal("Ogre")
    expect(nearest(10, { at(0.3, 0.32) })).to_be_nil()
  end)

  it(
    "puts the nearest one on the step frame, and the sound once per mob per five minutes only with its switch on",
    function()
      local shown, sounds, clock = "none", 0, 1000
      ns.RouteLine = { SetDanger = function(_, d) shown = d and d.text or false end }
      api.YardsBetween = yards
      api.AlertSound = function() sounds = sounds + 1 end
      api.Now = function() return clock end
      ns.Events:Dispatch("PLAYER_LEVEL_UP", 10)
      api.PlayerMapPosition = function() return 1429, 0.41, 0.41 end
      ns.DangerPins:Check()
      expect({ shown, sounds }).to_equal({ "Ogre Mate (rare elite, lvl 12) near", 0 })
      ns.Settings:Set("dangerWarningSound", true)
      ns.DangerPins:Check()
      clock = 1100
      ns.DangerPins:Check()
      expect(sounds).to_equal(1)
      clock = 1301
      ns.DangerPins:Check()
      expect(sounds).to_equal(2)
      api.PlayerMapPosition = function() return 1429, 0.1, 0.1 end
      ns.DangerPins:Check()
      expect(shown).to_equal(false)
      ns.Settings:Set("dangerWarningSound", false)
    end
  )

  it("reads the aim from the route arrow", function()
    local shown
    ns.RouteLine = { SetDanger = function(_, d) shown = d and d.text or false end }
    ns.Arrow = { target = at(0.2, 0.22) }
    ns.DangerPins:Check()
    expect(shown).to_equal("Even Murloc (patrol, lvl 9) at the step")
    ns.Arrow = nil
  end)

  it("clears the warning with Warn me near dangerous mobs off", function()
    local shown
    ns.RouteLine = { SetDanger = function(_, d) shown = d and d.text or false end }
    api.PlayerMapPosition = function() return 1429, 0.41, 0.41 end
    ns.Settings:Set("dangerWarning", false)
    ns.DangerPins:Check()
    expect(shown).to_equal(false)
    ns.Settings:Set("dangerWarning", true)
    ns.DangerPins:Check()
    expect(shown).to_equal("Ogre Mate (rare elite, lvl 12) near")
  end)
end)

describe(
  "A patrol on the danger list (Steelsnap's line in RXPGuides dangerousMobs.lua) is near wherever its path passes, not only where it starts",
  function()
    local LINE = {
      13.05,
      26.42,
      13.40,
      27.20,
      13.87,
      28.83,
      14.15,
      29.65,
      14.46,
      30.46,
      15.12,
      31.63,
      15.57,
      31.70,
      16.19,
      30.80,
      16.86,
      30.01,
      17.20,
      29.62,
      17.62,
      28.03,
      17.98,
      27.32,
      18.49,
      26.72,
      18.64,
      26.10,
      18.68,
      24.65,
      18.52,
      23.98,
      18.10,
      23.59,
      17.90,
      23.13,
      17.62,
      22.94,
      17.55,
      22.55,
      17.20,
      22.27,
      17.88,
      20.75,
      17.98,
      20.25,
      17.65,
      19.42,
      17.24,
      18.91,
      16.65,
      18.59,
      16.23,
      18.51,
      15.70,
      18.67,
      14.72,
      19.73,
      14.54,
      20.11,
      13.28,
      20.01,
      12.95,
      19.89,
      12.44,
      20.44,
      11.92,
      20.87,
      11.17,
      22.50,
      11.17,
      23.26,
      11.30,
      23.78,
      11.48,
      24.04,
      11.59,
      24.56,
      11.92,
      25.08,
      13.05,
      26.42,
    }
    local path = {}
    for i = 1, #LINE, 2 do
      path[#path + 1] = { LINE[i] / 100, LINE[i + 1] / 100 }
    end
    local STEELSNAP = {
      name = "Steelsnap",
      min = 30,
      max = 30,
      class = "Normal",
      move = "Slow Patrol",
      notes = "2 adds",
      x = 0.1305,
      y = 0.2642,
      patrol = true,
      path = path,
    }
    local NEEDLES = 1441
    local function needles(a, b)
      if a.uiMapId ~= b.uiMapId then return nil end
      return math.sqrt(((a.x - b.x) * 4400) ^ 2 + ((a.y - b.y) * 2933) ^ 2)
    end
    local function spot(x, y) return { uiMapId = NEEDLES, x = x / 100, y = y / 100 } end
    local CASES = {
      {
        "where Turok died at 28, 228 yards from the line's start and within 21 of its path",
        28,
        spot(15.04, 19.23),
        "Steelsnap",
        21,
      },
      { "at the line's start", 28, spot(13.05, 26.42), "Steelsnap", 0.5 },
      { "on the far side of the loop", 28, spot(18.68, 24.65), "Steelsnap", 0.5 },
      { "more than 100 yards off every leg", 28, spot(30, 30), nil },
      { "past the level a normal mob threatens (a level 30 one through 31)", 32, spot(15.04, 19.23), nil },
    }
    for _, c in ipairs(CASES) do
      it(c[1], function()
        local row, d = ns.DangerPins.Nearest({ STEELSNAP }, NEEDLES, c[2], { c[3] }, needles)
        expect({ row and row.name, c[5] and d and d <= c[5] or nil }).to_equal({ c[4], c[5] and true or nil })
      end)
    end

    it("still measures a row with no path at its one point", function()
      local pinned = { name = "Pinned", min = 30, max = 30, class = "Elite", x = 0.5, y = 0.5 }
      local function nearest(x)
        local row = ns.DangerPins.Nearest({ pinned }, NEEDLES, 28, { spot(x, 50) }, needles)
        return row and row.name
      end
      expect({ nearest(51), nearest(53) }).to_equal({ "Pinned", nil })
    end)
  end
)
