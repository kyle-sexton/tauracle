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
-- loads: addon/Tauracle/Core/ClientApi/Pawn.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Gear/Options.lua
-- loads: addon/Tauracle/Sources/Pawn/Live.lua
-- loads: addon/Tauracle/Features/Gear/ItemReader.lua
-- loads: addon/Tauracle/Features/Gear/Tooltip.lua
-- loads: tests/lua/support/Globals.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
api.Now = function() return 1 end
api.InCombat = function() return false end
api.PlayerName = function() return "Turok" end
api.PlayerClass = function() return "DRUID" end
ns.Plan:Use({ scale = { class = 11, spec = 2, name = "Feral (Damage)" } })

local printed, frames = {}, {}
api.Print = function(text) printed[#printed + 1] = text end
ns.Notices = { Say = function(_, text) api.Print(text) end }
api.After = function(_, fn) frames[#frames + 1] = fn end
local function runFrames()
  local n = 0
  while #frames > 0 and n < 10000 do
    n = n + 1
    table.remove(frames, 1)()
  end
end

local pawn = { sourceId = "Pawn" }
local items, requested = {}, {}
local function item(link, verdict, answer, loadsAfter, stats, lines)
  items[link] = { verdict = verdict, answer = answer, loadsAfter = loadsAfter or 0, stats = stats, lines = lines }
end
api.ItemLoaded = function(link)
  requested[link] = (requested[link] or 0) + 1
  return requested[link] > items[link].loadsAfter
end
api.ItemInfo = function(link)
  local i = items[link]
  return i and { itemId = i.verdict.itemId, equipLoc = "INVTYPE_WEAPON", classId = 2, subclassId = 4 }
end
api.ItemTooltipLines = function(link) return items[link].lines or {} end
ns.Facade.Gear = {
  EvaluateItem = function(_, link)
    local i = items[link]
    if not i then return nil end
    if (requested[link] or 0) < i.loadsAfter then
      return { itemId = i.verdict.itemId, pending = true, usable = true, isUpgrade = false }
    end
    return i.verdict
  end,
}
api.ItemStats = function(link)
  local i = items[link]
  if not i then return nil end
  local out = {}
  for k, v in pairs(i.stats or { ITEM_MOD_STAMINA_SHORT = i.verdict.itemId }) do
    out[k] = v
  end
  return out
end
ns.TestGlobals.PawnGetItemData = function(link) return items[link] and { Link = link } end
ns.TestGlobals.PawnIsItemAnUpgrade = function(data)
  local a = items[data.Link].answer
  return a.upgrades, nil, a.best, nil
end
ns.TestGlobals.PawnGetSingleValueFromItem = function(data)
  local a = items[data.Link].answer
  return a.value, a.value
end

local BEST = { best = { ['"Classic":DRUID2'] = true }, value = 10 }
item("[Helm]", { itemId = 1, equipped = true, isUpgrade = false, score = 10, provenance = pawn }, BEST)
item("[Chest]", { itemId = 5, equipped = true, isUpgrade = false, score = 20, provenance = pawn }, BEST)
item(
  "[Boots]",
  { itemId = 8, usable = true, isUpgrade = true, score = 12, percent = 0.2, provenance = pawn },
  { upgrades = { { ScaleName = '"Classic":DRUID3', PercentUpgrade = 0.2 } }, value = 12 }
)

local equipped, bags = {}, {}
api.EquippedLink = function(slot) return equipped[slot] end
api.BagLinks = function() return bags end
local merchantOpen, merchant = false, {}
ns.TestGlobals.MerchantFrame = { IsShown = function() return merchantOpen end }
ns.TestGlobals.GetMerchantNumItems = function() return #merchant end
ns.TestGlobals.GetMerchantItemLink = function(i) return merchant[i] end

local function run()
  TauracleJournal = nil
  ns.Journal:Init()
  ns.GearCheck:Start()
  runFrames()
  return TauracleJournal.entries
end
local function entries(list, kind, subject)
  local out = {}
  for _, e in ipairs(list) do
    if e.kind == kind and (not subject or e.subject == subject) then out[#out + 1] = e end
  end
  return out
end
local function summary(list) return entries(list, "gear-check")[1].data end

describe("/taur check gear", function()
  it("journals item-stats and pawn-compare for each equipped and bag item once, then a gear-check summary", function()
    equipped, bags = { [1] = "[Helm]", [5] = "[Chest]" }, { "[Boots]", "[Boots]", "[Potion]", "[Chest]" }
    local list = run()
    expect(#entries(list, "item-stats", "item:8")).to_equal(1)
    expect(entries(list, "item-stats", "item:8")[1].data.stats).to_equal({ ITEM_MOD_STAMINA_SHORT = 8 })
    expect(#entries(list, "item-stats", "item:5")).to_equal(1)
    expect(#entries(list, "pawn-compare", "item:5")).to_equal(1)
    local boots = entries(list, "pawn-compare", "item:8")[1].data
    expect({ boots.status, boots.tauracle, boots.pawn, boots.agree }).to_equal({ "compared", true, false, false })
    expect(#entries(list, "item-verdict")).to_equal(0)
    local s = summary(list)
    expect({
      s.equipped,
      s.bags,
      s.merchant,
      s.auction,
      s.unloaded,
      s.compared,
      s.agree,
      s.disagree,
      s.items,
      s.notGear,
      s.capped,
    }).to_equal({ 2, 2, 0, 0, 0, 3, 2, 1, 3, 1, 0 })
    expect(s.source).to_equal("manual")
    expect(list[#list].kind).to_equal("gear-check")
    expect(printed[#printed]).to_equal("Tauracle: checked 3 items (Pawn agrees on 2, disagrees on 1); /reload to save")
    local last = ns.GearCheck.last
    expect({ last.items, last.agree, last.disagree }).to_equal({ 3, 2, 1 })
    expect(last.disagreements).to_equal({ { link = "[Boots]", tauracle = true, pawn = false } })
  end)

  it("journals beside the stat API's stats the set Tauracle scores: tooltip Equip bonuses and weapon damage", function()
    item(
      "[Mace]",
      { itemId = 20, isUpgrade = false, score = 5, provenance = pawn },
      { value = 5 },
      0,
      { ITEM_MOD_STRENGTH_SHORT = 3 },
      { { left = "10 - 20 Damage", right = "Speed 2.00" }, { left = "Equip: +14 Attack Power." } }
    )
    equipped, bags = {}, { "[Mace]" }
    local data = entries(run(), "item-stats", "item:20")[1].data
    expect(data.stats).to_equal({ ITEM_MOD_STRENGTH_SHORT = 3 })
    expect(data.scored).to_equal({
      ITEM_MOD_STRENGTH_SHORT = 3,
      ITEM_MOD_ATTACK_POWER_SHORT = 14,
      MIN_DAMAGE = 10,
      MAX_DAMAGE = 20,
      SPEED = 2,
      DPS = 7.5,
    })
  end)

  it("reads the merchant's items only while the merchant window is open", function()
    item("[Ring]", { itemId = 11, isUpgrade = false, score = 3, provenance = pawn }, { value = 3 })
    equipped, bags, merchant = {}, {}, { "[Ring]" }
    merchantOpen = false
    local closed = run()
    expect(#entries(closed, "item-stats", "item:11")).to_equal(0)
    expect(summary(closed).merchant).to_equal(0)
    merchantOpen = true
    local open = run()
    expect(#entries(open, "item-stats", "item:11")).to_equal(1)
    expect(#entries(open, "pawn-compare", "item:11")).to_equal(1)
    expect(summary(open).merchant).to_equal(1)
    merchantOpen = false
  end)

  it(
    "asks the game to load an item it has no data for, journals it once loaded, and counts one that never loads",
    function()
      item("[Belt]", { itemId = 9, isUpgrade = false, score = 4, provenance = pawn }, { value = 4 }, 1)
      item("[Ghost]", { itemId = 13, isUpgrade = false, score = 1, provenance = pawn }, { value = 1 }, 1000)
      equipped, bags = {}, { "[Belt]", "[Ghost]" }
      local list = run()
      expect(#entries(list, "item-stats", "item:9")).to_equal(1)
      expect(entries(list, "pawn-compare", "item:9")[1].data.status).to_equal("compared")
      expect(#entries(list, "item-stats", "item:13")).to_equal(0)
      local s = summary(list)
      expect({ s.items, s.unloaded, s.compared }).to_equal({ 1, 1, 1 })
    end
  )

  it("stops at 200 Journal entries for one run and says how many items did not fit", function()
    bags = {}
    for i = 1, 150 do
      local link = "[G" .. i .. "]"
      item(link, { itemId = 1000 + i, isUpgrade = false, score = 1, provenance = pawn }, { value = 1 })
      bags[i] = link
    end
    equipped = {}
    local list = run()
    expect(#list).to_equal(199)
    local s = summary(list)
    expect({ s.items, s.capped, s.bags }).to_equal({ 99, 51, 150 })
    expect(printed[#printed]).to_equal(
      "Tauracle: checked 99 items (Pawn agrees on 99, disagrees on 0); /reload to save; "
        .. "51 more did not fit in the Journal"
    )
  end)
end)

describe("The auction house's browse page", function()
  local shown, cached = false, {}
  ns.TestGlobals.AuctionHouseFrame = { IsShown = function() return shown end }
  ns.TestGlobals.C_AuctionHouse = {
    GetBrowseResults = function()
      return {
        { itemKey = { itemID = 8, itemLevel = 20, itemSuffix = 0 } },
        { itemKey = { itemID = 40, itemLevel = 25, itemSuffix = 1179 } },
      }
    end,
  }
  ns.TestGlobals.C_Item = { GetItemInfo = function(id) return cached[id] and "Item" or nil, cached[id] end }

  it("reads the browse results' items as links only while the auction house is open", function()
    cached = { ["item:8"] = "[Boots]" }
    shown = false
    expect(api.AuctionLinks()).to_be_nil()
    shown = true
    expect(api.AuctionLinks()).to_equal({ "[Boots]", "item:40::::::1179" })
    equipped, bags = {}, {}
    expect(summary(run()).auction).to_equal(2)
    shown = false
  end)

  it("has no links on a client without the auction house API", function()
    local ah = C_AuctionHouse
    ns.TestGlobals.C_AuctionHouse, shown = nil, true
    expect(api.AuctionLinks()).to_be_nil()
    ns.TestGlobals.C_AuctionHouse, shown = ah, false
  end)

  it("runs the automatic check when new browse results arrive", function()
    ns.GearCheck.pending = nil
    ns.Events:Dispatch("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    expect(ns.GearCheck.pending.source).to_equal("auction")
    ns.GearCheck.pending, frames = nil, {}
  end)
end)

describe("Why an item was not compared", function()
  it("counts each reason Pawn's verdict was skipped, so the checked items add up", function()
    item("[Cloak]", { itemId = 30, isUpgrade = false, provenance = pawn }, { value = 2 })
    equipped, bags = { [1] = "[Helm]" }, { "[Cloak]", "[Potion]" }
    local s = summary(run())
    local last = ns.GearCheck.last
    expect({ last.items, last.compared, last.notGear }).to_equal({ 2, 1, 1 })
    expect(last.skipped).to_equal({ ["no-tauracle-score"] = 1 })
    expect(s.skipped).to_equal("no-tauracle-score:1")
  end)
end)

describe("Automatic gear check", function()
  local function fresh()
    TauracleJournal = nil
    ns.Journal:Init()
    ns.GearCheck.told, ns.GearCheck.pending, ns.GearTooltip.seen = {}, nil, {}
    printed, frames = {}, {}
  end
  local function trigger(source, links)
    ns.GearCheck:Trigger(source, links)
    runFrames()
    return TauracleJournal.entries
  end

  it("makes one run of a merchant's show, its update and the bag change they bring, named for the merchant", function()
    fresh()
    equipped, bags, merchant, merchantOpen = { [1] = "[Helm]" }, {}, { "[Ring]" }, true
    ns.GearCheck:Trigger("bags")
    ns.GearCheck:Trigger("merchant")
    ns.GearCheck:Trigger("merchant")
    expect(#frames).to_equal(1)
    runFrames()
    local runs = entries(TauracleJournal.entries, "gear-check")
    expect(#runs).to_equal(1)
    expect({ runs[1].data.source, runs[1].data.merchant }).to_equal({ "merchant", 1 })
    expect(ns.GearCheck.last.source).to_equal("merchant")
    merchantOpen = false
  end)

  it("notes an upgrade once, naming the item, where it is and the gain, and never a check that found none", function()
    fresh()
    equipped, bags = { [1] = "[Helm]" }, {}
    trigger("bags")
    expect(printed).to_equal({})
    bags = { "[Boots]" }
    trigger("bags")
    expect(printed[1]).to_equal("Tauracle: [Boots] in your bags: upgrade +20.0% vs ? (?)")
    expect(#printed).to_equal(1)
    trigger("bags")
    expect(#printed).to_equal(1)
  end)

  it("notes nothing at a merchant or the auction house for an item the character cannot wear yet", function()
    fresh()
    item(
      "[Plate]",
      { itemId = 35, usable = true, isUpgrade = false, fromLevel = 35, score = 20, percent = 0.2, provenance = pawn },
      { upgrades = { { ScaleName = '"Classic":DRUID2', PercentUpgrade = 0.2 } }, value = 20 }
    )
    equipped, bags, merchant, merchantOpen = {}, {}, { "[Plate]" }, true
    trigger("merchant")
    merchantOpen = false
    expect(ns.GearCheck.last.items).to_equal(1)
    expect(#ns.GearCheck.last.upgrades).to_equal(0)
    expect(printed).to_equal({})
  end)

  it("checks the loot it was opened for, and says where the upgrade is", function()
    fresh()
    equipped, bags = {}, {}
    local list = trigger("loot", { "[Boots]" })
    expect(summary(list).loot).to_equal(1)
    expect(printed[1]).to_equal("Tauracle: [Boots] in the loot: upgrade +20.0% vs ? (?)")
    expect(#printed).to_equal(1)
  end)

  it(
    "journals an item once for the character, across reloads, and no summary for a run that met nothing new",
    function()
      fresh()
      equipped, bags = { [1] = "[Helm]" }, { "[Chest]" }
      local first = trigger("bags")
      expect(#entries(first, "item-stats")).to_equal(2)
      expect(#entries(first, "pawn-compare")).to_equal(2)
      expect(#entries(first, "gear-check")).to_equal(1)
      local count = #TauracleJournal.entries
      trigger("bags")
      expect(#TauracleJournal.entries).to_equal(count)
      expect(ns.GearCheck.last.compared).to_equal(2)
      ns.Journal:Init()
      ns.GearCheck.told, ns.GearTooltip.seen = {}, {}
      trigger("bags")
      expect(#TauracleJournal.entries).to_equal(count)
    end
  )

  it("journals Pawn's verdict again once Pawn answers an item it was not ready for", function()
    fresh()
    item("[Gloves]", { itemId = 31, isUpgrade = false, score = 2, provenance = pawn }, { value = 2 })
    equipped, bags = {}, { "[Gloves]" }
    local ready, value = PawnIsItemAnUpgrade, PawnGetSingleValueFromItem
    ns.TestGlobals.PawnIsItemAnUpgrade = function() return nil end
    ns.TestGlobals.PawnGetSingleValueFromItem = function() return nil end
    trigger("bags")
    ns.TestGlobals.PawnIsItemAnUpgrade, ns.TestGlobals.PawnGetSingleValueFromItem = ready, value
    local list = trigger("bags")
    local compares = entries(list, "pawn-compare", "item:31")
    expect(#compares).to_equal(2)
    expect(compares[2].data.status).to_equal("compared")
    expect(#entries(list, "item-stats", "item:31")).to_equal(1)
  end)

  it("waits for combat to end, and does nothing while switched off", function()
    fresh()
    equipped, bags = { [1] = "[Helm]" }, {}
    local fighting = true
    api.InCombat = function() return fighting end
    trigger("bags")
    expect(#entries(TauracleJournal.entries, "gear-check")).to_equal(0)
    fighting = false
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    runFrames()
    expect(#entries(TauracleJournal.entries, "gear-check")).to_equal(1)
    api.InCombat = function() return false end
    fresh()
    ns.Settings:Set("gearAutoCheck", false)
    ns.GearCheck:Trigger("bags")
    expect(#frames).to_equal(0)
    ns.Settings:Set("gearAutoCheck", true)
  end)

  it("checks the loot opened while another check still waits for an item to load", function()
    fresh()
    item("[Slow]", { itemId = 36, isUpgrade = false, score = 1, provenance = pawn }, { value = 1 }, 4)
    equipped, bags = {}, { "[Slow]" }
    ns.GearCheck:Trigger("bags")
    table.remove(frames, 1)()
    table.remove(frames, 1)()
    trigger("loot", { "[Boots]" })
    expect(ns.GearCheck.last.source).to_equal("loot")
    expect(printed[1]).to_equal("Tauracle: [Boots] in the loot: upgrade +20.0% vs ? (?)")
  end)
end)
