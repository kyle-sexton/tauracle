-- The quests in the log and what is left of them: pins where each open objective's mobs, objects, drops and event
-- areas are (QuestieDB spawns, in the game's objective order), on the zone map and the minimap, gone once the
-- objective is done, for the quests of the route's current and next steps unless questObjectivesAll asks for every
-- quest (Scope); and the index of the NPCs all those objectives need, which the tooltips and nameplates read.
local _, ns = ...

local api = ns.ClientApi

-- The kind of an objective, as a small icon before its tooltip line (the pin itself is a dot): kill, collect, use, go.
local ICON = {
  creature = "Interface\\GossipFrame\\BattleMasterGossipIcon", killcredit = "Interface\\GossipFrame\\BattleMasterGossipIcon",
  item = "Interface\\GossipFrame\\VendorGossipIcon", object = "Interface\\GossipFrame\\BinderGossipIcon",
  event = "Interface\\GossipFrame\\TaxiGossipIcon", extra = "Interface\\GossipFrame\\TaxiGossipIcon",
}
local VERB = { creature = "Kill", killcredit = "Kill", item = "Collect", object = "Use", event = "Go to", extra = "Do" }
-- Dot colours that stand out on the yellow and brown zone maps; no red (danger pins), orange or yellow. Basis: judgment.
local PALETTE = {
  { 0.25, 0.55, 1 }, { 0.1, 0.85, 0.95 }, { 0.2, 0.8, 0.25 }, { 0.7, 0.45, 1 }, { 1, 1, 1 }, { 0, 0.6, 0.55 }, { 1, 0.45, 0.85 },
}

local Objectives = {}

--- The dot colour of a quest's objective pins, { r, g, b }, the same for the quest every time.
function Objectives.Color(questId) return PALETTE[(questId or 0) % #PALETTE + 1] end

-- An objective's tooltip line: its kind's icon, then what it asks.
local function tipLine(o)
  local icon = ICON[o.kind]
  return { (icon and ("|T" .. icon .. ":12|t ") or "") .. Objectives.Text(o), 1, 1, 1 }
end

--- What an objective asks, as the pin and tooltip say it: its own text, else verb, name and count.
function Objectives.Text(o)
  if o.text and o.text ~= "" then return o.text end
  return string.format("%s %s%s", VERB[o.kind] or "Do", o.name or "?", (o.count or 1) > 1 and (" x" .. o.count) or "")
end

--- Every objective still open in the log: { { quest, provenance, index, objective } }, index being the game's.
function Objectives:Open()
  local out = {}
  for _, sourced in ipairs(ns.Facade.Quests:InLog()) do
    local q = sourced.value
    local function add(index, o)
      if index and not api.QuestObjectiveDone(q.id, index) then
        out[#out + 1] = { quest = q, provenance = sourced.provenance, index = index, objective = o }
      end
    end
    for i, o in ipairs(q.objectives or {}) do add(i, o) end
    for _, o in ipairs(q.extraObjectives or {}) do add(o.index, o) end
  end
  return out
end

--- NPC id -> the open objectives that need it (killed, or dropping the item).
function Objectives:ByNpc()
  local out = {}
  for _, open in ipairs(self:Open()) do
    for _, npcId in ipairs(open.objective.npcs or {}) do
      out[npcId] = out[npcId] or {}
      table.insert(out[npcId], open)
    end
  end
  return out
end

--- Which quests get objective pins: { [questId] = true } and "route" for the quests of the route's current and
--- next steps (Route:Window), an empty set while the route data is still loading; nil and "all" for every quest in
--- the log, with the questObjectivesAll switch on or when the route gives no steps (complete mode, no route source).
function Objectives:Scope()
  local route = ns.Facade.Route
  if ns.Features:IsOn("questObjectivesAll") or not route then return nil, "all" end
  if route.Loading and route:Loading() then return {}, "route" end
  local window = route:Window()
  if not window then return nil, "all" end
  local ids = {}
  for _, item in ipairs(window) do
    for _, element in ipairs(item.step.elements) do
      if element.questId then ids[element.questId] = true end
    end
  end
  return ids, "route"
end

local ORIGIN = { own = "where you finished it", seed = "where Next Step players finished it", shared = "where %d players in your group or guild finished it" }

-- An objective with a learned spot (Features/Quests/Spots.lua) gets one pin there instead of its spawn area, on the
-- maps the spot lies on.
local function spotPin(uiMapId, open, tip)
  if not ns.QuestSpots then return nil end
  local spot, origin, senders = ns.QuestSpots:Best(open.quest.id, open.index)
  if not spot then return nil end
  local x, y = api.WorldToMap(spot.inst, spot.x, spot.y, uiMapId)
  if not x then return false end
  local q = open.quest
  local lines = { tip[1], tip[2], { "Learned spot: " .. string.format(ORIGIN[origin], senders or 0), 0.6, 0.8, 1 } }
  return { key = string.format("objective:%d:%d:spot", q.id, open.index), point = { uiMapId = uiMapId, x = x, y = y }, label = "",
    title = q.name, dot = Objectives.Color(q.id), collapse = true, noSource = true, minimap = true, lines = lines,
    provenance = open.provenance, learned = origin }
end

--- The pins of the open objectives on `uiMapId`; with `only` ({ [questId] = true }), only those quests'. An
--- objective with a learned spot shows that one spot (nothing here when the spot is on another map), else every
--- QuestieDB spawn on the map. Each is a dot in its quest's colour whose repeats collapse in a merged tooltip, with no
--- source line there (Refresh journals the sources).
function Objectives:PinsFor(uiMapId, only)
  local pins = {}
  for _, open in ipairs(self:Open()) do
    local q, o = open.quest, open.objective
    local tip = { { q.name }, tipLine(o) }
    local spot = (not only or only[q.id]) and spotPin(uiMapId, open, tip)
    if spot then pins[#pins + 1] = spot end
    if spot == nil and (not only or only[q.id]) then
      for _, p in ipairs(o.points or {}) do
        if p.uiMapId == uiMapId then
          pins[#pins + 1] = {
            key = string.format("objective:%d:%d:%d:%.3f:%.3f", q.id, open.index, uiMapId, p.x, p.y),
            point = p, label = "", title = q.name, dot = Objectives.Color(q.id), collapse = true, noSource = true, minimap = true,
            lines = tip, provenance = open.provenance,
          }
        end
      end
    end
  end
  return pins
end

function Objectives:Refresh()
  local uiMapId = api.PlayerMapId()
  if not uiMapId then return end
  self.byNpc = nil
  local only, scope = self:Scope()
  local pins = ns.Features:IsOn("questObjectives") and self:PinsFor(uiMapId, only) or {}
  local sources, seen = {}, {}
  for _, pin in ipairs(pins) do
    local id = pin.provenance and pin.provenance.sourceId
    if id and not seen[id] then seen[id], sources[#sources + 1] = true, id end
  end
  table.sort(sources)
  ns.CombatQueue:Run(function()
    local count = ns.MapPins:Replace("objectives", pins)
    if count ~= self.count or scope ~= self.scope then
      self.count, self.scope = count, scope
      ns.Journal:Append("objective-pins", "map:" .. uiMapId,
        { uiMapId = uiMapId, count = count, scope = scope, sources = table.concat(sources, ",") })
    end
  end)
end

--- The NPC index, built once per quest log change.
function Objectives:Needing(npcId)
  self.byNpc = self.byNpc or self:ByNpc()
  return self.byNpc[npcId]
end

local refresh = api.Protect("objective pins", function() Objectives:Refresh() end)
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "QUEST_ACCEPTED", "QUEST_REMOVED" }) do
  ns.Events:On(event, refresh)
end
ns.Features:OnChange("questObjectives", refresh)
ns.Features:OnChange("questObjectivesAll", refresh)
-- The route step can move on with no quest event (an xp step); the Route slice loads after this file.
ns.Events:On("PLAYER_LOGIN", function()
  local route = ns.Facade.Route
  if route and route.OnStep then route:OnStep(refresh) end
end)

-- Objective progress arrives in quest log bursts; one redraw per burst.
ns.Events:On("QUEST_LOG_UPDATE", function()
  Objectives.byNpc = nil
  if Objectives.queued then return end
  Objectives.queued = true
  api.After(0.5, function()
    Objectives.queued = false
    refresh()
  end)
end)

ns.QuestObjectives = Objectives
ns.Boot:Step("Features\\Quests\\Objectives.lua")
