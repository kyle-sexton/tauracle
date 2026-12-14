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
-- loads: addon/Tauracle/Features/Gear/LootRoll.lua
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
ns.Notices = { Say = function(_, text) api.Print(text) end }
TauracleJournal = nil
ns.Journal:Init()

local verified = { sourceId = "Pawn", trust = "verified" }

describe("Gear tooltip line", function()
  it("shows the gain as +N% vs the item it replaces, and the scale", function()
    local text = ns.GearTooltip.Line({ usable = true, score = 11.5, equippedScore = 4, percent = 1.875, versus = "Chest",
      isUpgrade = true, scale = "Feral (Damage)", provenance = verified })
    expect(text).to_equal("Tauracle: upgrade +187.5% vs Chest (Feral (Damage))")
    expect((ns.GearTooltip.Line({ usable = true, score = 100.6, percent = 0.006, versus = "Neck", isUpgrade = true, scale = "X", provenance = verified })))
      .to_equal("Tauracle: upgrade +0.6% vs Neck (X)")
  end)

  it("names the level an item becomes an upgrade at, and not in the colour of an upgrade now", function()
    local v = { usable = true, score = 6, percent = 0.5, versus = "Chest", isUpgrade = false, fromLevel = 35, scale = "X", provenance = verified }
    local text, color = ns.GearTooltip.Line(v)
    expect(text).to_equal("Tauracle: upgrade from level 35 +50.0% vs Chest (X)")
    v.isUpgrade, v.fromLevel = true, nil
    local _, now = ns.GearTooltip.Line(v)
    expect(color == now).to_equal(false)
    expect((ns.GearTooltip.Line({ usable = true, score = 6, emptySlot = true, isUpgrade = false, fromLevel = 35, scale = "X", provenance = verified })))
      .to_equal("Tauracle: upgrade from level 35, fills an empty slot (X)")
  end)

  it("names an empty slot, an equipped item, a trinket and an item still loading instead of a gain", function()
    local base = { usable = true, score = 5, scale = "X", provenance = verified }
    local function line(extra)
      local v = {}
      for k, x in pairs(base) do v[k] = x end
      for k, x in pairs(extra) do v[k] = x end
      return (ns.GearTooltip.Line(v))
    end
    expect(line({ isUpgrade = true, emptySlot = true })).to_equal("Tauracle: upgrade, fills an empty slot (X)")
    expect(line({ isUpgrade = false, equipped = true })).to_equal("Tauracle: equipped (X)")
    expect(line({ isUpgrade = false, trinket = true })).to_equal("Tauracle: trinkets get no verdict (X)")
    expect((ns.GearTooltip.Line({ pending = true, usable = true }))).to_equal("Tauracle: reading item data, hover again")
  end)

  it("colours the tooltip border green on an upgrade and back to white otherwise, and journals each item once", function()
    local border
    api.TooltipBorder = function(_, r, g, b) border = { r, g, b } end
    api.ItemStats = function() return { ITEM_MOD_AGILITY_SHORT = 4 } end
    local tip = { AddLine = function() end }
    local verdict = { itemId = 8, usable = true, score = 2, isUpgrade = true, percent = 1, versus = "Old", scale = "X", provenance = verified }
    ns.Facade.Gear = { EvaluateItem = function() return verdict end }
    local before = #TauracleJournal.entries
    ns.GearTooltip.Handle(tip, "[Boots]")
    expect(border).to_equal({ 0, 1, 0 })
    expect(TauracleJournal.entries[before + 1].kind).to_equal("item-stats")
    expect(TauracleJournal.entries[before + 1].data.stats).to_equal({ ITEM_MOD_AGILITY_SHORT = 4 })
    expect(TauracleJournal.entries[before + 2].kind).to_equal("item-verdict")
    expect(TauracleJournal.entries[before + 2].data.percent).to_equal(1)
    ns.GearTooltip.Handle(tip, "[Boots]")
    expect(#TauracleJournal.entries).to_equal(before + 2)
    verdict.isUpgrade = false
    ns.GearTooltip.Handle(tip, "[Boots]")
    expect(border).to_equal({ 1, 1, 1 })
  end)

  it("journals an item again once its verdict changes: not wearable yet, then an upgrade now", function()
    api.ItemStats = function() return { ITEM_MOD_AGILITY_SHORT = 4 } end
    local tip = { AddLine = function() end }
    local verdict = { itemId = 12, usable = true, score = 6, isUpgrade = false, fromLevel = 35, scale = "X", provenance = verified }
    ns.Facade.Gear = { EvaluateItem = function() return verdict end }
    local function verdicts()
      local out = {}
      for _, e in ipairs(TauracleJournal.entries) do
        if e.kind == "item-verdict" and e.subject == "item:12" then out[#out + 1] = e.data.isUpgrade and "now" or tostring(e.data.fromLevel) end
      end
      return out
    end
    ns.GearTooltip.Handle(tip, "item:12::::::")
    ns.GearTooltip.Handle(tip, "item:12::::::")
    expect(verdicts()).to_equal({ "35" })
    verdict.isUpgrade, verdict.fromLevel = true, nil
    ns.GearTooltip.Handle(tip, "item:12::::::")
    expect(verdicts()).to_equal({ "35", "now" })
  end)

  it("journals the stats of each random suffix, which Forever's links carry as a bonus id", function()
    api.ItemStats = function() return { ITEM_MOD_AGILITY_SHORT = 4 } end
    ns.Facade.Gear = { EvaluateItem = function() return { itemId = 15336, usable = true, score = 6, isUpgrade = false, scale = "X", provenance = verified } end }
    local before = #TauracleJournal.entries
    for _, bonus in ipairs({ "12722", "12728", "12722" }) do
      ns.GearTooltip.Handle({ AddLine = function() end }, "item:15336::::::::28:1484::1:1:" .. bonus .. ":1:28:5237:::::")
    end
    local stats = 0
    for i = before + 1, #TauracleJournal.entries do if TauracleJournal.entries[i].kind == "item-stats" then stats = stats + 1 end end
    expect(stats).to_equal(2)
  end)

  it("journals nothing for an item whose data has not loaded, so its first loaded hover is the one recorded", function()
    ns.Facade.Gear = { EvaluateItem = function() return { itemId = 9, pending = true, usable = true, isUpgrade = false } end }
    local before = #TauracleJournal.entries
    ns.GearTooltip.Handle({ AddLine = function() end }, "[Belt]")
    expect(#TauracleJournal.entries).to_equal(before)
  end)

  it("says when an item is not for the class or spec", function()
    expect((ns.GearTooltip.Line({ usable = false }))).to_equal("Tauracle: not for your class or spec")
  end)

  it("says why an item was not compared instead of calling it no upgrade", function()
    local function line(v)
      v.usable, v.scale, v.provenance = true, "X", verified
      return (ns.GearTooltip.Line(v))
    end
    expect(line({ wrongHand = true, equipLoc = "INVTYPE_WEAPON", score = 227.81, equippedScore = 114.27, versus = "Staff" }))
      .to_equal("Tauracle: one-hand scores 227.8, your two-hand weapon 114.3; not compared (X)")
    expect(line({ wrongHand = true, equipLoc = "INVTYPE_2HWEAPON", score = 120, equippedScore = 22, versus = "Mace" }))
      .to_equal("Tauracle: two-hand scores 120.0, what you hold 22.0; not compared (X)")
    expect(line({ wrongHand = true, equipLoc = "INVTYPE_HOLDABLE", score = 8, equippedScore = 22, versus = "Staff" }))
      .to_equal("Tauracle: off-hand scores 8.0, your two-hand weapon 22.0; not compared (X)")
    expect(line({ wrongArmor = true, armorFrom = 40, score = 10 })).to_equal("Tauracle: armor for your class from level 40")
    expect(line({ trinket = true, relic = true, score = 0 })).to_equal("Tauracle: relics get no verdict (X)")
    expect(line({ trinket = true, emptySlot = true, score = 0 })).to_equal("Tauracle: trinkets get no verdict, but a slot for it is empty (X)")
    expect(line({ needs = "Auto Shot needs a bow, gun or crossbow", score = 9 })).to_equal("Tauracle: not an upgrade: Auto Shot needs a bow, gun or crossbow")
    expect(line({ offHand = true, isUpgrade = true, percent = 0.5, versus = "Dirk", score = 9 })).to_equal("Tauracle: upgrade +50.0% vs Dirk in the off hand (X)")
    expect(line({ train = "Dual Wield", notYet = true, score = 9 })).to_equal("Tauracle: train Dual Wield to use this (X)")
    expect(line({ train = "Dual Wield", notYet = true, effect = true, score = 9 })).to_equal("Tauracle: train Dual Wield to use this (X); its effect is not counted")
    expect(line({ needs = "it requires Engineering (150)", notYet = true, score = 9 })).to_equal("Tauracle: not an upgrade: it requires Engineering (150)")
    expect(line({ trinket = true, effect = true, standing = "Warsong Outriders - Honored", score = 0 }))
      .to_equal("Tauracle: trinkets get no verdict (X); requires Warsong Outriders - Honored")
  end)

  it("says what the score left out on either side", function()
    local function line(v)
      v.usable, v.scale, v.provenance = true, "X", verified
      return (ns.GearTooltip.Line(v))
    end
    expect(line({ score = 1, effect = true })).to_equal("Tauracle: not an upgrade (X); its effect is not counted")
    expect(line({ score = 1, random = true })).to_equal("Tauracle: not an upgrade (X); its random stats are not counted")
    expect(line({ score = 9, isUpgrade = true, percent = 0.5, versus = "Chest", wornEffect = true }))
      .to_equal("Tauracle: upgrade +50.0% vs Chest (X); the effect of Chest is not counted")
    expect(line({ score = 9, isUpgrade = true, emptySlot = true, standing = "Warsong Outriders - Honored" }))
      .to_equal("Tauracle: upgrade, fills an empty slot (X); requires Warsong Outriders - Honored")
    expect(line({ score = 1, dps = 31, wornDps = 15.2 })).to_equal("Tauracle: not an upgrade (X); wand damage is not counted: 31.0 a second, yours 15.2")
    expect(line({ score = 9, isUpgrade = true, percent = 0.5, versus = "Mace", train = "Polearms" }))
      .to_equal("Tauracle: upgrade +50.0% vs Mace (X); train Polearms first")
  end)

  it("says what either score left out of two it does not compare", function()
    local function line(v)
      v.usable, v.scale, v.provenance, v.wrongHand = true, "X", verified, true
      return (ns.GearTooltip.Line(v))
    end
    expect(line({ equipLoc = "INVTYPE_HOLDABLE", score = 0.7, equippedScore = 114.2, versus = "Staff", effect = true }))
      .to_equal("Tauracle: off-hand scores 0.7, your two-hand weapon 114.2; not compared (X); its effect is not counted")
    expect(line({ equipLoc = "INVTYPE_WEAPON", score = 50, equippedScore = 114.2, versus = "Staff", random = true, train = "Daggers" }))
      .to_equal("Tauracle: one-hand scores 50.0, your two-hand weapon 114.2; not compared (X); its random stats are not counted; train Daggers first")
    expect(line({ equipLoc = "INVTYPE_2HWEAPON", score = 120, equippedScore = 22, versus = "Mace", wornEffect = true }))
      .to_equal("Tauracle: two-hand scores 120.0, what you hold 22.0; not compared (X); the effect of what you hold is not counted")
  end)

  it("marks a verdict from an untrusted source", function()
    local text = ns.GearTooltip.Line({ usable = true, score = 1, equippedScore = 2, isUpgrade = false, scale = "X", provenance = { trust = "unverified" } })
    expect(text).to_equal("Tauracle: not an upgrade (X) (unverified)")
  end)
end)

describe("Reward highlight", function()
  local shown, hidden
  local function buttons()
    shown, hidden = {}, {}
    local made = {}
    api.RewardButton = function(i)
      made[i] = made[i] or { CreateTexture = function()
        local texture
        return { SetTexture = function(_, t) texture = t end, SetBlendMode = function() end, SetAllPoints = function() end,
          SetSize = function() end, SetPoint = function() end,
          Show = function() shown[#shown + 1] = i .. ":" .. texture end, Hide = function() hidden[#hidden + 1] = i .. ":" .. texture end }
      end }
      return made[i]
    end
  end
  api.QuestChoiceLinks = function() return { "[Mail]", "[Leather]", "[Charm]" } end
  api.QuestChoices = function() return 3 end
  local unloaded = {}
  api.ItemLoaded = function(link) return not unloaded[link] end
  api.QuestId = function() return 77 end

  it("marks every upgrade and says which reward to take, without selecting it", function()
    buttons()
    ns.Facade.Gear = { AdviseRewards = function() return { upgrades = { { index = 1 }, { index = 2 } }, best = 2, trinkets = {} } end }
    ns.Rewards:OnQuestComplete()
    expect(shown).to_equal({ "1:Interface\\Buttons\\CheckButtonHilight", "2:Interface\\Buttons\\CheckButtonHilight" })
    expect(printed[#printed]).to_equal("Tauracle: take reward 2, [Leather]")
  end)

  it("says from which level the reward it picks is an upgrade when that is not yet", function()
    buttons()
    ns.Facade.Gear = { AdviseRewards = function() return { upgrades = { { index = 2 } }, best = 2, bestFrom = 35, trinkets = {} } end }
    ns.Rewards:OnQuestComplete()
    expect(printed[#printed]).to_equal("Tauracle: take reward 2, [Leather], an upgrade from level 35")
  end)

  it("says which weapon skill to train before the reward it picks can be used", function()
    buttons()
    ns.Facade.Gear = { AdviseRewards = function()
      return { upgrades = { { index = 2 } }, best = 2, bestFrom = 35, bestTrain = "Polearms", trinkets = {}, unsettled = { 1 } }
    end }
    ns.Rewards:OnQuestComplete()
    expect(printed[#printed])
      .to_equal("Tauracle: take reward 2, [Leather], an upgrade from level 35; train Polearms first; the score does not settle 1 (hover to see why)")
  end)

  it("marks a reward that is an upgrade only from a later level apart from one to wear now, when offered and when completed", function()
    ns.Facade.Gear = { AdviseRewards = function()
      return { upgrades = { { index = 1 }, { index = 2, fromLevel = 35 } }, best = 1, trinkets = {} }
    end }
    for _, event in ipairs({ "QUEST_DETAIL", "QUEST_COMPLETE" }) do
      buttons()
      ns.Events:Dispatch(event)
      expect(shown[1]).to_equal("1:Interface\\Buttons\\CheckButtonHilight")
      expect(shown[2]).to_equal("2:Interface\\Icons\\INV_Misc_PocketWatch_01")
      expect(#shown).to_equal(2)
    end
  end)

  it("names the choices its pick was not weighed against", function()
    buttons()
    ns.Facade.Gear = { AdviseRewards = function() return { upgrades = { { index = 2 } }, best = 2, trinkets = {}, unsettled = { 1 } } end }
    ns.Rewards:OnQuestComplete()
    expect(printed[#printed]).to_equal("Tauracle: take reward 2, [Leather]; the score does not settle 1 (hover to see why)")
  end)

  it("puts a coin on the reward that sells for most when none is an upgrade", function()
    buttons()
    ns.Facade.Gear = { AdviseRewards = function() return { upgrades = {}, trinkets = {}, vendor = 1 } end }
    ns.Rewards:OnQuestComplete()
    expect(shown).to_equal({ "1:Interface\\MoneyFrame\\UI-GoldIcon" })
    expect(printed[#printed]).to_equal("Tauracle: no reward is an upgrade; reward 1, [Mail], sells for most")
  end)

  it("flags a trinket and names it among the choices the score does not settle, beside a pick or without one", function()
    buttons()
    ns.Facade.Gear = { AdviseRewards = function() return { upgrades = { { index = 2 } }, best = 2, trinkets = { 1 }, unsettled = { 3 } } end }
    ns.Rewards:OnQuestComplete()
    expect(shown).to_equal({ "2:Interface\\Buttons\\CheckButtonHilight", "1:Interface\\Icons\\INV_Jewelry_Talisman_07" })
    expect(printed[#printed]).to_equal("Tauracle: take reward 2, [Leather]; the score does not settle 1 and 3 (hover to see why)")
    buttons()
    ns.Facade.Gear = { AdviseRewards = function() return { upgrades = {}, trinkets = { 3 }, unsettled = {} } end }
    ns.Rewards:OnQuestComplete()
    expect(printed[#printed]).to_equal("Tauracle: no reward scores as an upgrade, but the score does not settle 3 (hover to see why)")
  end)

  it("claims no more than the score knows when a choice was not compared or has an effect", function()
    buttons()
    ns.Facade.Gear = { AdviseRewards = function() return { upgrades = {}, trinkets = {}, unsettled = { 2, 3 }, vendor = 1 } end }
    ns.Rewards:OnQuestComplete()
    expect(printed[#printed]).to_equal("Tauracle: no reward scores as an upgrade, but the score does not settle 2 and 3 (hover to see why); reward 1, [Mail], sells for most")
  end)

  it("marks the choices already when the quest is offered, and says nothing until it is completed", function()
    buttons()
    local said = #printed
    ns.Facade.Gear = { AdviseRewards = function() return { upgrades = { { index = 3 } }, best = 3, trinkets = {} } end }
    ns.Events:Dispatch("QUEST_DETAIL")
    expect(shown).to_equal({ "3:Interface\\Buttons\\CheckButtonHilight" })
    expect(#printed).to_equal(said)
  end)

  it("claims nothing while the game has not loaded a reward, and advises once when the last one arrives", function()
    buttons()
    local asked, said = 0, #printed
    ns.Facade.Gear = { AdviseRewards = function()
      asked = asked + 1
      return { upgrades = { { index = 3 } }, best = 3, trinkets = {} }
    end }
    unloaded = { ["[Leather]"] = true, ["[Charm]"] = true }
    ns.Events:Dispatch("QUEST_COMPLETE")
    unloaded = { ["[Charm]"] = true }
    ns.Events:Dispatch("GET_ITEM_INFO_RECEIVED", 2, true)
    expect({ asked, #shown, #printed - said }).to_equal({ 0, 0, 0 })
    unloaded = {}
    ns.Events:Dispatch("GET_ITEM_INFO_RECEIVED", 3, true)
    ns.Events:Dispatch("GET_ITEM_INFO_RECEIVED", 99, true)
    expect({ asked, #shown, #printed - said, printed[#printed] }).to_equal({ 1, 1, 1, "Tauracle: take reward 3, [Charm]" })
  end)

  it("waits for a reward the game cannot link yet, and stops waiting when the quest frame closes", function()
    buttons()
    local links, said = api.QuestChoiceLinks, #printed
    api.QuestChoiceLinks = function() return { "[Mail]" } end
    ns.Events:Dispatch("QUEST_COMPLETE")
    api.QuestChoiceLinks = links
    ns.Events:Dispatch("QUEST_ITEM_UPDATE")
    expect(#printed - said).to_equal(1)
    unloaded = { ["[Mail]"] = true }
    ns.Events:Dispatch("QUEST_COMPLETE")
    ns.Events:Dispatch("QUEST_FINISHED")
    unloaded = {}
    ns.Events:Dispatch("GET_ITEM_INFO_RECEIVED", 1, true)
    expect(#printed - said).to_equal(1)
    buttons()
    ns.Events:Dispatch("QUEST_DETAIL")
  end)

  it("takes its marks down when the quest frame closes, so the quest log never shows another quest's", function()
    hidden = {}
    ns.Events:Dispatch("QUEST_FINISHED")
    expect(hidden).to_equal({ "3:Interface\\Buttons\\CheckButtonHilight" })
  end)

  it("ticks the reward the route's guide picks beside Tauracle's own pick and names both, still selecting none", function()
    buttons()
    local picks = { [77] = 1 }
    ns.Facade.Route = { GuideReward = function(_, id) return picks[id] end }
    ns.Facade.Gear = { AdviseRewards = function() return { upgrades = { { index = 2 } }, best = 2, trinkets = {} } end }
    local said = #printed
    ns.Rewards:OnQuestComplete()
    expect(shown).to_equal({ "2:Interface\\Buttons\\CheckButtonHilight", "1:Interface\\RaidFrame\\ReadyCheck-Ready" })
    expect({ printed[said + 1], printed[said + 2] }).to_equal({ "Tauracle: the route's guide takes reward 1, [Mail]", "Tauracle: take reward 2, [Leather]" })
    buttons()
    picks[77] = 5
    ns.Rewards:OnQuestComplete()
    expect(shown).to_equal({ "2:Interface\\Buttons\\CheckButtonHilight" })
    ns.Facade.Route = nil
  end)
end)

describe("Loot roll overlay", function()
  it("shows the upgrade and its gain on the roll frame, and nothing for an item that is no upgrade", function()
    local text, visible
    local frame = { CreateFontString = function()
      return { SetPoint = function() end, SetText = function(_, t) text = t end, Show = function() visible = true end, Hide = function() visible = false end }
    end }
    api.LootRollFrame = function(id) return id == 4 and frame or nil end
    api.LootRollLink = function() return "[Sword]" end
    local verdict = { isUpgrade = true, percent = 0.25 }
    ns.Facade.Gear = { EvaluateItem = function() return verdict end }
    ns.LootRoll:Show(4)
    expect(text).to_equal("Upgrade +25.0%")
    expect(visible).to_equal(true)
    verdict = { isUpgrade = false, fromLevel = 35, percent = 0.25 }
    ns.LootRoll:Show(4)
    expect(text).to_equal("Upgrade from level 35 +25.0%")
    verdict = { isUpgrade = false }
    ns.LootRoll:Show(4)
    expect(visible).to_equal(false)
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
    local count = #TauracleJournal.entries
    ns.Events:Dispatch("PLAYER_LOGOUT")
    local snapshots = 0
    for i = count + 1, #TauracleJournal.entries do
      if TauracleJournal.entries[i].kind == "snapshot" then snapshots = snapshots + 1 end
    end
    expect(snapshots).to_equal(0)
  end)

  it("saves nothing on a logout that reads no worn gear, so the last real snapshot stays the latest", function()
    local worn = api.EquippedLink
    api.EquippedLink = function() return nil end
    local count = #TauracleJournal.entries
    ns.Events:Dispatch("PLAYER_LOGOUT")
    local snapshots = 0
    for i = count + 1, #TauracleJournal.entries do
      if TauracleJournal.entries[i].kind == "snapshot" then snapshots = snapshots + 1 end
    end
    expect(snapshots).to_equal(0)
    api.EquippedLink = worn
  end)
end)
