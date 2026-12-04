-- Draws the Quests slice on the world map: one pin per quest start the player can take on the player's map, and a
-- turn-in pin where each finished quest in the log is handed in (so the route can highlight a turn-in step). While
-- the world map shows another zone, that zone's quest pins too. A pin's label is the quest level with its tag and,
-- with questXp on, the experience it gives; its tooltip adds the reputation and the quests it leads to.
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

-- The tooltip lines, built when the pin is first hovered.
local function lines(q, r, xp, tag, extra)
  return function()
    local out = { { ns.QuestRules.LevelTag(q.level, tag) .. nameOf(q) } }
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

--- The quest pins for one map (minimap pins never: quest givers are found on the map).
function QuestPins:PinsFor(uiMapId)
  local pins, sample = {}, nil
  local level = api.PlayerLevel() or 1
  -- A quest that teaches a class spell (Features/Training) says so on its pin.
  local training = ns.Facade.Training
  local teaches = training and training:TeachingQuests() or {}
  for _, sourced in ipairs(quests():AvailableOn(uiMapId, filters())) do
    local q = sourced.value
    sample = sample or { id = q.id, level = q.level, xp = xpOf(q.id, level) }
    local spell = teaches[q.id] and (api.SpellName(teaches[q.id]) or "a class spell")
    local tag, xp = quests():Tag(q.id), xpOf(q.id, level)
    local label = tostring(q.level or "?") .. suffix(tag) .. (xp > 0 and (" " .. xp .. "xp") or "")
    local tip = lines(q, sourced.rules, xp, tag, spell and ("Teaches " .. spell))
    for _, p in ipairs(q.starts) do
      if p.uiMapId == uiMapId then
        pins[#pins + 1] = {
          key = string.format("quest:%d:%d:%.3f:%.3f", q.id, uiMapId, p.x, p.y),
          point = p, label = label, title = spell and string.format("%s (teaches %s)", nameOf(q), spell) or nameOf(q),
          lines = tip, provenance = sourced.provenance, noSource = true,
        }
      end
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

-- A turn-in failure (a quest-log call this client lacks) must not stop the quest pins.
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

--- The quest pins of the zone the world map shows, when it is not the player's (nil or the player's map clears them).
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

-- Quest log updates come in bursts; one turn-in redraw per burst.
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
