local _, ns = ...

local api = ns.ClientApi
local TURNIN_ICON = "Interface\\GossipFrame\\ActiveQuestIcon"
local ZONE = 3

local QuestPins = {}

local function quests() return ns.Facade.Quests end

local function filters()
  return { trivial = ns.Features:IsOn("questTrivial"), repeatable = ns.Features:IsOn("questRepeatable"),
    group = ns.Features:IsOn("questGroup"), greenRange = api.QuestGreenRange and api.QuestGreenRange() or nil }
end

local function xpOf(id, level)
  return ns.Features:IsOn("questXp") and quests():Xp(id, level) or 0
end

local function suffix(tag) return string.match(ns.QuestRules.LevelTag(0, tag), "^%[0(.-)%]") or "" end

-- A quest only the aggregated quest data has carries no name.
local function nameOf(q) return q.name or ("quest " .. q.id) end

local function questName(id)
  local answer = ns.Sources:Ask("QuestSource", "Quest", id)
  return answer and nameOf(answer.value) or ("quest " .. id)
end

local function startItemText(item)
  local s = item.from and item.from[1]
  local how = s and (s.kind == "object" and "in " or s.kind == "quest" and "reward of " or "drops from ")
  local where = s and s.name and (" (" .. how .. s.name .. ")") or ""
  return "Starts from " .. (item.name or ("item " .. tostring(item.id))) .. where
end

local function lines(q, r, xp, tag, extra)
  return function()
    local out = { { ns.QuestRules.LevelTag(q.level, tag) .. nameOf(q) } }
    if q.startItem then out[#out + 1] = { startItemText(q.startItem), 1, 1, 1 } end
    if extra then out[#out + 1] = { extra, 1, 1, 1 } end
    if (q.requiredLevel or 0) > 0 then out[#out + 1] = { "Requires level " .. q.requiredLevel, 0.8, 0.8, 0.8 } end
    if xp > 0 then out[#out + 1] = { xp .. " experience", 0.6, 0.8, 1 } end
    local money = api.QuestRewardMoney(q.id) or 0
    if money > 0 then out[#out + 1] = { api.MoneyText(money), 1, 1, 1 } end
    for _, rep in ipairs(r and r.reputation or {}) do
      local _, name = api.FactionStanding(rep[1])
      out[#out + 1] = { string.format("%+d reputation with %s", rep[2], name or ("faction " .. rep[1])), 0.4, 1, 0.4 }
    end
    local children = r and r.children or {}
    if #children > 0 then
      local names = {}
      for i, id in ipairs(children) do names[i] = questName(id) end
      out[#out + 1] = { "Leads to " .. table.concat(names, ", "), 1, 0.82, 0 }
    end
    return out
  end
end

local middles = {}

local function startsOn(q, uiMapId)
  local here = {}
  for _, p in ipairs(q.starts) do if p.uiMapId == uiMapId then here[#here + 1] = p end end
  if not q.startItem or #here < 2 then return here end
  local key = q.id .. ":" .. uiMapId .. ":" .. #here
  if middles[key] then return { middles[key] }, #here end
  local middle, least
  for _, a in ipairs(here) do
    local sum = 0
    for _, b in ipairs(here) do sum = sum + math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end
    if not least or sum < least then middle, least = a, sum end
  end
  middles[key] = middle
  return { middle }, #here
end

function QuestPins:PinsFor(uiMapId)
  local pins, sample = {}, nil
  local level = api.PlayerLevel() or 1
  local training = ns.Facade.Training
  local teaches = training and training:TeachingQuests() or {}
  for _, sourced in ipairs(quests():AvailableOn(uiMapId, filters())) do
    local q = sourced.value
    sample = sample or { id = q.id, level = q.level, xp = xpOf(q.id, level) }
    local spell = teaches[q.id] and (api.SpellName(teaches[q.id]) or "a class spell")
    local tag, xp = quests():Tag(q.id), xpOf(q.id, level)
    local label = tostring(q.level or "?") .. suffix(tag) .. (xp > 0 and (" " .. xp .. "xp") or "")
    local starts, places = startsOn(q, uiMapId)
    local tip = lines(q, sourced.rules, xp, tag, spell and ("Teaches " .. spell) or places and ("The middle of " .. places .. " places it is seen"))
    for _, p in ipairs(starts) do
      pins[#pins + 1] = {
        key = string.format("quest:%d:%d:%.3f:%.3f", q.id, uiMapId, p.x, p.y),
        point = p, label = label, title = spell and string.format("%s (teaches %s)", nameOf(q), spell) or nameOf(q),
        lines = tip, provenance = sourced.provenance, noSource = true,
      }
    end
  end
  return pins, sample
end

function QuestPins:TurnInPinsFor(uiMapId)
  local pins = {}
  local level = api.PlayerLevel() or 1
  for _, sourced in ipairs(quests():TurnInsOn(uiMapId)) do
    local q = sourced.value
    local xp = xpOf(q.id, level)
    for _, p in ipairs(q.ends) do
      if p.uiMapId == uiMapId then
        pins[#pins + 1] = {
          key = string.format("turnin:%d:%d:%.3f:%.3f", q.id, uiMapId, p.x, p.y),
          point = p, label = xp > 0 and (xp .. "xp") or "", title = nameOf(q), icon = TURNIN_ICON, provenance = sourced.provenance, noSource = true,
          lines = lines(q, nil, xp, quests():Tag(q.id), "Ready to turn in"),
        }
      end
    end
  end
  return pins
end

function QuestPins:RefreshTurnIns()
  local uiMapId = api.PlayerMapId()
  if not uiMapId then return end
  if not ns.Features:IsOn("questPins") then
    self.turnInCount = nil
    return ns.CombatQueue:Run(function() ns.MapPins:Replace("turnins", {}) end)
  end
  local pins = self:TurnInPinsFor(uiMapId)
  ns.CombatQueue:Run(function()
    local count = ns.MapPins:Replace("turnins", pins)
    if count ~= self.turnInCount then
      self.turnInCount = count
      ns.Journal:Append("turnin-pins", "map:" .. uiMapId, { uiMapId = uiMapId, count = count })
    end
  end)
end

local refreshTurnIns = api.Protect("turnin pins", function() QuestPins:RefreshTurnIns() end)

function QuestPins:Refresh()
  local uiMapId = api.PlayerMapId()
  if not uiMapId then return end
  refreshTurnIns()
  if not ns.Features:IsOn("questPins") then
    return ns.CombatQueue:Run(function()
      ns.MapPins:Replace("quests", {})
      ns.MapPins:Replace("quests:view", {})
    end)
  end
  local pins, sample = self:PinsFor(uiMapId)
  ns.CombatQueue:Run(function()
    local count = ns.MapPins:Replace("quests", pins)
    ns.Journal:Append("quest-pins", "map:" .. uiMapId, { uiMapId = uiMapId, count = count, sample = sample })
  end)
end

function QuestPins:View(uiMapId)
  local other = uiMapId and uiMapId ~= api.PlayerMapId() and api.MapType(uiMapId) == ZONE and ns.Features:IsOn("questPins")
  local pins = other and self:PinsFor(uiMapId) or {}
  ns.CombatQueue:Run(function() ns.MapPins:Replace("quests:view", pins) end)
end

local function refresh() QuestPins:Refresh() end
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "QUEST_ACCEPTED", "QUEST_TURNED_IN", "PLAYER_LEVEL_UP" }) do
  ns.Events:On(event, refresh)
end
for _, key in ipairs({ "questPins", "questXp", "questTrivial", "questRepeatable", "questGroup" }) do ns.Features:OnChange(key, refresh) end

ns.Events:On("QUEST_LOG_UPDATE", function()
  if QuestPins.turnInsQueued then return end
  QuestPins.turnInsQueued = true
  api.After(0.2, function()
    QuestPins.turnInsQueued = false
    refreshTurnIns()
  end)
end)

if api.WatchWorldMap then
  ns.Events:On("PLAYER_LOGIN", function() api.WatchWorldMap(function(uiMapId) QuestPins:View(uiMapId) end) end)
end

ns.QuestPins = QuestPins
ns.Boot:Step("Features\\Quests\\Pins.lua")
