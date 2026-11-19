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
-- loads: addon/Tauracle/Features/Gear/Tooltip.lua
-- loads: addon/Tauracle/Features/Gear/Rewards.lua
-- loads: addon/Tauracle/Features/Gear/Snapshot.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
api.Now = function() return 1 end
api.InCombat = function() return false end
api.PlayerName = function() return "Turok" end
api.PlayerClass = function() return "DRUID" end
api.PlayerLevel = function() return 22 end
api.EquippedLink = function(slot) return slot == 5 and "[Chest]" or nil end
api.BagLinks = function() return { "[Boots]" } end
api.ItemName = function(link) return link end
local printed = {}
api.Print = function(text) printed[#printed + 1] = text end
TauracleJournal = nil
ns.Journal:Init()

local verified = { sourceId = "Pawn", trust = "verified" }

describe("Gear tooltip line", function()
  it("shows the gain and the scale for an upgrade", function()
    local text = ns.GearTooltip.Line({ usable = true, score = 12, equippedScore = 4.5, isUpgrade = true, scale = "Feral (Damage)", provenance = verified })
    expect(text).to_equal("Tauracle: upgrade +7.5 (Feral (Damage))")
  end)

  it("says when the class cannot use an item", function()
    expect((ns.GearTooltip.Line({ usable = false }))).to_equal("Tauracle: you can't use this")
  end)

  it("marks a verdict from an untrusted source", function()
    local text = ns.GearTooltip.Line({ usable = true, score = 1, equippedScore = 2, isUpgrade = false, scale = "X", provenance = { trust = "unverified" } })
    expect(text).to_equal("Tauracle: not an upgrade (X) (unverified)")
  end)
end)

describe("Reward highlight", function()
  it("highlights the pick and says which reward to take, without selecting it", function()
    local glowShown = false
    local button = { CreateTexture = function()
      return { SetTexture = function() end, SetBlendMode = function() end, SetAllPoints = function() end,
        Show = function() glowShown = true end, Hide = function() end }
    end }
    api.RewardButton = function(i) return i == 2 and button or nil end
    api.QuestChoiceLinks = function() return { "[Mail]", "[Leather]" } end
    api.QuestId = function() return 77 end
    ns.Facade.Gear = { ChooseReward = function(_, questId, links) return { index = 2, itemId = 9 } end }
    ns.Rewards:OnQuestComplete()
    expect(glowShown).to_equal(true)
    expect(printed[#printed]).to_equal("Tauracle: take reward 2, [Leather]")
  end)
end)

describe("Snapshot", function()
  it("saves equipped gear and bags on logout", function()
    ns.Events:Dispatch("PLAYER_LOGOUT")
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.kind).to_equal("snapshot")
    expect(last.data.equipped).to_equal({ ["5"] = "[Chest]" })
    expect(last.data.bags).to_equal({ "[Boots]" })
    expect(last.data.level).to_equal(22)
  end)
end)
