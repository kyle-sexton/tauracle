-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/ClientApi/Survival.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Kernel/Notices.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Settings/Options.lua
-- loads: addon/Tauracle/Features/Survival/Options.lua
-- loads: addon/Tauracle/Display/Alert.lua
-- loads: addon/Tauracle/Sources/RestedXP/Survival.lua
-- loads: addon/Tauracle/Features/Survival/Service.lua

local ns = __addon_ns
local api = ns.ClientApi

local function fake(kind)
  local object = { kind = kind, shown = false, alpha = 1 }
  object.SetText = function(self, text) self.text = text end
  object.Show = function(self) self.shown = true end
  object.Hide = function(self) self.shown = false end
  object.SetAlpha = function(self, a) self.alpha = a end
  object.SetScript = function(self, name, fn) self[name] = fn end
  object.CreateFontString = function() return fake("FontString") end
  object.CreateTexture = function() return fake("Texture") end
  return setmetatable(object, {
    __index = function()
      return function() end
    end,
  })
end
api.CreateFrame = function() return fake("Frame") end
api.Global = function() return fake("UIParent") end

local combat, health, alphaPath = false, { 100, 100, false }, true
local sounds, breath, tick = 0, nil, nil
api.Now = function() return 50 end
api.Print = function() end
api.InCombat = function() return combat end
api.PlayerHealth = function() return health[1], health[2], health[3] end
api.PlayerDead = function() return false end
api.HealthProbe = function() return { check = true, secret = health[3], alphaPath = alphaPath } end
api.HealthAlphaSupported = function() return alphaPath end
api.HealthAlpha = function(fraction) return "alpha below " .. fraction end
api.AlertSound = function() sounds = sounds + 1 end
api.BreathLeft = function() return breath end
api.Ticker = function(_, fn)
  tick = fn
  return { Cancel = function() tick = nil end }
end

local bag = { [118] = 3, [1251] = 1, [4540] = 5 }
api.BagItemCounts = function() return bag end
api.ItemName = function(id) return ({ [118] = "Minor Healing Potion", [4540] = "Tough Hunk of Bread" })[id] end
api.KnowsSpell = function(id) return id == 20580 end
api.SpellName = function(id) return ({ [20580] = "Shadowmeld", [22812] = "Barkskin" })[id] end
api.PlayerRaceFile = function() return "NightElf" end
api.PlayerClass = function() return "DRUID" end
ns.RXPEmergency = {
  items = { [118] = "minor healing potion", [1251] = "linen bandage", [2459] = "swiftness potion" },
  spells = { NightElf = { [20580] = "shadowmeld" }, DRUID = { [22812] = "barkskin" } },
}

TauracleJournal = nil
ns.Journal:Init()
ns.Settings:Use(ns.SettingsAdapters.Memory.New())
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.RestedXPSurvival)
registry:Load()
ns.Sources = registry

local S = Tauracle.Survival

local function entries(kind)
  local out = {}
  for _, e in ipairs(TauracleJournal.entries) do
    if e.kind == kind then out[#out + 1] = e end
  end
  return out
end

local function setHealth(current)
  health = { current, 100, false }
  return S:CheckHealth()
end

describe("Low-health alert", function()
  it(
    "fires below 20%, not at 20%, on screen with a sound, a notice and an alert entry naming what the player has",
    function()
      expect(setHealth(20)).to_equal("compare")
      expect(sounds).to_equal(0)
      setHealth(19)
      local text = "Low health: 19%. You have: Linen Bandage, Minor Healing Potion (3), Shadowmeld"
      expect(ns.Alert.frame.text.text).to_equal(text)
      expect(ns.Alert.frame.shown).to_equal(true)
      expect(ns.Alert.glow.shown).to_equal(true)
      expect(sounds).to_equal(1)
      expect(ns.Notices:Recent()[1].text).to_equal("Tauracle: " .. text)
      local alerts = entries("alert")
      expect(#alerts).to_equal(1)
      expect({ alerts[1].subject, alerts[1].data }).to_equal({
        "low-health",
        { kind = "low-health", health = 19, threshold = 20, helpers = 3, first = "Linen Bandage" },
      })
    end
  )

  it(
    "fires once per drop: quiet while health stays low or climbs short of 30%, again after it re-arms above 30%",
    function()
      setHealth(12)
      setHealth(25)
      setHealth(15)
      expect(sounds).to_equal(1)
      setHealth(29)
      setHealth(18)
      expect(sounds).to_equal(1)
      setHealth(30)
      setHealth(18)
      expect(sounds).to_equal(2)
      expect(#entries("alert")).to_equal(2)
    end
  )

  it("moves to 35% with the earlier warning switched on", function()
    setHealth(100)
    ns.Settings:Set("survivalEarlyWarning", true)
    setHealth(35)
    expect(sounds).to_equal(2)
    setHealth(34)
    expect(sounds).to_equal(3)
    expect(entries("alert")[3].data.threshold).to_equal(35)
    setHealth(100)
    ns.Settings:Set("survivalEarlyWarning", false)
  end)

  it("says so when nothing in the bags or spellbook helps", function()
    local had = bag
    bag = { [4540] = 5 }
    api.KnowsSpell = function() return false end
    setHealth(10)
    expect(ns.Alert.frame.text.text).to_equal("Low health: 10%. Nothing in your bags or spellbook for it.")
    bag = had
    api.KnowsSpell = function(id) return id == 20580 end
    setHealth(100)
  end)

  it("stays silent with its switch off", function()
    ns.Settings:Set("survivalLowHealth", false)
    local before = sounds
    expect(setHealth(5)).to_be_nil()
    expect(sounds).to_equal(before)
    health = { 100, 100, false }
    ns.Settings:Set("survivalLowHealth", true)
  end)

  it("ignores another unit's health event and checks the player's", function()
    local before = sounds
    health = { 5, 100, false }
    ns.Events:Dispatch("UNIT_HEALTH", "target")
    expect(sounds).to_equal(before)
    ns.Events:Dispatch("UNIT_HEALTH", "player")
    expect(sounds).to_equal(before + 1)
    setHealth(100)
  end)
end)

describe("Low-health alert while the game hides health", function()
  it(
    "binds the glow's alpha to the hidden value at the threshold, with no comparison, sound, notice or entry",
    function()
      combat = true
      local before, alerts, notices = sounds, #entries("alert"), #ns.Notices:Recent()
      health = { nil, nil, true }
      expect(S:CheckHealth()).to_equal("secret")
      expect(ns.Alert.glow.alpha).to_equal("alpha below 0.2")
      expect(ns.Alert.glow.shown).to_equal(true)
      expect({ sounds, #entries("alert"), #ns.Notices:Recent() }).to_equal({ before, alerts, notices })
    end
  )

  it("turns the glow off for the dead and the ghost, and back on after resurrection", function()
    local dead = false
    api.PlayerDead = function() return dead end
    local function after(event, isDead, ...)
      dead = isDead
      ns.Events:Dispatch(event, ...)
      return ns.Alert.glow.shown
    end
    expect({
      after("UNIT_HEALTH", false, "player"),
      after("PLAYER_DEAD", true),
      after("UNIT_HEALTH", true, "player"),
      after("PLAYER_ALIVE", true),
      after("PLAYER_UNGHOST", false),
    }).to_equal({ true, false, false, false, true })
    after("PLAYER_DEAD", true)
    expect(after("PLAYER_ALIVE", false)).to_equal(true)
    api.PlayerDead = function() return false end
  end)

  it("reports no path when this client lacks the curve calls", function()
    alphaPath = false
    expect(S:CheckHealth()).to_equal("none")
    alphaPath = true
  end)

  it("frees the glow and compares again once health is readable", function()
    combat = false
    expect(setHealth(100)).to_equal("compare")
    expect(ns.Alert.glow.shown).to_equal(false)
    expect(ns.Alert.bound).to_equal(false)
  end)

  it("journals the path the first time each is taken", function()
    local paths = {}
    for i, e in ipairs(entries("alert-path")) do
      paths[i] = e.data.path
    end
    expect(paths).to_equal({ "compare", "secret", "none" })
  end)

  it("probes whether health is secret once out of combat and once in combat", function()
    local probes = entries("health-probe")
    expect(#probes).to_equal(2)
    expect({ probes[1].subject, probes[1].data }).to_equal({
      "out",
      { combat = false, check = true, secret = false, alphaPath = true },
    })
    expect({ probes[2].subject, probes[2].data }).to_equal({
      "combat",
      { combat = true, check = true, secret = true, alphaPath = true },
    })
  end)
end)

describe("Drowning alert", function()
  it("fires once when the breath falls below a fifth, however long the player stays under", function()
    local before = sounds
    ns.Events:Dispatch("MIRROR_TIMER_START", "BREATH", 60000, 60000, -1)
    breath = 13000
    tick()
    expect(sounds).to_equal(before)
    breath = 11000
    tick()
    expect(ns.Alert.frame.text.text).to_equal("Drowning: 11 seconds of breath left. Swim up now.")
    breath = 4000
    tick()
    expect(sounds).to_equal(before + 1)
    local last = entries("alert")[#entries("alert")]
    expect({ last.subject, last.data }).to_equal({ "drowning", { kind = "drowning", breath = 11 } })
  end)

  it("ignores the other mirror timers, and a second start while still under", function()
    ns.Events:Dispatch("MIRROR_TIMER_START", "EXHAUSTION", 60000, 60000, -1)
    ns.Events:Dispatch("MIRROR_TIMER_START", "BREATH", 9000, 60000, -1)
    breath = 3000
    tick()
    expect(#entries("alert")).to_equal(6)
  end)

  it("fires again in the next submersion, after the breath timer stops", function()
    ns.Events:Dispatch("MIRROR_TIMER_STOP", "BREATH")
    expect(tick).to_be_nil()
    ns.Events:Dispatch("MIRROR_TIMER_START", "BREATH", 60000, 60000, -1)
    breath = 6000
    tick()
    expect(#entries("alert")).to_equal(7)
  end)

  it("ends the submersion when the timer starts filling, and stays silent with its switch off", function()
    ns.Events:Dispatch("MIRROR_TIMER_START", "BREATH", 6000, 60000, 1)
    expect(tick).to_be_nil()
    ns.Settings:Set("survivalDrowning", false)
    ns.Events:Dispatch("MIRROR_TIMER_START", "BREATH", 60000, 60000, -1)
    breath = 2000
    tick()
    expect(#entries("alert")).to_equal(7)
    ns.Events:Dispatch("MIRROR_TIMER_STOP", "BREATH")
    ns.Settings:Set("survivalDrowning", true)
  end)
end)

describe("Survival section of the Now tab", function()
  it(
    "names the threshold and what the player has",
    function()
      expect(S:Sections()).to_equal({
        {
          title = "Survival",
          lines = {
            "Low-health alert below 20% health.",
            "You have: Linen Bandage, Minor Healing Potion (3), Shadowmeld",
          },
        },
      })
    end
  )
end)
