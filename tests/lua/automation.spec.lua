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
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Automation/Service.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi

local did, game, later
local function reset()
  did, later = {}, {}
  game = { ctrl = false, completable = false, choices = 0, active = {}, available = {}, greetActive = {}, greetAvailable = {},
    questId = 0, npc = nil, secret = false, windows = false, junk = 0 }
  ns.Facade.Automation.latched = false
end
reset()
api.Now = function() return 1 end
api.InCombat = function() return false end
api.After = function(_, fn) later[#later + 1] = fn end
api.ModifierHeld = function() return game.ctrl end
api.QuestId = function() return game.questId end
api.TalkingNpcId = function() return game.npc, game.secret end
api.QuestWindowsOpen = function() return game.windows end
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
api.GossipOptions = function() return {} end
api.JunkCount = function() return game.junk end
api.SellJunk = function() did[#did + 1] = "sell" return true end

-- Questie's deny lists in the shape tools/vendor.mjs writes them (Vendor/Questie/Policy.lua autoDeny), and the
-- game's quest tags (84 is QuestieDB's ESCORT).
ns.QuestiePolicy = { autoDeny = { npcs = { [7802] = true }, accept = { [500] = true }, turnIn = { [889] = true } } }
local tags = { [600] = 84, [601] = 1 }
ns.Facade.Quests = { Tag = function(_, id) return tags[id] end }

TauracleCharacter, TauracleJournal = { mode = "complete" }, nil
ns.Journal:Init()
local E = ns.Events
local A = ns.Facade.Automation
local function lastAuto()
  local last = TauracleJournal.entries[#TauracleJournal.entries]
  return last.kind == "auto" and (last.data.action .. ":" .. last.subject) or nil
end

describe("Quest automation in Complete everything", function()
  it("accepts an offered quest and journals its id", function()
    reset()
    game.questId = 4641
    E:Dispatch("QUEST_DETAIL")
    expect(did).to_equal({ "accept" })
    expect(lastAuto()).to_equal("accept:4641")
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
    local errors = api.ErrorCount()
    game.ctrl = true
    E:Dispatch("QUEST_DETAIL")
    game.ctrl = false
    A.latched = false
    ns.Features:Set("questAutomation", false)
    E:Dispatch("QUEST_DETAIL")
    expect(did).to_equal({})
    ns.Features:Set("questAutomation", true)
    E:Dispatch("QUEST_DETAIL")
    expect(did).to_equal({ "accept" })
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.kind).to_equal("auto")
    expect(last.data.action).to_equal("accept")
    expect(api.ErrorCount()).to_equal(errors)
  end)
end)

describe("Escorts and Questie's deny lists", function()
  it("never accepts an escort or a quest on the accept deny list, and accepts a quest with another tag", function()
    reset()
    for _, id in ipairs({ 600, 500, 601 }) do
      game.questId = id
      E:Dispatch("QUEST_DETAIL")
    end
    expect(did).to_equal({ "accept" })
    expect(lastAuto()).to_equal("accept:601")
  end)

  it("leaves a quest on the turn-in deny list to the player, in the quest frame and in gossip", function()
    reset()
    game.completable, game.questId = true, 889
    E:Dispatch("QUEST_PROGRESS")
    E:Dispatch("QUEST_COMPLETE")
    game.active = { { id = 889, complete = true }, { id = 890, complete = true } }
    E:Dispatch("GOSSIP_SHOW")
    expect(did).to_equal({ "gossip-turnin:890" })
  end)

  it("does nothing for an NPC on the deny list or one whose GUID the game hides, and acts for any other", function()
    reset()
    game.questId = 4641
    game.npc = 7802
    E:Dispatch("QUEST_DETAIL")
    game.npc, game.secret = nil, true
    E:Dispatch("QUEST_DETAIL")
    expect(did).to_equal({})
    game.npc, game.secret = 3079, false
    E:Dispatch("QUEST_DETAIL")
    expect(did).to_equal({ "accept" })
  end)
end)

describe("The Ctrl latch", function()
  it("keeps quest automation off after a Ctrl skip until the quest and gossip windows have closed", function()
    reset()
    game.active = { { id = 11, complete = true } }
    game.ctrl = true
    E:Dispatch("GOSSIP_SHOW")
    game.ctrl = false
    game.questId = 4641
    E:Dispatch("QUEST_DETAIL")
    expect(did).to_equal({})
    game.windows = true
    E:Dispatch("QUEST_FINISHED")
    later[#later]()
    E:Dispatch("QUEST_DETAIL")
    expect(did).to_equal({})
    game.windows = false
    E:Dispatch("GOSSIP_CLOSED")
    later[#later]()
    E:Dispatch("QUEST_DETAIL")
    expect(did).to_equal({ "accept" })
  end)
end)

describe("Junk selling", function()
  it("sells grey items at a merchant when switched on, and journals how many", function()
    reset()
    ns.Features:Set("sellJunk", true)
    game.junk = 3
    E:Dispatch("MERCHANT_SHOW")
    expect(did).to_equal({ "sell" })
    expect(lastAuto()).to_equal("sell:3")
  end)

  it("does nothing with no junk, while Ctrl is held, or when switched off", function()
    reset()
    local errors = api.ErrorCount()
    ns.Features:Set("sellJunk", true)
    game.junk = 0
    E:Dispatch("MERCHANT_SHOW")
    game.junk, game.ctrl = 2, true
    E:Dispatch("MERCHANT_SHOW")
    game.ctrl = false
    ns.Features:Set("sellJunk", false)
    E:Dispatch("MERCHANT_SHOW")
    expect(did).to_equal({})
    ns.Features:Set("sellJunk", true)
    E:Dispatch("MERCHANT_SHOW")
    expect(did).to_equal({ "sell" })
    expect(api.ErrorCount()).to_equal(errors)
  end)
end)

describe("Quest automation in Level fast", function()
  it("accepts nothing when there is no route step to scope it, the quest frame and gossip alike", function()
    reset()
    TauracleCharacter.mode = "fast"
    game.questId = 4641
    E:Dispatch("QUEST_DETAIL")
    game.available = { { id = 20 } }
    game.greetAvailable = { { index = 1 } }
    E:Dispatch("GOSSIP_SHOW")
    E:Dispatch("QUEST_GREETING")
    expect(did).to_equal({})
    TauracleCharacter.mode = "complete"
    E:Dispatch("QUEST_DETAIL")
    expect(did).to_equal({ "accept" })
  end)
end)
