-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Spellbook.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Automation.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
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
-- loads: addon/Tauracle/Features/Gear/Tooltip.lua
-- loads: addon/Tauracle/Features/Gear/Rewards.lua
-- loads: addon/Tauracle/Features/Training/Service.lua
-- loads: addon/Tauracle/Features/Talents/Service.lua
-- loads: addon/Tauracle/Features/Settings/Service.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
api.Now = function() return 1 end
local inCombat = false
api.InCombat = function() return inCombat end
local printed = {}
api.Print = function(text) printed[#printed + 1] = text end
ns.Notices = { Say = function(_, text) api.Print(text) end }
local F = ns.Features

TauracleJournal, TauracleCharacter = nil, nil
ns.Journal:Init()
local function entries() return #TauracleJournal.entries end

ns.Facade.Gear = {
  EvaluateItem = function()
    return { itemId = 7, usable = true, score = 3, equippedScore = 1, isUpgrade = true, scale = "Feral (Damage)" }
  end,
  AdviseRewards = function() return { upgrades = { { index = 1, itemId = 9 } }, trinkets = {}, best = 1 } end,
}
api.ItemStats = function() return {} end
api.TooltipBorder = function() end
local function tooltip()
  local lines = {}
  return { AddLine = function(_, text) lines[#lines + 1] = text end }, lines
end

describe("Feature switches", function()
  it("are on until switched off, each as its slice's option declares", function()
    for _, o in ipairs(ns.Settings:Options()) do
      if o.kind == nil then expect(F:IsOn(o.key)).to_equal(o.default) end
    end
    expect(F:IsOn("trainerNotice")).to_equal(true)
  end)

  it(
    "save a switch through the settings port, and a switch changed in combat applies and tells the slice when combat ends",
    function()
      local told = 0
      F:OnChange("trainerNotice", function() told = told + 1 end)
      inCombat = true
      F:Set("trainerNotice", false)
      expect(F:IsOn("trainerNotice")).to_equal(true)
      expect(told).to_equal(0)
      inCombat = false
      ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
      expect(F:IsOn("trainerNotice")).to_equal(false)
      expect(ns.Settings.adapter:Read("trainerNotice", "account")).to_equal(false)
      expect(TauracleCharacter).to_be_nil()
      expect(told).to_equal(1)
      F:Set("trainerNotice", true)
      expect(F:IsOn("trainerNotice")).to_equal(true)
    end
  )

  it("refuse a feature name they do not know", function() expect(pcall(F.Set, F, "nope", false)).to_equal(false) end)
end)

describe("A switch off", function()
  it("hides the tooltip line and stops its Journal entry", function()
    F:Set("gearVerdicts", false)
    local tip, lines = tooltip()
    local before = entries()
    ns.GearTooltip.Handle(tip, "[Item]")
    expect(#lines).to_equal(0)
    expect(entries()).to_equal(before)
    F:Set("gearVerdicts", true)
    ns.GearTooltip.Handle(tip, "[Item]")
    expect(#lines).to_equal(2)
    expect(TauracleJournal.entries[entries()].kind).to_equal("item-verdict")
  end)

  it("journals an item's verdict again on the scale a new choice brings, and not on a reload", function()
    local tip = tooltip()
    local before = entries()
    ns.GearTooltip.Handle(tip, "[Item]")
    expect(entries()).to_equal(before)
    ns.GearTooltip.seen = {}
    ns.Journal:Init()
    ns.GearTooltip.Handle(tip, "[Item]")
    expect(entries()).to_equal(before)
    local evaluate = ns.Facade.Gear.EvaluateItem
    ns.Facade.Gear.EvaluateItem = function()
      local v = evaluate()
      v.scale = "Feral (Tank)"
      return v
    end
    F:Changed()
    ns.GearTooltip.Handle(tip, "[Item]")
    expect(entries()).to_equal(before + 1)
    expect(TauracleJournal.entries[entries()].data.scale).to_equal("Feral (Tank)")
    ns.Facade.Gear.EvaluateItem = evaluate
  end)

  it("leaves quest rewards unmarked", function()
    local marked = false
    api.RewardButton = function()
      return {
        CreateTexture = function()
          return {
            SetTexture = function() end,
            SetBlendMode = function() end,
            SetAllPoints = function() end,
            Show = function() marked = true end,
            Hide = function() end,
          }
        end,
      }
    end
    api.QuestChoiceLinks = function() return { "[A]", "[B]" } end
    api.QuestChoices, api.ItemLoaded = function() return 2 end, function() return true end
    api.QuestId = function() return 1 end
    F:Set("rewardHighlight", false)
    printed = {}
    ns.Rewards:OnQuestComplete()
    expect(marked).to_equal(false)
    expect(#printed).to_equal(0)
  end)

  it("silences the trainer and talent notices", function()
    ns.Sources = {
      Ask = function(_, _, method)
        if method == "SpellsFor" then return { value = { { spellId = 5, level = 4 } } } end
      end,
    }
    api.PlayerClass = function() return "DRUID" end
    api.PlayerFaction = function() return "Horde" end
    api.PlayerLevel = function() return 4 end
    api.KnownSpell = function() return false end
    api.SpellInBook = function() return false end
    api.PlayerRaceId = function() return 6 end
    api.Money = function() return 0 end
    api.SpellName = function() return "Wrath" end
    api.UnspentTalentPoints = function() return 1 end
    api.TalentRanks = function() return {} end
    ns.Plan:Use({
      sourcePriority = {},
      talentBuild = { { level = 10, talent = "Ferocity", tree = "Feral Combat", rank = 1 } },
    })
    F:Set("trainerNotice", false)
    F:Set("talentPlan", false)
    printed = {}
    Tauracle.Training:Notify()
    Tauracle.Talents:Notify()
    expect(#printed).to_equal(0)
    F:Set("trainerNotice", true)
    Tauracle.Training:Notify()
    expect(#printed).to_equal(1)
  end)

  it("keeps the plan's game settings unapplied", function()
    local writes = 0
    api.GetCVar = function() return "0" end
    api.SetCVar = function() writes = writes + 1 end
    ns.Plan:Use({ sourcePriority = {}, cvars = { nameplateShowEnemies = "1" }, researchAsOf = "2026-11-19" })
    F:Set("gameSettings", false)
    Tauracle.Settings:ApplyPlan()
    expect(writes).to_equal(0)
    expect((TauracleCharacter or {}).settingsApplied).to_be_nil()
    F:Set("gameSettings", true)
    expect(writes).to_equal(1)
  end)
end)
