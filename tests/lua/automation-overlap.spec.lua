-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Automation.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Display/Options.lua
-- loads: addon/Tauracle/Features/Automation/Options.lua
-- loads: addon/Tauracle/Features/Automation/Service.lua

local ns = __addon_ns
local api = ns.ClientApi
local S = ns.Settings
S:Use(ns.SettingsAdapters.Memory.New(), S.CombatDeferred, S.Journaled)
api.Now = function() return 1 end
api.InCombat = function() return false end
api.QuestId = function() return 4641 end
api.TalkingNpcId = function() return nil, false end
-- Complete everything: every offered quest is accepted (Level fast scopes it to the route, automation-route.spec).
TauracleCharacter, TauracleJournal = { mode = "complete" }, nil
ns.Journal:Init()

-- The other addons' saved settings in the shape their files hold them (WTF/Account/<account>/SavedVariables):
-- EnhanceQoL.lua keeps EnhanceQoLDB.profileKeys[<player GUID>] = profile name and profiles[<name>].sellAllJunk;
-- DialogueUI.lua keeps DialogueUI_DB.AutoCompleteQuest and DialogueUI_DB.AutoSelectGossip.
local loaded = {}
C_AddOns = { IsAddOnLoaded = function(name) return loaded[name] == true end }
UnitGUID = function() return "Player-0000-00000001" end
local function enhanceQoL(sellAllJunk)
  EnhanceQoLDB = { profileKeys = { ["Player-0000-00000001"] = "Default" }, profileGlobal = "Default",
    profiles = { Default = { sellAllJunk = sellAllJunk } } }
end
local function dialogueUI(complete, gossip) DialogueUI_DB = { AutoCompleteQuest = complete, AutoSelectGossip = gossip } end

local did = {}
api.ModifierHeld = function() return false end
api.AcceptQuest = function() did[#did + 1] = "accept" end
api.QuestCompletable = function() return true end
api.CompleteQuest = function() did[#did + 1] = "complete" end
api.QuestChoices = function() return 0 end
api.TakeReward = function() did[#did + 1] = "reward" end
api.GossipQuests = function() return { { id = 4, complete = true } }, {} end
api.SelectGossipActiveQuest = function(id) did[#did + 1] = "gossip-turnin:" .. id end
api.SelectGossipAvailableQuest = function() end
api.GreetingQuests = function() return { { index = 1, complete = true } }, {} end
api.SelectActiveQuest = function(i) did[#did + 1] = "greeting-turnin:" .. i end
api.SelectAvailableQuest = function() end

local A = Tauracle.Automation
local function login() ns.Events:Dispatch("PLAYER_LOGIN") end
local function status(key)
  for _, g in ipairs(ns.OptionsView.Model(S).groups) do
    for _, o in ipairs(g.options) do if o.key == key then return o.status end end
  end
end
local function quests()
  did = {}
  for _, event in ipairs({ "QUEST_DETAIL", "QUEST_PROGRESS", "QUEST_COMPLETE", "GOSSIP_SHOW", "QUEST_GREETING" }) do
    ns.Events:Dispatch(event)
  end
  return did
end

describe("The other addons' settings", function()
  it("count only for an addon the game loaded", function()
    enhanceQoL(true)
    dialogueUI(true, true)
    expect(api.OtherAddonAutomation()).to_equal({})
  end)

  it("are read from EnhanceQoL's profile for this character and from DialogueUI's saved table", function()
    loaded = { EnhanceQoL = true, DialogueUI = true }
    enhanceQoL(true)
    dialogueUI(false, true)
    expect(api.OtherAddonAutomation()).to_equal({
      EnhanceQoL = { sellAllJunk = true }, DialogueUI = { AutoCompleteQuest = false, AutoSelectGossip = true } })
    EnhanceQoLDB.profileKeys = {}
    EnhanceQoLDB.profiles = { Default = { sellAllJunk = false } }
    expect(api.OtherAddonAutomation().EnhanceQoL).to_equal({ sellAllJunk = false })
  end)
end)

describe("Overlap with EnhanceQoL", function()
  it("keeps Tauracle's junk selling off while EnhanceQoL sells junk, even when the player switched it on, and says so", function()
    loaded = { EnhanceQoL = true }
    enhanceQoL(true)
    S:Set("sellJunk", true)
    login()
    expect(A:Allowed("sellJunk")).to_equal(false)
    expect(status("sellJunk")).to_equal("EnhanceQoL already sells junk")
    local entry = TauracleJournal.entries[#TauracleJournal.entries]
    expect(entry.kind).to_equal("overlap")
    expect(entry.data).to_equal({ sellJunk = "EnhanceQoL" })
  end)

  it("leaves junk selling to the player's switch when EnhanceQoL's own is off", function()
    enhanceQoL(false)
    login()
    expect(A:Allowed("sellJunk")).to_equal(true)
    expect(status("sellJunk")).to_be_nil()
    S:Set("sellJunk", false)
    expect(A:Allowed("sellJunk")).to_equal(false)
  end)
end)

describe("Overlap with DialogueUI", function()
  it("does every quest step while DialogueUI's auto complete and auto gossip are off", function()
    loaded = { DialogueUI = true }
    dialogueUI(false, false)
    login()
    expect(quests()).to_equal({ "accept", "complete", "reward", "gossip-turnin:4", "greeting-turnin:1" })
    expect(status("questAutomation")).to_be_nil()
  end)

  it("leaves hand-ins to DialogueUI's auto complete and still accepts, naming DialogueUI", function()
    dialogueUI(true, false)
    login()
    expect(quests()).to_equal({ "accept", "gossip-turnin:4", "greeting-turnin:1" })
    expect(status("questAutomation")).to_equal("DialogueUI already completes quests")
  end)

  it("leaves gossip and greeting picks to DialogueUI's auto gossip", function()
    dialogueUI(false, true)
    login()
    expect(quests()).to_equal({ "accept", "complete", "reward" })
    expect(status("questAutomation")).to_equal("DialogueUI already picks gossip")
  end)

  it("leaves lone gossip options to DialogueUI's auto gossip but still picks the options a route step names", function()
    dialogueUI(false, true)
    login()
    expect({ A:Allowed("skipGossip"), A:Allowed("gossipOption") }).to_equal({ false, true })
    expect(status("routeGossip")).to_equal("DialogueUI already picks lone gossip options")
    dialogueUI(false, false)
    login()
    expect({ A:Allowed("skipGossip"), A:Allowed("gossipOption") }).to_equal({ true, true })
    expect(status("routeGossip")).to_be_nil()
  end)
end)
