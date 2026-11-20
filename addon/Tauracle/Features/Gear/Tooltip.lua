-- Adds the Gear verdict to every item tooltip (green border on an upgrade), and journals each item once per
-- character (Journal:Logged, kept across sessions): the raw stats the game reports for it (item-stats), its verdict
-- on each scale and score (item-verdict), and, while Pawn is loaded, Pawn's own verdict beside Tauracle's on each
-- scale, score and outcome (pawn-compare, Sources/Pawn/Live.lua). GearCheck writes the same entries for every item
-- in reach on /taur check gear.
local _, ns = ...

local api = ns.ClientApi

local GREEN, GREY, RED = { 0.2, 1, 0.2 }, { 0.6, 0.6, 0.6 }, { 1, 0.3, 0.3 }

-- seen: the verdicts handled this session, so a tooltip shown again does no work.
local GearTooltip = { seen = {} }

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

-- An item as the logged keys name it: its id and random suffix (the link's seventh field), so neither the
-- instance, the enchant nor the player's level in the link make it new.
local function ident(link, itemId)
  return itemId .. ":" .. (string.match(link, "item:%-?%d+:%-?%d*:%-?%d*:%-?%d*:%-?%d*:%-?%d*:(%-?%d*)") or "")
end

local function statsKey(link, v) return "item-stats|" .. ident(link, v.itemId) end

local function scored(v) return tostring(v.scale) .. "|" .. tostring(v.score) end

-- stats: what the game's stat API reports; scored: what the Gear slice scores (ItemReader.Scored), nil until read.
local function writeStats(v, link)
  local stats = api.ItemStats(link)
  if not stats then return false end
  local reader = ns.ItemReader
  local item = reader and reader.Read(reader.Unenchanted(link))
  ns.Journal:Append("item-stats", "item:" .. v.itemId, { stats = stats, scored = item and reader.Scored(item) })
  ns.Journal:MarkLogged(statsKey(link, v))
  return true
end

-- Pawn's verdict once per item, scale, score and outcome, so a "pawn-not-ready" does not stand for the comparison.
local function pawnKey(link, v, data)
  return table.concat({ "pawn-compare", ident(link, v.itemId), scored(v), data.status or "", data.reason or "" }, "|")
end

local function journalPawn(link, v, data, always)
  local key = pawnKey(link, v, data)
  if not always and ns.Journal:Logged(key) then return false end
  ns.Journal:Append("pawn-compare", "item:" .. v.itemId, data)
  ns.Journal:MarkLogged(key)
  return true
end

-- Reading Pawn's verdict can fill a tooltip inside this handler; that nested call adds nothing.
local busy = false

local function comparePawn(link, v, quiet)
  if not ns.PawnLive then return nil end
  busy = true
  local ok, data = pcall(ns.PawnLive.Compare, ns.PawnLive, link, v, quiet)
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
  if v.pending then return end
  local verdictKey = "item-verdict|" .. ident(link, v.itemId) .. "|" .. scored(v)
  if GearTooltip.seen[verdictKey] then return end
  GearTooltip.seen[verdictKey] = true
  if not ns.Journal:Logged(statsKey(link, v)) then writeStats(v, link) end
  if not ns.Journal:Logged(verdictKey) then
    ns.Journal:Append("item-verdict", "item:" .. v.itemId, {
      scale = v.scale, score = v.score, equippedScore = v.equippedScore, isUpgrade = v.isUpgrade, usable = v.usable,
      percent = v.percent, source = v.provenance and v.provenance.sourceId,
    })
    ns.Journal:MarkLogged(verdictKey)
  end
  local data = ns.PawnLive and ns.PawnLive:Compare(link, v, true)
  if data then journalPawn(link, v, data) end
end

ns.Events:On("PLAYER_LOGIN", function() api.OnItemTooltip(GearTooltip.Handle) end)

-- The gear check: for every item in reach without hovering it (worn, bags, the open merchant, the auction house's
-- browse page, and the loot or quest reward that started it), the item-stats and pawn-compare entries a hover
-- writes, a few items a frame, then one gear-check entry with the counts. A run stays under MAX_ENTRIES so it never
-- pushes most of the Journal out. /taur check gear runs it by hand; with gearAutoCheck on, opening a merchant, loot,
-- a quest reward or the auction house's results, or a change in the bags, runs it (GearCheck:Trigger).
local BATCH, MAX_ENTRIES, TRIES, RETRY_SECONDS = 4, 200, 5, 0.5
local PER_ITEM = 2
-- Seconds a trigger waits for the ones that follow it (a merchant's show and update, a burst of bag changes), so
-- they make one run.
local SETTLE = 1

local SOURCES = { "equipped", "bags", "merchant", "auction", "loot", "reward" }

-- `extra` = { [source] = links } read when the trigger fired (the loot window may be gone by the run).
local function gather(extra)
  local seen, queue, counts, from = {}, {}, {}, {}
  for _, source in ipairs(SOURCES) do counts[source] = 0 end
  local function add(source, links)
    for _, link in ipairs(links or {}) do
      if not seen[link] then
        seen[link] = true
        queue[#queue + 1] = link
        from[link] = source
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
  add("loot", extra and extra.loot)
  add("reward", extra and extra.reward)
  return queue, counts, from
end

local GearCheck = { told = {} }

local function tally(run, reason)
  run.skipped[reason] = (run.skipped[reason] or 0) + 1
end

local function checkOne(run, link)
  local v = ns.Facade.Gear:EvaluateItem(link)
  if not v then run.notGear = run.notGear + 1 return end
  if v.pending then
    api.ItemLoaded(link)
    run.waiting[#run.waiting + 1] = link
    return
  end
  -- An automatic run journals only what this character has not logged yet; it still counts and compares each item.
  local data = comparePawn(link, v, true)
  local newStats = not (run.auto and ns.Journal:Logged(statsKey(link, v)))
  local newPawn = data and not (run.auto and ns.Journal:Logged(pawnKey(link, v, data)))
  -- One entry stays free for the summary.
  if (newStats or newPawn) and run.entries + PER_ITEM > MAX_ENTRIES - 1 then run.capped = run.capped + 1 return end
  run.items = run.items + 1
  if v.isUpgrade then
    run.upgrades[#run.upgrades + 1] = { link = link, source = run.from[link], line = (GearTooltip.Line(v):gsub("^Tauracle: ", "")) }
  end
  if newStats and writeStats(v, link) then run.entries = run.entries + 1 end
  if not data then return tally(run, "no-pawn") end
  if newPawn and journalPawn(link, v, data, true) then run.entries = run.entries + 1 end
  if data.status ~= "compared" then return tally(run, data.reason or "?") end
  run.compared = run.compared + 1
  if data.agree then
    run.agree = run.agree + 1
  else
    run.disagree = run.disagree + 1
    run.disagreements[#run.disagreements + 1] = { link = link, tauracle = data.tauracle, pawn = data.pawn }
  end
end

GearCheck.WHERE = { equipped = "worn", bags = "in your bags", merchant = "at the merchant", auction = "at the auction house",
  loot = "in the loot", reward = "as a quest reward" }

local function finish(run, counts)
  GearCheck.running = false
  local skipped = {}
  for reason, n in pairs(run.skipped) do skipped[#skipped + 1] = reason .. ":" .. n end
  table.sort(skipped)
  -- An automatic run that met nothing new journals no summary either.
  if not run.auto or run.entries > 0 then
    ns.Journal:Append("gear-check", api.PlayerName() or "?", {
      equipped = counts.equipped, bags = counts.bags, merchant = counts.merchant, auction = counts.auction,
      loot = counts.loot, reward = counts.reward, source = run.source,
      items = run.items, compared = run.compared, agree = run.agree, disagree = run.disagree,
      unloaded = #run.waiting, notGear = run.notGear, capped = run.capped, skipped = table.concat(skipped, ","),
    })
  end
  local text = string.format("Tauracle: checked %d items (Pawn agrees on %d, disagrees on %d); /reload to save",
    run.items, run.agree, run.disagree)
  if run.capped > 0 then text = text .. string.format("; %d more did not fit in the Journal", run.capped) end
  if #run.waiting > 0 then text = text .. string.format("; %d never loaded", #run.waiting) end
  GearCheck.last = { time = api.Now(), source = run.source, counts = counts, items = run.items, compared = run.compared,
    agree = run.agree, disagree = run.disagree, notGear = run.notGear, unloaded = #run.waiting, capped = run.capped,
    skipped = run.skipped, upgrades = run.upgrades, disagreements = run.disagreements, summary = text }
  if not run.auto then return ns.Notices:Say(text) end
  -- Automatic: a notice only for an upgrade, and once a session for each.
  for _, u in ipairs(run.upgrades) do
    if not GearCheck.told[u.link] then
      GearCheck.told[u.link] = true
      ns.Notices:Say(string.format("Tauracle: %s %s: %s", u.link, GearCheck.WHERE[u.source] or u.source, u.line))
    end
  end
end

--- Checks every item in reach; GearCheck.last then holds the result the Gear tab shows: { time, source, counts,
--- items, compared, agree, disagree, notGear, unloaded, capped, skipped = { [reason] = n }, upgrades = { { link,
--- source, line } }, disagreements = { { link, tauracle, pawn } }, summary }, tauracle and pawn being whether each
--- calls the item an upgrade. `source` is "manual" (the default) or what triggered it; `extra` as gather's.
function GearCheck:Start(source, extra)
  source = source or "manual"
  if self.running then
    if source ~= "manual" then return end
    return ns.Notices:Say("Tauracle: a gear check is already running.")
  end
  local queue, counts, from = gather(extra)
  self.running = true
  local run = { items = 0, entries = 0, compared = 0, agree = 0, disagree = 0, notGear = 0, capped = 0, waiting = {},
    upgrades = {}, disagreements = {}, skipped = {}, from = from, source = source, auto = source ~= "manual" }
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

--- An automatic check, while gearAutoCheck is on. It waits SETTLE seconds so the triggers that follow join it as one
--- run, and runs out of combat (a trigger in combat runs once combat ends). `links`: the loot or reward items.
function GearCheck:Trigger(source, links)
  if not ns.Features:IsOn("gearAutoCheck") then return end
  local pending = self.pending
  if not pending then
    pending = { source = source, extra = {} }
    self.pending = pending
    api.After(SETTLE, function()
      local function go()
        self.pending = nil
        self:Start(pending.source, pending.extra)
      end
      if api.InCombat() then ns.CombatQueue:Run(go) else go() end
    end)
  elseif pending.source == "bags" then
    -- A merchant, loot or reward names the run better than the bag change it brings.
    pending.source = source
  end
  if links then pending.extra[source] = links end
end

ns.Events:On("MERCHANT_SHOW", function() GearCheck:Trigger("merchant") end)
ns.Events:On("MERCHANT_UPDATE", function() GearCheck:Trigger("merchant") end)
ns.Events:On("LOOT_OPENED", function() GearCheck:Trigger("loot", api.LootLinks()) end)
ns.Events:On("BAG_UPDATE_DELAYED", function() GearCheck:Trigger("bags") end)
-- Blizzard_AuctionHouseUI's browse results: a new search, then each page added to it.
ns.Events:On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", function() GearCheck:Trigger("auction") end)
ns.Events:On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", function() GearCheck:Trigger("auction") end)
ns.Events:On("QUEST_DETAIL", function() GearCheck:Trigger("reward", api.QuestChoiceLinks()) end)
ns.Events:On("QUEST_COMPLETE", function() GearCheck:Trigger("reward", api.QuestChoiceLinks()) end)

ns.GearCheck = GearCheck
ns.GearTooltip = GearTooltip
ns.Boot:Step("Features\\Gear\\Tooltip.lua")
