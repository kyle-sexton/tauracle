-- Adds the Gear verdict to every item tooltip (green border on an upgrade), and journals each item once a session:
-- its verdict (item-verdict), the raw stats the game reports for it (item-stats), and, while Pawn is loaded,
-- Pawn's own verdict beside Tauracle's (pawn-compare, Sources/Pawn/Live.lua). GearCheck writes the same entries
-- for every item in reach on /taur check gear.
local _, ns = ...

local api = ns.ClientApi

local GREEN, GREY, RED = { 0.2, 1, 0.2 }, { 0.6, 0.6, 0.6 }, { 1, 0.3, 0.3 }

local GearTooltip = { logged = {}, statsLogged = {} }

--- text, color for a verdict.
function GearTooltip.Line(v)
  if v.pending then return "Tauracle: reading item data, hover again", GREY end
  if not v.usable then return "Tauracle: you can't use this", RED end
  if not v.score then return "Tauracle: no scale in your plan yet", GREY end
  local mark = v.provenance and v.provenance.trust == "unverified" and " (unverified)" or ""
  local scale = v.scale or "?"
  if v.trinket then return string.format("Tauracle: trinkets get no verdict (%s)%s", scale, mark), GREY end
  if v.equipped then return string.format("Tauracle: equipped (%s)%s", scale, mark), GREY end
  if v.isUpgrade then
    if v.emptySlot then return string.format("Tauracle: upgrade, fills an empty slot (%s)%s", scale, mark), GREEN end
    if v.percent then
      return string.format("Tauracle: upgrade +%.1f%% vs %s (%s)%s", 100 * v.percent, v.versus or "?", scale, mark), GREEN
    end
    return string.format("Tauracle: upgrade vs %s (%s)%s", v.versus or "?", scale, mark), GREEN
  end
  return string.format("Tauracle: not an upgrade (%s)%s", scale, mark), GREY
end

-- stats: what the game's stat API reports; scored: what the Gear slice scores (ItemReader.Scored), nil until read.
local function writeStats(itemId, link)
  local stats = api.ItemStats(link)
  if not stats then return false end
  local reader = ns.ItemReader
  local item = reader and reader.Read(reader.Unenchanted(link))
  ns.Journal:Append("item-stats", "item:" .. itemId, { stats = stats, scored = item and reader.Scored(item) })
  return true
end

local function journalStats(v, link)
  if GearTooltip.statsLogged[v.itemId] then return end
  if writeStats(v.itemId, link) then GearTooltip.statsLogged[v.itemId] = true end
end

-- Reading Pawn's verdict can fill a tooltip inside this handler; that nested call adds nothing.
local busy = false

local function comparePawn(link, v)
  if not ns.PawnLive then return nil end
  busy = true
  local ok, data = pcall(ns.PawnLive.Compare, ns.PawnLive, link, v)
  busy = false
  if not ok then error(data, 0) end
  return data
end

function GearTooltip.Handle(tooltip, link)
  if busy or not ns.Features:IsOn("gearVerdicts") then return end
  busy = true
  local ok, err = pcall(GearTooltip.Annotate, tooltip, link)
  busy = false
  if not ok then error(err, 0) end
end

function GearTooltip.Annotate(tooltip, link)
  local v = ns.Facade.Gear:EvaluateItem(link)
  if not v then return end
  local text, color = GearTooltip.Line(v)
  tooltip:AddLine(" ")
  tooltip:AddLine((text:gsub("^Tauracle:", "|cff33ccffTauracle|r:")), color[1], color[2], color[3])
  if v.isUpgrade then api.TooltipBorder(tooltip, 0, 1, 0) else api.TooltipBorder(tooltip, 1, 1, 1) end
  if v.pending or GearTooltip.logged[v.itemId] then return end
  GearTooltip.logged[v.itemId] = true
  journalStats(v, link)
  ns.Journal:Append("item-verdict", "item:" .. v.itemId, {
    scale = v.scale, score = v.score, equippedScore = v.equippedScore, isUpgrade = v.isUpgrade, usable = v.usable,
    percent = v.percent, source = v.provenance and v.provenance.sourceId,
  })
  if ns.PawnLive then ns.PawnLive:Compare(link, v) end
end

ns.Events:On("PLAYER_LOGIN", function() api.OnItemTooltip(GearTooltip.Handle) end)
-- A new choice (spec) or switch: each item's next verdict is journalled again, on the scale now in use.
ns.Features:OnChange("gearVerdicts", function() GearTooltip.logged = {} end)
ns.Features:OnChange("gearLevelingWeights", function() GearTooltip.logged = {} end)

-- /taur check gear: for every item in reach without hovering it (worn, bags, the open merchant, the auction house's
-- browse page), the item-stats and pawn-compare entries a hover writes, a few items a frame, then one gear-check
-- entry with the counts. A run stays under MAX_ENTRIES so it never pushes most of the Journal out.
local BATCH, MAX_ENTRIES, TRIES, RETRY_SECONDS = 4, 200, 5, 0.5
local PER_ITEM = 2

local function gather()
  local seen, queue, counts = {}, {}, { equipped = 0, bags = 0, merchant = 0, auction = 0 }
  local function add(source, links)
    for _, link in ipairs(links or {}) do
      if not seen[link] then
        seen[link] = true
        queue[#queue + 1] = link
        counts[source] = counts[source] + 1
      end
    end
  end
  local worn = {}
  for slot = 1, 19 do worn[#worn + 1] = api.EquippedLink(slot) end
  add("equipped", worn)
  add("bags", api.BagLinks())
  add("merchant", api.MerchantLinks())
  add("auction", api.AuctionLinks())
  return queue, counts
end

local function checkOne(run, link)
  local v = ns.Facade.Gear:EvaluateItem(link)
  if not v then run.notGear = run.notGear + 1 return end
  if v.pending then
    api.ItemLoaded(link)
    run.waiting[#run.waiting + 1] = link
    return
  end
  -- One entry stays free for the summary.
  if run.entries + PER_ITEM > MAX_ENTRIES - 1 then run.capped = run.capped + 1 return end
  run.items = run.items + 1
  if v.isUpgrade then run.upgrades[#run.upgrades + 1] = { link = link, line = (GearTooltip.Line(v):gsub("^Tauracle: ", "")) } end
  if writeStats(v.itemId, link) then run.entries = run.entries + 1 end
  local data = comparePawn(link, v)
  if not data then return end
  run.entries = run.entries + 1
  if data.status ~= "compared" then return end
  run.compared = run.compared + 1
  if data.agree then
    run.agree = run.agree + 1
  else
    run.disagree = run.disagree + 1
    run.disagreements[#run.disagreements + 1] = { link = link, tauracle = data.tauracle, pawn = data.pawn }
  end
end

local GearCheck = {}

local function finish(run, counts)
  GearCheck.running = false
  ns.Journal:Append("gear-check", api.PlayerName() or "?", {
    equipped = counts.equipped, bags = counts.bags, merchant = counts.merchant, auction = counts.auction,
    items = run.items, compared = run.compared, agree = run.agree, disagree = run.disagree,
    unloaded = #run.waiting, notGear = run.notGear, capped = run.capped,
  })
  local text = string.format("Tauracle: checked %d items (Pawn agrees on %d, disagrees on %d); /reload to save",
    run.items, run.agree, run.disagree)
  if run.capped > 0 then text = text .. string.format("; %d more did not fit in the Journal", run.capped) end
  if #run.waiting > 0 then text = text .. string.format("; %d never loaded", #run.waiting) end
  GearCheck.last = { time = api.Now(), counts = counts, items = run.items, compared = run.compared, agree = run.agree,
    disagree = run.disagree, upgrades = run.upgrades, disagreements = run.disagreements, summary = text }
  ns.Notices:Say(text)
end

--- Checks every item in reach; GearCheck.last then holds the result the Gear tab shows: { time, counts, items,
--- compared, agree, disagree, upgrades = { { link, line } }, disagreements = { { link, tauracle, pawn } }, summary },
--- tauracle and pawn being whether each calls the item an upgrade.
function GearCheck:Start()
  if self.running then return ns.Notices:Say("Tauracle: a gear check is already running.") end
  local queue, counts = gather()
  self.running = true
  local run = { items = 0, entries = 0, compared = 0, agree = 0, disagree = 0, notGear = 0, capped = 0, waiting = {},
    upgrades = {}, disagreements = {} }
  local one = api.Protect("gear-check", checkOne)
  local done, tries = 0, 0
  local function tick()
    local last = math.min(done + BATCH, #queue)
    for k = done + 1, last do one(run, queue[k]) end
    done = last
    if done < #queue then return api.After(0, tick) end
    if #run.waiting > 0 and tries < TRIES then
      tries = tries + 1
      queue, run.waiting, done = run.waiting, {}, 0
      return api.After(RETRY_SECONDS, tick)
    end
    finish(run, counts)
  end
  api.After(0, tick)
end

ns.GearCheck = GearCheck
ns.GearTooltip = GearTooltip
ns.Boot:Step("Features\\Gear\\Tooltip.lua")
