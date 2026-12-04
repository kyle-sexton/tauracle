-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Quests/Options.lua
-- loads: addon/Tauracle/Features/Gear/Options.lua
-- loads: addon/Tauracle/Features/Training/Options.lua
-- loads: addon/Tauracle/Features/Talents/Options.lua
-- loads: addon/Tauracle/Features/Gathering/Options.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Automation/Options.lua
-- loads: addon/Tauracle/Features/Settings/Options.lua
-- loads: addon/Tauracle/Features/CombatSetup/Options.lua
-- loads: addon/Tauracle/Features/Survival/Options.lua

local ns = __addon_ns
ns.ClientApi.Now = function() return 1 end
ns.ClientApi.InCombat = function() return false end
TauracleJournal = nil
ns.Journal:Init()
local S, F = ns.Settings, ns.Features
S:Use(ns.SettingsAdapters.Memory.New(), S.CombatDeferred, S.Journaled)

-- The switches Kernel/Features.lua listed before the port, each on until switched off, the one Phase 19 adds and
-- the trainer window summary.
local SWITCHES = { "questPins", "gearVerdicts", "rewardHighlight", "trainerNotice", "talentPlan", "gatheringPins", "routeLine",
  "routeArrow", "questAutomation", "gameSettings", "combatSetup", "lootSettings", "comboHint", "trainerOverlay" }
-- Phase 18's switches and their defaults: grey and repeatable quests stay off the map, as in Questie's defaults.
local PHASE18 = { questObjectives = true, questXp = true, questTrivial = false, questRepeatable = false, questGroup = true,
  questTooltips = true, questNameplates = true, breadcrumbWarning = true, gatherOre = true, gatherHerb = true,
  gatherContainer = true, gatherFishing = true, gatheringMinimap = true, gatheringWorldMap = true, gatheringTrackingNotice = true,
  gatheringLearn = true, mapPinMerge = true, gatheringNearRoute = true, gatheringHideGrey = true }
-- Phase 21's route automations and helpers, each its own switch, on by default.
local PHASE21 = { routeFlight = true, routeHearth = true, routeGossip = true, questItemButton = true, targetMacro = true }
-- Objective areas for every quest in the log, on by default; off marks the route's quests only.
local PHASE26 = { questObjectivesAll = true }
-- Towns and services on the map (Features/Quests/Townsfolk.lua), one switch per kind and where they show; the old
-- townsfolkPins switch is gone, its value moved onto the kinds it covered.
local MAP = { mapMailbox = true, mapInnkeeper = true, mapFlightMaster = true, mapRepair = true, mapFood = true, mapGoods = false,
  mapClassTrainer = true, mapProfessionTrainer = false, mapBanker = false, mapAuctioneer = false, mapStableMaster = false,
  mapSpiritHealer = true, mapBattlemaster = false, mapServicesWorld = true, mapServicesMinimap = true }
-- Phase 27's switch for sharing learned spots with the group and guild, on by default (PLAN Phase 27).
local PHASE27 = { shareSpots = true }
-- Abandoning the quests the triage finds not worth finishing, one click and one confirm, on by default.
local TRIAGE = { questAbandon = true }
-- Phase 26b and 26c: chat notices off by default, the game's chat log on.
local DISPLAY26 = { chatNotices = false, chatLog = true }
-- Phase 22's survival alerts and danger pins, in the Combat group; only the earlier warning starts off.
local PHASE22 = { survivalLowHealth = true, survivalEarlyWarning = false, survivalDrowning = true, dangerPins = true,
  dangerWarning = true, dangerWarningSound = false, dangerPackWarning = true }
-- Phase 25's guide and travel helpers, in the Route group, each on by default (PLAN Phase 25, T16: every display a switch).
local PHASE25 = { deathArrow = true, routePins = true, flightTimers = true, levelingTracker = true }
-- The step frame's lock and combat hiding, in the Route group, off by default.
local STEP_FRAME = { stepFrameLocked = false, stepFrameCombatHide = false, routeTurnIns = true, routeFlightPaths = true }
-- The automatic gear check, in the Gear group, on by default.
local GEAR = { gearAutoCheck = true }
-- The route's training stops, in the Training and Talents group, on by default.
local ROUTE_TRAINING = { trainingStops = true, spellbookTraining = true }
-- Spending talent points and class quests, three-way choices in the Training and Talents group: One click and On the
-- way by default.
local CHOICES = { talentSpend = "click", classQuests = "way" }
local function switches()
  local out = {}
  for _, o in ipairs(S:Options()) do if o.kind == nil then out[#out + 1] = o end end
  return out
end
local MENU = { Questing = true, Route = true, Gear = true, ["Training and Talents"] = true, Gathering = true, ["Map: towns and services"] = true, Combat = true,
  Automation = true, Display = true }

describe("Each slice's Options.lua", function()
  it("declares every switch that existed before the port, on by default, plus junk selling and leveling weights, off by default, and the trainer ignore list", function()
    for _, key in ipairs(SWITCHES) do
      expect(S:Option(key) ~= nil and key).to_equal(key)
      expect(S:Get(key)).to_equal(true)
    end
    expect(S:Get("sellJunk")).to_equal(false)
    expect(S:Get("gearLevelingWeights")).to_equal(false)
    for key, default in pairs(PHASE18) do expect({ key, S:Get(key) }).to_equal({ key, default }) end
    for key, default in pairs(PHASE21) do expect({ key, S:Get(key), S:Option(key).group }).to_equal({ key, default, "Automation" }) end
    for key, default in pairs(PHASE26) do expect({ key, S:Get(key), S:Option(key).group }).to_equal({ key, default, "Questing" }) end
    local added = 0
    for _ in pairs(PHASE18) do added = added + 1 end
    for _ in pairs(PHASE21) do added = added + 1 end
    for _ in pairs(PHASE26) do added = added + 1 end
    for key, default in pairs(MAP) do
      expect({ key, S:Get(key), S:Option(key).group }).to_equal({ key, default, "Map: towns and services" })
      added = added + 1
    end
    for key, default in pairs(PHASE27) do
      expect({ key, S:Get(key), S:Option(key).group }).to_equal({ key, default, "Questing" })
      added = added + 1
    end
    for key, default in pairs(TRIAGE) do
      expect({ key, S:Get(key), S:Option(key).group }).to_equal({ key, default, "Questing" })
      added = added + 1
    end
    for key, default in pairs(DISPLAY26) do
      expect({ key, S:Get(key), S:Option(key).group }).to_equal({ key, default, "Display" })
      added = added + 1
    end
    for key, default in pairs(PHASE22) do
      expect({ key, S:Get(key), S:Option(key).group }).to_equal({ key, default, "Combat" })
      added = added + 1
    end
    for key, default in pairs(PHASE25) do
      expect({ key, S:Get(key), S:Option(key).group }).to_equal({ key, default, "Route" })
      added = added + 1
    end
    for key, default in pairs(STEP_FRAME) do
      expect({ key, S:Get(key), S:Option(key).group }).to_equal({ key, default, "Route" })
      added = added + 1
    end
    for key, default in pairs(GEAR) do
      expect({ key, S:Get(key), S:Option(key).group }).to_equal({ key, default, "Gear" })
      added = added + 1
    end
    for key, default in pairs(ROUTE_TRAINING) do
      expect({ key, S:Get(key), S:Option(key).group }).to_equal({ key, default, "Training and Talents" })
      added = added + 1
    end
    expect(#switches()).to_equal(#SWITCHES + 2 + added)
    for key, default in pairs(CHOICES) do
      expect({ key, S:Get(key), S:Option(key).group, S:Option(key).kind }).to_equal({ key, default, "Training and Talents", "choice" })
      added = added + 1
    end
    expect(S:Option("training.ignored").kind).to_equal("set")
    expect(S:Get("training.ignored")).to_equal({})
    expect(S:Option("gathering.ignored").kind).to_equal("set")
    expect(S:Get("gathering.ignored")).to_equal({})
    expect(#S:Options()).to_equal(#SWITCHES + 4 + added)
  end)

  it("lets the fast goal skip chests, fishing and every detour quest, as Questie hides grey and repeatable quests", function()
    expect(S:Option("gatherContainer").recommended).to_equal({ fast = false, safe = true, complete = true })
    expect(S:Option("gatherFishing").recommended).to_equal({ fast = false, safe = false, complete = true })
    expect(S:Option("questTrivial").recommended).to_equal({ fast = false, safe = false, complete = true })
    expect(S:Option("questGroup").recommended).to_equal({ fast = false, safe = false, complete = true })
  end)

  it("gives each option a menu group, a label, a one-line description and a recommended value per goal", function()
    for _, o in ipairs(S:Options()) do
      expect(MENU[o.group] and o.key).to_equal(o.key)
      expect(#o.label > 0 and string.find(o.description, "\n") == nil and #o.description > 0 and o.key).to_equal(o.key)
      local kind = o.kind == "set" and "table" or o.kind == "choice" and "string" or "boolean"
      for _, goal in ipairs({ "fast", "safe", "complete" }) do expect(type(o.recommended[goal])).to_equal(kind) end
    end
  end)

  it("warns earlier for the safe goal only", function()
    expect(S:Option("survivalEarlyWarning").recommended).to_equal({ fast = false, safe = true, complete = false })
  end)

  it("puts the route on screen only for goals that follow the route", function()
    expect(S:Option("routeLine").recommended).to_equal({ fast = true, safe = true, complete = false })
    expect(S:Option("routeArrow").recommended).to_equal({ fast = true, safe = true, complete = false })
  end)
end)

describe("Features through the Memory adapter", function()
  it("switches every slice's option off and on, and Reset everything for the account and the character brings each back to its default", function()
    for _, o in ipairs(switches()) do
      F:Set(o.key, not o.default)
      expect(F:IsOn(o.key)).to_equal(not o.default)
    end
    S:Set("training.ignored", { Moonfire = true })
    S:Reset("all")
    S:Reset("all", "character")
    for _, o in ipairs(switches()) do expect(F:IsOn(o.key)).to_equal(o.default) end
    expect(S:Get("training.ignored")).to_equal({})
  end)

  it("tells a slice's listener when its switch changes, and every listener when the character's choice changes", function()
    local told = {}
    F:OnChange("questPins", function() told[#told + 1] = "questPins" end)
    F:OnChange("comboHint", function() told[#told + 1] = "comboHint" end)
    F:Set("questPins", false)
    expect(told).to_equal({ "questPins" })
    F:Changed()
    expect(told).to_equal({ "questPins", "questPins", "comboHint" })
  end)

  it("saves combat setup, the combo hint, the talent plan and the trainer ignore list for this character, and every other option for the account", function()
    local perCharacter = { combatSetup = true, comboHint = true, talentPlan = true }
    for _, o in ipairs(switches()) do
      F:Set(o.key, not o.default)
      local target = perCharacter[o.key] and "character" or "account"
      local other = perCharacter[o.key] and "account" or "character"
      expect(S.adapter:Read(o.key, target) == (not o.default) and o.key).to_equal(o.key)
      expect(S.adapter:Read(o.key, other) == nil and o.key).to_equal(o.key)
    end
    S:Set("training.ignored", { Moonfire = true })
    expect(S.adapter:Read("training.ignored", "character")).to_equal({ Moonfire = true })
    expect(S.adapter:Read("training.ignored", "account")).to_equal(nil)
    S:Reset("all")
    S:Reset("all", "character")
  end)

  it("refuses a switch no slice declares", function()
    expect(pcall(function() F:Set("noSuchSwitch", true) end)).to_equal(false)
  end)
end)

-- Class quests was a switch ("Class quests first") until it became a three-way choice: a value saved then reads as
-- the choice it meant, in either layer, until the player picks one.
describe("The class quests choice", function()
  it("offers Right away, On the way and Off, On the way by default", function()
    expect(S:Option("classQuests").choices()).to_equal({ { value = "now", label = "Right away" }, { value = "way", label = "On the way" },
      { value = "off", label = "Off" } })
    expect(S:Get("classQuests")).to_equal("way")
  end)

  -- { saved for the account, saved for the character, what the character sees, what the account's menu shows }
  local cases = {
    { true, nil, "way", "way" },
    { false, nil, "off", "off" },
    { true, false, "off", "way" },
    { false, true, "way", "off" },
    { "now", nil, "now", "now" },
    { true, "now", "now", "way" },
    { "off", true, "way", "off" },
  }
  for _, c in ipairs(cases) do
    it(string.format("reads a saved %s (account) and %s (character) as %s", tostring(c[1]), tostring(c[2]), c[3]), function()
      S.adapter:Write("classQuests", c[1], "account")
      S.adapter:Write("classQuests", c[2], "character")
      expect({ S:Get("classQuests"), S:Value("classQuests", "account"), S:Value("classQuests", "character") }).to_equal({ c[3], c[4], c[3] })
      S:Reset("classQuests")
      S:Reset("classQuests", "character")
      expect(S:Get("classQuests")).to_equal("way")
    end)
  end

  it("moves a pre-port character's switch in as the choice it meant", function()
    local adapter = ns.SettingsAdapters.Memory.New()
    S:Use(adapter)
    expect(S:Migrate({ features = { classQuests = false } }) >= 1).to_equal(true)
    expect({ S:Get("classQuests"), adapter:Read("classQuests", "account") }).to_equal({ "off", "off" })
    expect(S:Migrate({ features = { classQuests = true } }) >= 1).to_equal(true)
    expect({ S:Get("classQuests"), adapter:Read("classQuests", "character") }).to_equal({ "way", "way" })
    S:Use(ns.SettingsAdapters.Memory.New(), S.CombatDeferred, S.Journaled)
  end)
end)
