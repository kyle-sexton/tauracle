local _, ns = ...

local api = ns.ClientApi

local GREEN, GRAY, RED = { 0.2, 1, 0.2 }, { 0.6, 0.6, 0.6 }, { 1, 0.3, 0.3 }

local GearTooltip = { seen = {} }

local HAND = { INVTYPE_2HWEAPON = "two-hand", INVTYPE_WEAPON = "one-hand", INVTYPE_WEAPONMAINHAND = "main-hand" }

local function uncounted(v)
  local parts = {}
  local function add(text, ...) parts[#parts + 1] = "; " .. string.format(text, ...) end
  if v.effect then add("its effect is not counted") end
  if v.random then add("its random stats are not counted") end
  if v.wornEffect then add("the effect of %s is not counted", v.wrongHand and "what you hold" or v.versus or "?") end
  if v.dps then add("wand damage is not counted: %.1f a second, yours %.1f", v.dps, v.wornDps or 0) end
  if v.standing then add("requires %s", v.standing) end
  if v.train and not v.notYet then add("train %s first", v.train) end
  return table.concat(parts)
end

local function specialLine(v, scale, mark)
  if v.trinket then
    return string.format(
      "Tauracle: %s get no verdict%s (%s)%s%s",
      v.relic and "relics" or "trinkets",
      v.emptySlot and ", but a slot for it is empty" or "",
      scale,
      mark,
      v.standing and "; requires " .. v.standing or ""
    )
  end
  if v.wrongArmor then return "Tauracle: armor for your class from level " .. (v.armorFrom or "?") end
  if v.needs then return "Tauracle: not an upgrade: " .. v.needs end
  if v.notYet then
    return string.format("Tauracle: train %s to use this (%s)%s%s", v.train, scale, mark, uncounted(v))
  end
  if v.wrongHand then
    local twoHand = v.equipLoc == "INVTYPE_2HWEAPON"
    return string.format(
      "Tauracle: %s scores %.1f, %s %.1f; not compared (%s)%s%s",
      HAND[v.equipLoc] or "off-hand",
      v.score,
      twoHand and "what you hold" or "your two-hand weapon",
      v.equippedScore,
      scale,
      mark,
      uncounted(v)
    )
  end
  if v.equipped then return string.format("Tauracle: equipped (%s)%s", scale, mark) end
  return nil
end

local function upgradeLine(v, scale, mark)
  local upgrade, color = "upgrade", GREEN
  if v.fromLevel then
    upgrade, color = "upgrade from level " .. v.fromLevel, GRAY
  end
  local versus = (v.versus or "?") .. (v.offHand and " in the off hand" or "")
  if v.emptySlot then
    return string.format("Tauracle: %s, fills an empty slot (%s)%s%s", upgrade, scale, mark, uncounted(v)), color
  end
  if v.percent then
    return string.format(
      "Tauracle: %s +%.1f%% vs %s (%s)%s%s",
      upgrade,
      100 * v.percent,
      versus,
      scale,
      mark,
      uncounted(v)
    ),
      color
  end
  return string.format("Tauracle: %s vs %s (%s)%s%s", upgrade, versus, scale, mark, uncounted(v)), color
end

function GearTooltip.Line(v)
  if v.pending then return "Tauracle: reading item data, hover again", GRAY end
  if not v.usable then return "Tauracle: not for your class or spec", RED end
  if not v.score then return "Tauracle: no scale in your plan yet", GRAY end
  local mark = v.provenance and v.provenance.trust == "unverified" and " (unverified)" or ""
  local scale = v.scale or "?"
  local special = specialLine(v, scale, mark)
  if special then return special, GRAY end
  if v.isUpgrade or v.fromLevel then return upgradeLine(v, scale, mark) end
  return string.format("Tauracle: not an upgrade (%s)%s%s", scale, mark, uncounted(v)), GRAY
end

local SUFFIX_FIELD, BONUS_COUNT_FIELD = 7, 13

local function ident(link, itemId)
  local fields = {}
  for field in string.gmatch((string.match(link, "item:([%-%d:]+)") or "") .. ":", "([^:]*):") do
    fields[#fields + 1] = field
  end
  local key = itemId .. ":" .. (fields[SUFFIX_FIELD] or "")
  for i = 1, tonumber(fields[BONUS_COUNT_FIELD]) or 0 do
    key = key .. ":" .. (fields[BONUS_COUNT_FIELD + i] or "")
  end
  return key
end

local function statsKey(link, v) return "item-stats|" .. ident(link, v.itemId) end

local function scored(v) return tostring(v.scale) .. "|" .. tostring(v.score) end

local function writeStats(v, link)
  local stats = api.ItemStats(link)
  if not stats then return false end
  local reader = ns.ItemReader
  local item = reader and reader.Read(reader.Unenchanted(link))
  ns.Journal:Append("item-stats", "item:" .. v.itemId, { stats = stats, scored = item and reader.Scored(item) })
  ns.Journal:MarkLogged(statsKey(link, v))
  return true
end

local function pawnKey(link, v, data)
  return table.concat({ "pawn-compare", ident(link, v.itemId), scored(v), data.status or "", data.reason or "" }, "|")
end

local function journalPawn(link, v, data)
  ns.Journal:Append("pawn-compare", "item:" .. v.itemId, data)
  ns.Journal:MarkLogged(pawnKey(link, v, data))
end

local busy = false

local function guarded(fn, ...)
  busy = true
  local ok, result = pcall(fn, ...)
  busy = false
  if not ok then error(result, 0) end
  return result
end

local function comparePawn(link, v)
  if not ns.PawnLive then return nil end
  return guarded(ns.PawnLive.Compare, ns.PawnLive, link, v, true)
end

function GearTooltip.Handle(tooltip, link)
  if busy or not ns.Features:IsOn("gearVerdicts") then return end
  guarded(GearTooltip.Annotate, tooltip, link)
end

function GearTooltip.Annotate(tooltip, link)
  local v = ns.Facade.Gear:EvaluateItem(link)
  if not v then return end
  local text, color = GearTooltip.Line(v)
  tooltip:AddLine(" ")
  tooltip:AddLine((text:gsub("^Tauracle:", "|cff33ccffTauracle|r:")), color[1], color[2], color[3])
  if v.isUpgrade then
    api.TooltipBorder(tooltip, 0, 1, 0)
  else
    api.TooltipBorder(tooltip, 1, 1, 1)
  end
  if v.pending then return end
  local verdictKey = "item-verdict|"
    .. ident(link, v.itemId)
    .. "|"
    .. scored(v)
    .. "|"
    .. (v.isUpgrade and "now" or v.fromLevel or "")
  if GearTooltip.seen[verdictKey] then return end
  GearTooltip.seen[verdictKey] = true
  if not ns.Journal:Logged(statsKey(link, v)) then writeStats(v, link) end
  if not ns.Journal:Logged(verdictKey) then
    ns.Journal:Append("item-verdict", "item:" .. v.itemId, {
      scale = v.scale,
      score = v.score,
      equippedScore = v.equippedScore,
      isUpgrade = v.isUpgrade,
      fromLevel = v.fromLevel,
      usable = v.usable,
      percent = v.percent,
      source = v.provenance and v.provenance.sourceId,
    })
    ns.Journal:MarkLogged(verdictKey)
  end
  local data = ns.PawnLive and ns.PawnLive:Compare(link, v, true)
  if data and not ns.Journal:Logged(pawnKey(link, v, data)) then journalPawn(link, v, data) end
end

ns.Events:On("PLAYER_LOGIN", function() api.OnItemTooltip(GearTooltip.Handle) end)

local BATCH, MAX_ENTRIES, TRIES, RETRY_SECONDS = 4, 200, 5, 0.5
local PER_ITEM = 2
local SETTLE = 1

local SOURCES = { "equipped", "bags", "merchant", "auction", "loot", "reward" }

local function gather(extra)
  local seen, queue, counts, from = {}, {}, {}, {}
  for _, source in ipairs(SOURCES) do
    counts[source] = 0
  end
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
  for slot = 1, 19 do
    worn[#worn + 1] = api.EquippedLink(slot)
  end
  add("equipped", worn)
  add("bags", api.BagLinks())
  add("merchant", api.MerchantLinks())
  add("auction", api.AuctionLinks())
  add("loot", extra and extra.loot)
  add("reward", extra and extra.reward)
  return queue, counts, from
end

local GearCheck = { told = {} }

local function tally(run, reason) run.skipped[reason] = (run.skipped[reason] or 0) + 1 end

local function checkOne(run, link)
  local v = ns.Facade.Gear:EvaluateItem(link)
  if not v then
    run.notGear = run.notGear + 1
    return
  end
  if v.pending then
    api.ItemLoaded(link)
    run.waiting[#run.waiting + 1] = link
    return
  end
  local data = comparePawn(link, v)
  local newStats = not (run.auto and ns.Journal:Logged(statsKey(link, v)))
  local newPawn = data and not (run.auto and ns.Journal:Logged(pawnKey(link, v, data)))
  if (newStats or newPawn) and run.entries + PER_ITEM > MAX_ENTRIES - 1 then
    run.capped = run.capped + 1
    return
  end
  run.items = run.items + 1
  if v.isUpgrade then
    run.upgrades[#run.upgrades + 1] =
      { link = link, source = run.from[link], line = (GearTooltip.Line(v):gsub("^Tauracle: ", "")) }
  end
  if newStats and writeStats(v, link) then run.entries = run.entries + 1 end
  if not data then return tally(run, "no-pawn") end
  if newPawn then
    journalPawn(link, v, data)
    run.entries = run.entries + 1
  end
  if data.status ~= "compared" then return tally(run, data.reason or "?") end
  if data.agree then
    run.agree = run.agree + 1
  else
    run.disagreements[#run.disagreements + 1] = { link = link, tauracle = data.tauracle, pawn = data.pawn }
  end
end

GearCheck.WHERE = {
  equipped = "worn",
  bags = "in your bags",
  merchant = "at the merchant",
  auction = "at the auction house",
  loot = "in the loot",
  reward = "as a quest reward",
}

local function finish(run, counts)
  GearCheck.running = false
  local disagree = #run.disagreements
  local compared = run.agree + disagree
  local skipped = {}
  for reason, n in pairs(run.skipped) do
    skipped[#skipped + 1] = reason .. ":" .. n
  end
  table.sort(skipped)
  if not run.auto or run.entries > 0 then
    ns.Journal:Append("gear-check", api.PlayerName() or "?", {
      equipped = counts.equipped,
      bags = counts.bags,
      merchant = counts.merchant,
      auction = counts.auction,
      loot = counts.loot,
      reward = counts.reward,
      source = run.source,
      items = run.items,
      compared = compared,
      agree = run.agree,
      disagree = disagree,
      unloaded = #run.waiting,
      notGear = run.notGear,
      capped = run.capped,
      skipped = table.concat(skipped, ","),
    })
  end
  local text = string.format(
    "Tauracle: checked %d items (Pawn agrees on %d, disagrees on %d); /reload to save",
    run.items,
    run.agree,
    disagree
  )
  if run.capped > 0 then text = text .. string.format("; %d more did not fit in the Journal", run.capped) end
  if #run.waiting > 0 then text = text .. string.format("; %d never loaded", #run.waiting) end
  GearCheck.last = {
    time = api.Now(),
    source = run.source,
    counts = counts,
    items = run.items,
    compared = compared,
    agree = run.agree,
    disagree = disagree,
    notGear = run.notGear,
    unloaded = #run.waiting,
    capped = run.capped,
    skipped = run.skipped,
    upgrades = run.upgrades,
    disagreements = run.disagreements,
    summary = text,
  }
  if not run.auto then return ns.Notices:Say(text) end
  for _, u in ipairs(run.upgrades) do
    if not GearCheck.told[u.link] then
      GearCheck.told[u.link] = true
      ns.Notices:Say(string.format("Tauracle: %s %s: %s", u.link, GearCheck.WHERE[u.source] or u.source, u.line))
    end
  end
end

function GearCheck:Start(source, extra)
  source = source or "manual"
  if self.running then
    if source ~= "manual" then return end
    return ns.Notices:Say("Tauracle: a gear check is already running.")
  end
  local queue, counts, from = gather(extra)
  self.running = true
  local run = {
    items = 0,
    entries = 0,
    agree = 0,
    notGear = 0,
    capped = 0,
    waiting = {},
    upgrades = {},
    disagreements = {},
    skipped = {},
    from = from,
    source = source,
    auto = source ~= "manual",
  }
  local one = api.Protect("gear-check", checkOne)
  local done, tries = 0, 0
  local function tick()
    local last = math.min(done + BATCH, #queue)
    for k = done + 1, last do
      one(run, queue[k])
    end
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

function GearCheck:Trigger(source, links)
  if not ns.Features:IsOn("gearAutoCheck") then return end
  local pending = self.pending
  if not pending then
    pending = { source = source, extra = {} }
    self.pending = pending
    local function settle()
      local function go()
        if self.running then return api.After(SETTLE, settle) end
        self.pending = nil
        self:Start(pending.source, pending.extra)
      end
      if api.InCombat() then
        ns.CombatQueue:Run(go)
      else
        go()
      end
    end
    api.After(SETTLE, settle)
  elseif pending.source == "bags" then
    pending.source = source
  end
  if links then pending.extra[source] = links end
end

ns.Events:On("MERCHANT_SHOW", function() GearCheck:Trigger("merchant") end)
ns.Events:On("MERCHANT_UPDATE", function() GearCheck:Trigger("merchant") end)
ns.Events:On("LOOT_OPENED", function() GearCheck:Trigger("loot", api.LootLinks()) end)
ns.Events:On("BAG_UPDATE_DELAYED", function() GearCheck:Trigger("bags") end)
ns.Events:On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", function() GearCheck:Trigger("auction") end)
ns.Events:On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", function() GearCheck:Trigger("auction") end)
ns.Events:On("QUEST_DETAIL", function() GearCheck:Trigger("reward", api.QuestChoiceLinks()) end)
ns.Events:On("QUEST_COMPLETE", function() GearCheck:Trigger("reward", api.QuestChoiceLinks()) end)

ns.GearCheck = GearCheck
ns.GearTooltip = GearTooltip
ns.Boot:Step("Features\\Gear\\Tooltip.lua")
