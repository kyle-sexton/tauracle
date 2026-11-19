-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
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
-- loads: addon/Tauracle/Features/Automation/Service.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi

local did, game
local function reset()
  did = {}
  game = { ctrl = false, completable = false, choices = 0, active = {}, available = {}, greetActive = {}, greetAvailable = {} }
end
reset()
api.Now = function() return 1 end
api.InCombat = function() return false end
api.ModifierHeld = function() return game.ctrl end
api.AcceptQuest = function() did[#did + 1] = "accept" end
api.QuestCompletable = function() return game.completable end
api.CompleteQuest = function() did[#did + 1] = "complete" end
api.QuestChoices = function() return game.choices end
api.TakeReward = function(choice) did[#did + 1] = "reward:" .. tostring(choice) end
api.GossipQuests = function() return game.active, game.available end
api.SelectGossipActiveQuest = function(id) did[#did + 1] = "gossip-turnin:" .. id end
api.SelectGossipAvailableQuest = function(id) did[#did + 1] = "gossip-accept:" .. id end
api.GreetingQuests = function() return game.greetActive, game.greetAvailable end
api.SelectActiveQuest = function(i) did[#did + 1] = "greeting-turnin:" .. i end
api.SelectAvailableQuest = function(i) did[#did + 1] = "greeting-accept:" .. i end

TauracleCharacter, TauracleJournal = {}, nil
ns.Journal:Init()
local E = ns.Events

describe("Quest automation", function()
  it("accepts an offered quest", function()
    reset()
    E:Dispatch("QUEST_DETAIL")
    expect(did).to_equal({ "accept" })
  end)

  it("hands in a completable quest and takes the reward when there is no choice", function()
    reset()
    game.completable = true
    E:Dispatch("QUEST_PROGRESS")
    game.choices = 0
    E:Dispatch("QUEST_COMPLETE")
    game.choices = 1
    E:Dispatch("QUEST_COMPLETE")
    expect(did).to_equal({ "complete", "reward:nil", "reward:1" })
  end)

  it("leaves a reward choice to the player, and an incomplete quest alone", function()
    reset()
    game.choices = 3
    E:Dispatch("QUEST_COMPLETE")
    E:Dispatch("QUEST_PROGRESS")
    expect(did).to_equal({})
  end)

  it("in gossip picks a finished quest first, then an available one, never a gossip option", function()
    reset()
    game.active = { { id = 10, complete = false }, { id = 11, complete = true } }
    game.available = { { id = 20 } }
    E:Dispatch("GOSSIP_SHOW")
    game.active = { { id = 10, complete = false } }
    E:Dispatch("GOSSIP_SHOW")
    game.available = {}
    E:Dispatch("GOSSIP_SHOW")
    expect(did).to_equal({ "gossip-turnin:11", "gossip-accept:20" })
  end)

  it("does the same on the old quest greeting", function()
    reset()
    game.greetActive = { { index = 1, complete = true } }
    game.greetAvailable = { { index = 2 } }
    E:Dispatch("QUEST_GREETING")
    game.greetActive = {}
    E:Dispatch("QUEST_GREETING")
    expect(did).to_equal({ "greeting-turnin:1", "greeting-accept:2" })
  end)

  it("does nothing while Ctrl is held or when switched off, and journals what it did", function()
    reset()
    game.ctrl = true
    E:Dispatch("QUEST_DETAIL")
    game.ctrl = false
    ns.Features:Set("questAutomation", false)
    E:Dispatch("QUEST_DETAIL")
    expect(did).to_equal({})
    ns.Features:Set("questAutomation", true)
    E:Dispatch("QUEST_DETAIL")
    expect(did).to_equal({ "accept" })
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.kind).to_equal("auto")
    expect(last.data.action).to_equal("accept")
  end)
end)
