local _, ns = ...

local api = ns.ClientApi

local function ask(method, ...)
  local answer = ns.Sources and ns.Sources:Ask("QuestSource", method, ...)
  return answer and answer.value
end

local Quests = {}

function Quests:Player()
  local raceBit, classBit = ns.QuestRules.PlayerBits()
  return {
    level = api.PlayerLevel() or 1,
    raceBit = raceBit or 1,
    classBit = classBit or 1,
    faction = api.PlayerFaction(),
    done = api.IsQuestCompleted,
    inLog = api.IsQuestInLog,
    skill = function(id) return api.SkillRank(id) end,
    knows = function(id) return api.KnowsSpell(id) end,
    items = api.ItemCount and function(id) return api.ItemCount(id) end or nil,
    blacklist = ns.QuestiePolicy and ns.QuestiePolicy.blacklist or {},
  }
end

function Quests:Tag(id)
  local tags = ns.QuestiePolicy and ns.QuestiePolicy.tags
  return (tags and tags[id]) or (api.QuestTagId and api.QuestTagId(id)) or nil
end

function Quests:Xp(id, level)
  local row = ask("Xp", id)
  return row and ns.QuestRules.Xp(row.xp, row.level, level or api.PlayerLevel() or 1, api.MaxLevel and api.MaxLevel())
    or 0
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

local function cachedAnswer(id)
  local answer = logCache[id] or ns.Sources:Ask("QuestSource", "Quest", id)
  logCache[id] = answer
  return answer
end

function Quests:InLog()
  local out = {}
  for _, id in ipairs(api.QuestLogIds()) do
    if not api.IsQuestComplete(id) then
      local answer = cachedAnswer(id)
      if answer then out[#out + 1] = { value = answer.value, provenance = answer.provenance } end
    end
  end
  return out
end

local AHEAD, DEPTH, POINTS = 8, 5, 60

local function cached(id)
  local answer = cachedAnswer(id)
  return answer and answer.value
end

local function worldOf(p)
  local x, y, inst = api.MapToWorld(p.uiMapId, p.x, p.y)
  return x and { x = x, y = y, inst = inst } or nil
end

local function worlds(points, cap)
  local out = {}
  for _, p in ipairs(ns.RoutePort.Sample(points, cap or POINTS)) do
    out[#out + 1] = worldOf(p)
  end
  return out
end

local function nearestPerMap(points, player)
  local best, order = {}, {}
  for _, p in ipairs(points or {}) do
    local x, y, inst
    if player then
      x, y, inst = api.MapToWorld(p.uiMapId, p.x, p.y)
    end
    local d = x and inst == player.inst and (x - player.x) ^ 2 + (y - player.y) ^ 2 or math.huge
    local b = best[p.uiMapId]
    if not b then order[#order + 1] = p.uiMapId end
    if not b or d < b.d then best[p.uiMapId] = { d = d, p = p } end
  end
  for i, map in ipairs(order) do
    order[i] = best[map].p
  end
  return order
end

local function nearest(points, player)
  local yards, map
  for _, p in ipairs(nearestPerMap(points, player)) do
    local w = player and worldOf(p)
    local d = w and ns.RouteGuide.Detour(player, w) or math.huge
    if d < math.huge and (not yards or d < yards) then
      yards, map = d, p.uiMapId
    end
    map = map or p.uiMapId
  end
  return yards and math.floor(yards + 0.5) or nil, map
end

local function zoneOf(info, map)
  local zone = map and api.MapZone(map)
  local name = zone and api.MapName(zone)
  if name then return name end
  local uiMapId = (info.sort or 0) > 0 and ns.Zones and ns.Zones:UiMap(info.sort)
  return uiMapId and uiMapId ~= 0 and api.MapName(uiMapId) or nil
end

local rewardCache = {}

local function offered(id)
  if rewardCache[id] then return rewardCache[id] end
  local read = api.QuestLogRewards(id)
  if not read then return nil end
  local out, priciest = { links = read.links, unknown = read.missing > 0 or nil }, 0
  for _, link in ipairs(read.links) do
    local quality, sells = api.ItemQuality(link), api.ItemSellPrice(link)
    if quality == nil then out.unknown = true end
    if (quality or 0) >= 3 and not out.rare then out.rare = api.ItemName(link) end
    if (sells or 0) > priciest then priciest = sells end
  end
  out.value = priciest + (read.money or 0)
  if not out.unknown then rewardCache[id] = out end
  return out
end

local function rewardOf(id)
  local offer, gear = offered(id), ns.Facade.Gear
  if not offer then return nil end
  local out = { value = offer.value, rare = offer.rare, unknown = offer.unknown }
  for _, link in ipairs(offer.links) do
    local verdict = gear and gear:EvaluateItem(link)
    if verdict and verdict.pending then out.unknown = true end
    if verdict and verdict.usable and (verdict.trinket or verdict.unsettled) then
      out.unsettled = out.unsettled or api.ItemName(link)
    end
    local from = verdict and verdict.fromLevel
    if verdict and ((verdict.isUpgrade and (not out.upgrade or out.upgradeFrom)) or (from and not out.upgrade)) then
      out.upgrade, out.upgradeFrom = api.ItemName(link), from
    end
  end
  return out
end

local function followersOf(id, who, used)
  local out, seen, frontier = {}, { [id] = true }, { id }
  for _ = 1, DEPTH do
    local nextFrontier = {}
    for _, from in ipairs(frontier) do
      for _, f in ipairs(ask("Followers", from) or {}) do
        local info = not seen[f] and cached(f)
        seen[f] = true
        if info and ns.QuestRules.AllowedFor(info) and not who.done(f) then
          out[#out + 1] = {
            id = f,
            name = info.name or ("quest " .. f),
            level = info.level,
            onRoute = used ~= nil and used[f] == true,
          }
          nextFrontier[#nextFrontier + 1] = f
        end
      end
    end
    frontier = nextFrontier
  end
  return out
end

local function kept()
  local c = ns.Plan:Character()
  c.questsKept = type(c.questsKept) == "table" and c.questsKept or {}
  return c.questsKept
end

local function completeFacts(q, info, path, who)
  local ends = info.ends or {}
  q.distance, q.map = nearest(ends, who.player)
  q.zone = zoneOf(info, q.map)
  q.yards = #path > 0 and ns.RoutePort.OnTheWay(path, worlds(ends)) or math.huge
  q.onTheWay = q.yards <= ns.RoutePort.TURNIN_DETOUR
  q.yards = q.onTheWay and math.floor(q.yards + 0.5) or nil
  q.where = ends[1] and api.MapName(ends[1].uiMapId) or nil
  for _, e in ipairs(ends) do
    if who.zone and api.MapZone(e.uiMapId) == who.zone then
      q.here, q.where = true, api.MapName(e.uiMapId)
      break
    end
  end
  return q
end

local function openFacts(q, id, info, used, path, who)
  q.reward = rewardOf(id)
  q.followers = followersOf(id, who, used)
  local points = {}
  local progress = api.QuestObjectives(id)
  local home = ns.Zones and ns.Zones:UiMap(info.sort)
  local objectives = info.objectives or {}
  local indexes = ns.QuestObjectives.GameIndexes(objectives, progress)
  for i, o in ipairs(objectives) do
    local line = progress[indexes[i]]
    if not (line and line.finished) then
      for _, p in ipairs(o.points or {}) do
        points[#points + 1] = p
        if p.x < 0 and p.uiMapId == home then q.inside = true end
      end
    end
  end
  local done, of = 0, 0
  for _, o in ipairs(progress) do
    done, of = done + (o.fulfilled or 0), of + (o.required or 0)
  end
  if done > 0 then q.progress = { done = done, of = of } end
  if of > 0 then
    q.done, q.of = done, of
  end
  q.distance, q.map = nearest(points, who.player)
  q.zone = zoneOf(info, q.map)
  if who.worth then q.worth = who.worth(id) end
  q.near = #path > 0 and ns.RoutePort.OnTheWay(path, worlds(points)) <= ns.RoutePort.TURNIN_DETOUR
  q.endNear = #path > 0 and ns.RoutePort.OnTheWay(path, worlds(info.ends)) <= ns.RoutePort.TURNIN_DETOUR
  return q
end

local function facts(self, id, used, path, who)
  local info, r = cached(id) or {}, ask("Rules", id) or {}
  local q = {
    id = id,
    name = info.name or ("quest " .. id),
    level = info.level,
    xp = self:Xp(id),
    complete = api.IsQuestComplete(id),
    kept = kept()[id] == true,
    class = (info.classes or 0) ~= 0,
    profession = (r.skill and r.skill[1]) ~= nil or info.sort == Quests.CAMPING,
    special = (info.sort or 0) < 0,
    startItem = #(info.startItems or {}) > 0,
    place = info.sort,
    finishers = info.finishers,
  }
  if used then q.onRoute = used[id] == true end
  if q.complete then return completeFacts(q, info, path, who) end
  return openFacts(q, id, info, used, path, who)
end

Quests.CAMPING = -666

local BUCKETS = { "turnin", "elsewhere", "keep", "abandon" }

local function triageContext(self)
  local route = ns.Facade.Route
  local used, current, rank
  if route then
    used, current, rank = route:Uses()
  end
  local path = used and route:Path(AHEAD) or {}
  local _, needed = api.PlayerXP()
  local who = self:Player()
  who.greenRange, who.needed = api.QuestGreenRange() or 5, needed
  local map = api.PlayerMapId()
  who.zone = map and api.MapZone(map)
  local px, py, pinst = api.PlayerWorldPosition()
  who.player = px and { x = px, y = py, inst = pinst } or nil
  who.keepAll = ns.RoutePort and ns.RoutePort.Goal(ns.Plan:Goal()).keepAll or nil
  if current and route.Worth then
    local ctx = route:Context()
    who.worth = function(id) return (route:Worth(id, ctx, current)) end
  end
  return used, rank, path, who
end

local function triageRow(j, judged, rank, who, out)
  local q, bucket, reason = j.q, j.bucket, j.reason
  local id, with = q.id, bucket == "abandon" and ns.QuestRules.DoneWith(q, judged)
  if with then
    bucket, reason = "keep", "done with " .. with.name .. ": same dungeon and turn-in"
  end
  if q.reward and q.reward.unknown then out.waiting = true end
  local row = {
    id = id,
    name = q.name,
    level = q.level,
    xp = q.xp,
    reason = reason,
    kept = q.kept and bucket == "keep" or nil,
    bucket = bucket,
    complete = q.complete or nil,
    done = q.done,
    of = q.of,
    zone = q.zone,
    yards = q.distance,
    uiMapId = q.map,
    rank = rank and rank[id] or nil,
    onTheWay = (bucket == "turnin" or ((q.near or q.endNear) and q.worth ~= false)) or nil,
    difficulty = ns.QuestRules.Difficulty(id, q.level, who.level, who.greenRange),
  }
  return bucket, row
end

function Quests:Triage()
  local used, rank, path, who = triageContext(self)
  local out, marks = { turnin = {}, elsewhere = {}, keep = {}, abandon = {}, rows = {} }, {}
  local judged = {}
  for i, id in ipairs(api.QuestLogIds()) do
    local q = facts(self, id, used, path, who)
    local bucket, reason = ns.QuestRules.Triage(q, who)
    judged[i] = { q = q, bucket = bucket, reason = reason }
  end
  for _, j in ipairs(judged) do
    local bucket, row = triageRow(j, judged, rank, who, out)
    local list = out[bucket]
    list[#list + 1] = row
    out.rows[#out.rows + 1] = row
    marks[#marks + 1] = row.id .. ":" .. bucket
  end
  local signature = table.concat(marks, ",")
  if signature ~= self.triaged then
    self.triaged = signature
    local data = { changes = signature }
    for _, b in ipairs(BUCKETS) do
      data[b] = #out[b]
    end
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
  return { label = "Abandon all not worth finishing (" .. n .. ")", run = function() Quests:OfferAbandon() end }
end

function Quests:Keep(id, on)
  kept()[id] = on and true or nil
  ns.Journal:Append("quest-keep", "quest:" .. id, { kept = on and true or false })
end

local function levelName(row) return (row.level and ("[" .. row.level .. "] ") or "") .. row.name end

local function abandonEach(self, rows, chosen)
  local still = {}
  if not chosen then
    for _, row in ipairs(self:Triage().abandon) do
      still[row.id] = true
    end
  end
  local gone, i = {}, 0
  local function step()
    i = i + 1
    local row = rows[i]
    if not row then
      if #gone > 0 then
        ns.Notices:Say(
          string.format("Tauracle: abandoned %d quest%s: %s", #gone, #gone == 1 and "" or "s", table.concat(gone, ", "))
        )
      end
      return
    end
    local why = refused()
    if why then return refuse(why, "confirm") end
    local result = "kept"
    if (chosen or still[row.id]) and api.IsQuestInLog(row.id) then
      result = api.AbandonQuest(row.id) and "abandoned" or "refused"
    end
    if result == "abandoned" then gone[#gone + 1] = row.name end
    ns.Journal:Append(
      "quest-abandon",
      "quest:" .. row.id,
      { name = row.name, reason = row.reason, result = result, chosen = chosen or nil }
    )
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
    lines[i] = levelName(row) .. ": " .. row.reason
  end
  local text = "Abandon these quests? Their quest items go with them; you can take them again.\n\n"
    .. table.concat(lines, "\n")
  Quests.confirm(text, "Abandon " .. #rows, function(yes)
    if yes then abandonEach(self, rows) end
  end)
  return nil
end

function Quests.AbandonText(row)
  local lost = (row.complete and "It is finished: you lose the turn-in and its reward.")
    or ((row.done or 0) > 0 and string.format(
      "You lose your progress (%d/%d done) and its quest items.",
      row.done,
      row.of or 0
    ))
    or "Its quest items go with it."
  return string.format("Abandon %s?\n\n%s You can take it again.", levelName(row), lost)
end

function Quests:OfferAbandonOne(row)
  local why = refused()
  if why then return refuse(why, "click") end
  Quests.confirm(Quests.AbandonText(row), "Abandon", function(yes)
    if yes then abandonEach(self, { row }, true) end
  end)
  return nil
end

local function viewState()
  local c = ns.Plan:Character()
  local s = type(c.questView) == "table" and c.questView or {}
  s.collapsed = type(s.collapsed) == "table" and s.collapsed or {}
  c.questView = s
  return s
end

function Quests:LogView(triage)
  local s = viewState()
  local view = ns.QuestLogView.Known(s.view)
  local on = ns.Features:IsOn("questAbandon")
  local groups = ns.QuestLogView.Groups(triage and triage.rows or {}, view)
  for _, g in ipairs(groups) do
    g.open = not s.collapsed[view .. ":" .. g.key]
    for _, row in ipairs(g.quests) do
      local isKept = kept()[row.id] == true
      row.keep = { on = isKept, run = function() Quests:Keep(row.id, not isKept) end }
      row.abandon = on and { run = function() Quests:OfferAbandonOne(row) end } or nil
    end
  end
  return {
    view = view,
    groups = groups,
    abandonOn = on,
    changed = view ~= ns.QuestLogView.DEFAULT or next(s.collapsed) ~= nil,
  }
end

function Quests:SetView(view)
  viewState().view = ns.QuestLogView.Known(view)
  ns.Journal:Append("quest-view", "view", { view = viewState().view })
end

function Quests:ToggleGroup(view, key)
  local collapsed, k = viewState().collapsed, view .. ":" .. key
  collapsed[k] = not collapsed[k] or nil
end

function Quests:ResetView()
  ns.Plan:Character().questView = nil
  ns.Journal:Append("quest-view", "reset", { view = ns.QuestLogView.DEFAULT })
end

ns.Facade:Register("Quests", Quests)
ns.Boot:Step("Features\\Quests\\Service.lua")
