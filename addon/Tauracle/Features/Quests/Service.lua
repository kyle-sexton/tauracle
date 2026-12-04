local _, ns = ...

local api = ns.ClientApi

local function ask(method, ...)
  local answer = ns.Sources and ns.Sources:Ask("QuestSource", method, ...)
  return answer and answer.value
end

local Quests = {}

function Quests:Player()
  return {
    level = api.PlayerLevel() or 1,
    raceBit = 2 ^ ((api.PlayerRaceId() or 1) - 1), classBit = 2 ^ ((api.PlayerClassId() or 1) - 1),
    faction = api.PlayerFaction(), done = api.IsQuestCompleted, inLog = api.IsQuestInLog,
    skill = function(id) return api.SkillRank(id) end, knows = function(id) return api.KnownSpell(id) end,
    blacklist = ns.QuestiePolicy and ns.QuestiePolicy.blacklist or {},
  }
end

function Quests:Tag(id)
  local tags = ns.QuestiePolicy and ns.QuestiePolicy.tags
  return (tags and tags[id]) or (api.QuestTagId and api.QuestTagId(id)) or nil
end

function Quests:Xp(id, level)
  local row = ask("Xp", id)
  return row and ns.QuestRules.Xp(row.xp, row.level, level or api.PlayerLevel() or 1, api.MaxLevel and api.MaxLevel()) or 0
end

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

function Quests:Why(id)
  local q = ask("Quest", id)
  if not q then return nil, {} end
  return q, ns.QuestRules.Why(q, ask("Rules", id) or {}, self:Player())
end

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

function Quests:Finished()
  local out = {}
  for _, id in ipairs(api.QuestLogIds()) do
    if api.IsQuestComplete(id) then out[#out + 1] = id end
  end
  return out
end

local logCache = {}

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

local rewardCache = {}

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

-- The quests the player chose to keep, never offered for abandoning: TauracleCharacter.questsKept = { [questId] = true }.
local function kept()
  local c = ns.Plan:Character()
  c.questsKept = type(c.questsKept) == "table" and c.questsKept or {}
  return c.questsKept
end

local function facts(self, id, used, path, who)
  local info, r = cached(id) or {}, ask("Rules", id) or {}
  local q = { id = id, name = info.name or ("quest " .. id), level = info.level, xp = self:Xp(id), complete = api.IsQuestComplete(id),
    kept = kept()[id] == true, class = (info.classes or 0) ~= 0,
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
  local done, of = 0, 0
  for _, o in ipairs(progress) do done, of = done + (o.fulfilled or 0), of + (o.required or 0) end
  if done > 0 then q.progress = { done = done, of = of } end
  q.near = #path > 0 and ns.RoutePort.OnTheWay(path, worlds(points)) <= ns.RoutePort.TURNIN_DETOUR
  q.endNear = #path > 0 and ns.RoutePort.OnTheWay(path, worlds(info.ends)) <= ns.RoutePort.TURNIN_DETOUR
  return q
end

Quests.CAMPING = -666

local BUCKETS = { "turnin", "elsewhere", "keep", "abandon" }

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
    list[#list + 1] = { id = id, name = q.name, level = q.level, xp = q.xp, reason = reason, kept = q.kept and bucket == "keep" or nil }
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

function Quests.confirm(text, yes, onAnswer)
  ns.Dialog.Ask("TauracleAbandonQuests", "Abandon quests?", text, yes, onAnswer)
end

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

function Quests:AbandonAction(triage)
  local n = #(triage and triage.abandon or {})
  if n == 0 or not ns.Features:IsOn("questAbandon") then return nil end
  return { label = "Abandon these " .. n, run = function() Quests:OfferAbandon() end }
end

--- Keeps quest `id` out of the quests offered for abandoning (`on` true), or lets the triage judge it again.
function Quests:Keep(id, on)
  kept()[id] = on and true or nil
  ns.Journal:Append("quest-keep", "quest:" .. id, { kept = on and true or false })
end

--- The per-quest buttons beside the triage: { abandon = a "Keep" button per quest offered for abandoning (only while
--- the Abandon switch is on), keep = a "Stop keeping" button per quest the player chose to keep }.
function Quests:RowActions(triage)
  local out = { abandon = {}, keep = {} }
  local function button(list, label, row, on)
    list[#list + 1] = { label = label .. row.name, run = function() Quests:Keep(row.id, on) end }
  end
  if ns.Features:IsOn("questAbandon") then
    for _, row in ipairs(triage and triage.abandon or {}) do button(out.abandon, "Keep ", row, true) end
  end
  for _, row in ipairs(triage and triage.keep or {}) do
    if row.kept then button(out.keep, "Stop keeping ", row, false) end
  end
  return out
end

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
