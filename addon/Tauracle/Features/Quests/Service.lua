-- Quests slice: the quests the player can pick up on a map, by Questie's eligibility rules (Features/Quests/Rules.lua),
-- and the quests in the log. With no display filters every doable quest is listed, at any level (the completionist view).
-- Port it reads (QuestSource, implemented by Sources/*): QuestsOn(uiMapId) -> QuestInfo[]; Quest(id) -> QuestInfo (with
-- ends, objectives, extraObjectives); Rules(id) -> the rule fields; Xp(id) -> { level, xp }; NpcQuests(npcId).
--   QuestInfo = { id, name, level, requiredLevel, races?, classes?, preQuestSingle?, preQuestGroup?, starts = MapPoint[], ends? = MapPoint[] }
local _, ns = ...

local api = ns.ClientApi

local function ask(method, ...)
  local answer = ns.Sources and ns.Sources:Ask("QuestSource", method, ...)
  return answer and answer.value
end

local Quests = {}

--- The player as the rules read them (Rules.lua `who`).
function Quests:Player()
  return {
    level = api.PlayerLevel() or 1,
    raceBit = 2 ^ ((api.PlayerRaceId() or 1) - 1), classBit = 2 ^ ((api.PlayerClassId() or 1) - 1),
    faction = api.PlayerFaction(), done = api.IsQuestCompleted, inLog = api.IsQuestInLog,
    skill = function(id) return api.SkillRank(id) end, knows = function(id) return api.KnownSpell(id) end,
    blacklist = ns.QuestiePolicy and ns.QuestiePolicy.blacklist or {},
  }
end

--- The game's quest tag id: Questie's Forever correction first, then the game's own.
function Quests:Tag(id)
  local tags = ns.QuestiePolicy and ns.QuestiePolicy.tags
  return (tags and tags[id]) or (api.QuestTagId and api.QuestTagId(id)) or nil
end

--- The experience a quest gives the player now, or 0 when QuestieDB has no base XP for it.
function Quests:Xp(id, level)
  local row = ask("Xp", id)
  return row and ns.QuestRules.Xp(row.xp, row.level, level or api.PlayerLevel() or 1, api.MaxLevel and api.MaxLevel()) or 0
end

--- Sourced<QuestInfo>[]: the quests on `uiMapId` the player can accept now, in source order; with `filters`
--- (Rules.Shown) only those the map should show.
function Quests:AvailableOn(uiMapId, filters)
  local answer = ns.Sources:Ask("QuestSource", "QuestsOn", uiMapId)
  if not answer then return {} end
  local who = self:Player()
  local out = {}
  for _, q in ipairs(answer.value) do
    local r = ask("Rules", q.id) or {}
    if ns.QuestRules.Doable(q, r, who) and (not filters or ns.QuestRules.Shown(q, r, who, filters, self:Tag(q.id))) then
      out[#out + 1] = { value = q, provenance = answer.provenance, rules = r }
    end
  end
  return out
end

--- Why the player can or cannot take quest `id`: the quest (nil when no source knows it) and the failing rules.
function Quests:Why(id)
  local q = ask("Quest", id)
  if not q then return nil, {} end
  return q, ns.QuestRules.Why(q, ask("Rules", id) or {}, self:Player())
end

--- Sourced<QuestInfo>[]: the quests in the log, ready to turn in, whose finisher stands on `uiMapId`.
function Quests:TurnInsOn(uiMapId)
  local out = {}
  for _, id in ipairs(api.QuestLogIds()) do
    local answer = api.IsQuestComplete(id) and ns.Sources:Ask("QuestSource", "Quest", id)
    local q = answer and answer.value
    for _, p in ipairs(q and q.ends or {}) do
      if p.uiMapId == uiMapId then
        out[#out + 1] = { value = q, provenance = answer.provenance }
        break
      end
    end
  end
  return out
end

--- The ids of the quests in the log ready to turn in, in log order.
function Quests:Finished()
  local out = {}
  for _, id in ipairs(api.QuestLogIds()) do
    if api.IsQuestComplete(id) then out[#out + 1] = id end
  end
  return out
end

-- QuestSource:Quest answers for the log, kept: the data never changes in a session, and the log is re-read on
-- every QUEST_LOG_UPDATE, which fires on each kill.
local logCache = {}

--- Sourced<QuestInfo>[]: the quests in the log not yet complete, each with its objectives (QuestSource:Quest).
function Quests:InLog()
  local out = {}
  for _, id in ipairs(api.QuestLogIds()) do
    if not api.IsQuestComplete(id) then
      local answer = logCache[id] or ns.Sources:Ask("QuestSource", "Quest", id)
      logCache[id] = answer
      if answer then out[#out + 1] = { value = answer.value, provenance = answer.provenance } end
    end
  end
  return out
end

-- Quest log triage (owner, 2026-11-19: "like what Questie does and more"): each quest in the log as Turn in, Keep or
-- Abandon, by QuestRules.Triage over the facts gathered here. Route steps looked ahead for detours and objectives,
-- the chain depth followed and the objective points measured. Basis: judgment (about the next half hour of the route).
local AHEAD, DEPTH, POINTS = 8, 5, 60

local function cached(id)
  local answer = logCache[id] or ns.Sources:Ask("QuestSource", "Quest", id)
  logCache[id] = answer
  return answer and answer.value
end

local function worldOf(p)
  local x, y, inst = api.MapToWorld(p.uiMapId, p.x, p.y)
  return x and { x = x, y = y, inst = inst } or nil
end

local function worlds(points, cap)
  local out = {}
  for _, p in ipairs(points or {}) do
    if #out >= (cap or POINTS) then break end
    out[#out + 1] = worldOf(p)
  end
  return out
end

-- A reward read once its items have loaded: they never change.
local rewardCache = {}

-- { upgrade?, rare?, value, unknown? } for a quest's rewards (the gear check's verdict, the item's quality and sell
-- price, the money), or nil when the game gives none.
local function rewardOf(id)
  if rewardCache[id] then return rewardCache[id] end
  local read = api.QuestLogRewards(id)
  if not read then return nil end
  local out, gear, priciest = { value = 0, unknown = read.missing > 0 or nil }, ns.Facade.Gear, 0
  for _, link in ipairs(read.links) do
    local quality, sells = api.ItemQuality(link), api.ItemSellPrice(link)
    if quality == nil then out.unknown = true end
    local verdict = gear and gear:EvaluateItem(link)
    if verdict and verdict.pending then out.unknown = true end
    if verdict and verdict.isUpgrade and not out.upgrade then out.upgrade = api.ItemName(link) end
    if (quality or 0) >= 3 and not out.rare then out.rare = api.ItemName(link) end
    if (sells or 0) > priciest then priciest = sells end
  end
  out.value = priciest + (read.money or 0)
  if not out.unknown then rewardCache[id] = out end
  return out
end

local function allowedFor(info, who)
  return ((info.races or 0) == 0 or api.HasBit(info.races, who.raceBit)) and ((info.classes or 0) == 0 or api.HasBit(info.classes, who.classBit))
end

-- The quests the chain opens, DEPTH deep, that this character can take and has not done: { { id, name, level, onRoute } }.
local function followersOf(id, who, used)
  local out, seen, frontier = {}, { [id] = true }, { id }
  for _ = 1, DEPTH do
    local nextFrontier = {}
    for _, from in ipairs(frontier) do
      for _, f in ipairs(ask("Followers", from) or {}) do
        local info = not seen[f] and cached(f)
        seen[f] = true
        if info and allowedFor(info, who) and not who.done(f) then
          out[#out + 1] = { id = f, name = info.name or ("quest " .. f), level = info.level, onRoute = used ~= nil and used[f] == true }
          nextFrontier[#nextFrontier + 1] = f
        end
      end
    end
    frontier = nextFrontier
  end
  return out
end

-- The facts QuestRules.Triage reads for quest `id` in the log.
local function facts(self, id, used, path, who)
  local info, r = cached(id) or {}, ask("Rules", id) or {}
  local q = { id = id, name = info.name or ("quest " .. id), level = info.level, xp = self:Xp(id), complete = api.IsQuestComplete(id),
    class = (info.classes or 0) ~= 0,
    profession = (r.skill and r.skill[1]) ~= nil or info.sort == Quests.CAMPING, special = (info.sort or 0) < 0,
    startItem = #(info.startItems or {}) > 0 }
  if used then q.onRoute = used[id] == true end
  if q.complete then
    local ends = info.ends or {}
    q.yards = #path > 0 and ns.RoutePort.OnTheWay(path, worlds(ends)) or math.huge
    q.onTheWay = q.yards <= ns.RoutePort.TURNIN_DETOUR
    q.yards = q.onTheWay and math.floor(q.yards + 0.5) or nil
    q.where = ends[1] and api.MapName(ends[1].uiMapId) or nil
    for _, e in ipairs(ends) do
      if who.zone and api.MapZone(e.uiMapId) == who.zone then q.here, q.where = true, api.MapName(e.uiMapId) break end
    end
    return q
  end
  q.reward = rewardOf(id)
  q.followers = followersOf(id, who, used)
  local points = {}
  local progress = api.QuestObjectives(id)
  for i, o in ipairs(info.objectives or {}) do
    if not (progress[i] and progress[i].finished) then
      for _, p in ipairs(o.points or {}) do points[#points + 1] = p end
    end
  end
  q.near = #path > 0 and ns.RoutePort.OnTheWay(path, worlds(points)) <= ns.RoutePort.TURNIN_DETOUR
  return q
end

-- QuestieDB's sort for Forever's Camping 101 profession quests (every one in data/quests has zoneOrSort -666).
Quests.CAMPING = -666

local BUCKETS = { "turnin", "elsewhere", "keep", "abandon" }

--- Each quest in the log sorted: { turnin, elsewhere, keep, abandon = { row } } (QuestRules.Triage), row = { id, name, level?, xp,
--- reason }, in log order, and `waiting` when a reward's item data has not loaded yet. Journals one quest-triage entry each
--- time the sort differs from the last one.
function Quests:Triage()
  local route = ns.Facade.Route
  local used = route and route:Uses() or nil
  local path = used and route:Path(AHEAD) or {}
  local level = api.PlayerLevel() or 1
  local _, needed = api.PlayerXP()
  local who = self:Player()
  who.greenRange, who.needed = api.QuestGreenRange() or 5, needed
  local map = api.PlayerMapId()
  who.zone = map and api.MapZone(map)
  local out, marks = { turnin = {}, elsewhere = {}, keep = {}, abandon = {} }, {}
  who.level = level
  for _, id in ipairs(api.QuestLogIds()) do
    local q = facts(self, id, used, path, who)
    local bucket, reason = ns.QuestRules.Triage(q, who)
    if q.reward and q.reward.unknown then out.waiting = true end
    local list = out[bucket]
    list[#list + 1] = { id = id, name = q.name, level = q.level, xp = q.xp, reason = reason }
    marks[#marks + 1] = id .. ":" .. bucket
  end
  local signature = table.concat(marks, ",")
  if signature ~= self.triaged then
    self.triaged = signature
    local data = { changes = signature }
    for _, b in ipairs(BUCKETS) do data[b] = #out[b] end
    ns.Journal:Append("quest-triage", "log", data)
  end
  return out
end

-- Abandoning the quests the triage finds not worth finishing (approved automation, switch questAbandon): one button,
-- one confirm listing them, out of combat and never with Ctrl held. Each attempt journals quest-abandon entries.

--- Shows the confirm (Display/Dialog.lua Ask); specs replace it with an answer.
function Quests.confirm(text, yes, onAnswer)
  ns.Dialog.Ask("TauracleAbandonQuests", "Abandon quests?", text, yes, onAnswer)
end

-- Why abandoning is refused now ("off", "combat", "ctrl"), or nil.
local function refused()
  if not ns.Features:IsOn("questAbandon") then return "off" end
  if api.InCombat() then return "combat" end
  if api.ModifierHeld() then return "ctrl" end
  return nil
end

local function refuse(why, how)
  if why == "combat" then ns.Notices:Say("Tauracle: quests are abandoned only out of combat.") end
  ns.Journal:Append("quest-abandon", how, { result = why })
  return why
end

--- The Quests tab's button for `triage`'s quests not worth finishing, { label, run }; nil with none or the switch off.
function Quests:AbandonAction(triage)
  local n = #(triage and triage.abandon or {})
  if n == 0 or not ns.Features:IsOn("questAbandon") then return nil end
  return { label = "Abandon these " .. n, run = function() Quests:OfferAbandon() end }
end

-- Abandons rows one at a time (a short wait between, so the log settles), each still in the log and still not worth
-- finishing by the triage now; then says which went.
local function abandonEach(self, rows)
  local still = {}
  for _, row in ipairs(self:Triage().abandon) do still[row.id] = true end
  local gone, i = {}, 0
  local function step()
    i = i + 1
    local row = rows[i]
    if not row then
      if #gone > 0 then
        ns.Notices:Say(string.format("Tauracle: abandoned %d quest%s: %s", #gone, #gone == 1 and "" or "s", table.concat(gone, ", ")))
      end
      return
    end
    local why = refused()
    if why then return refuse(why, "confirm") end
    local result = "kept"
    if still[row.id] and api.IsQuestInLog(row.id) then result = api.AbandonQuest(row.id) and "abandoned" or "refused" end
    if result == "abandoned" then gone[#gone + 1] = row.name end
    ns.Journal:Append("quest-abandon", "quest:" .. row.id, { name = row.name, reason = row.reason, result = result })
    api.After(0.3, step)
  end
  step()
end

--- Asks once to abandon the quests not worth finishing now, listing each with why; on yes abandons exactly those.
--- Returns why it asked nothing ("off", "combat", "ctrl", "none"), or nil.
function Quests:OfferAbandon()
  local why = refused()
  if why then return refuse(why, "click") end
  local rows = self:Triage().abandon
  if #rows == 0 then return "none" end
  local lines = {}
  for i, row in ipairs(rows) do
    lines[i] = string.format("%s%s: %s", row.level and ("[" .. row.level .. "] ") or "", row.name, row.reason)
  end
  local text = "Abandon these quests? Their quest items go with them; you can take them again.\n\n" .. table.concat(lines, "\n")
  Quests.confirm(text, "Abandon " .. #rows, function(yes)
    if yes then abandonEach(self, rows) end
  end)
  return nil
end

ns.Facade:Register("Quests", Quests)
ns.Boot:Step("Features\\Quests\\Service.lua")
