-- The quests in the log and what is left of them: pins where each open objective's mobs, objects, drops and event
-- areas are (QuestieDB spawns grouped into spots, in the game's objective order), on the zone map and the minimap, gone once the
-- objective is done, for every quest in the log, those off the route's current and next steps dimmed, or with
-- questObjectivesAll off for the route's only (Scope); and the index of the NPCs all those objectives need, which the
-- tooltips and nameplates read.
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

--- What an objective asks, as the pin and tooltip say it: its own text, else verb and name. No amount: QuestieDB has
--- none, and the game's own progress ("2/6") is added by the tooltips from the quest log.
function Objectives.Text(o)
  if o.text and o.text ~= "" then return o.text end
  return string.format("%s %s", VERB[o.kind] or "Do", o.name or "?")
end

local function ask(method, ...)
  local answer = ns.Sources and ns.Sources:Ask("QuestSource", method, ...)
  return answer and answer.value
end

-- QuestRules.ItemSource per item (false: none), kept for one set of sources: the data never changes in a session.
local sources, sourcesFrom = {}, nil
local function itemSource(o)
  if o.kind ~= "item" or not (o.id and ns.QuestRules) then return nil end
  if sourcesFrom ~= ns.Sources then sources, sourcesFrom = {}, ns.Sources end
  if sources[o.id] == nil then
    local function npc(id) return ask("Npc", id) end
    local function rate(id) return ask("DropRate", o.id, id) end
    sources[o.id] = ns.QuestRules.ItemSource(o, npc, rate) or false
  end
  return sources[o.id] or nil
end

-- cmangos creature ranks (QuestieDB npc rank): 1 elite, 2 rare elite, 3 boss, 4 rare.
local RANK = { [1] = "elite", [2] = "rare elite", [3] = "boss", [4] = "rare" }

local function percent(n) return (string.gsub(string.format("%.1f", n), "%.0$", "")) end

-- The point of `rows` on uiMapId nearest (x, y), or the first there without a position, and its row.
local function nearest(rows, uiMapId, x, y)
  local best, row, bestD = nil, nil, math.huge
  for _, r in ipairs(rows) do
    for _, p in ipairs(r.points or {}) do
      if p.uiMapId == uiMapId then
        local d = x and ((p.x - x) ^ 2 + (p.y - y) ^ 2) or 0
        if d < bestD then best, row, bestD = p, r, d end
      end
    end
  end
  return best, row
end

-- "A, B + 3 more": the first two names and how many more.
local function names(list)
  local out = {}
  for i = 1, math.min(2, #list) do out[i] = list[i] end
  return table.concat(out, ", ") .. (#list > 2 and (" + " .. (#list - 2) .. " more") or "")
end

--- Where a collect objective's item comes from (QuestRules.ItemSource), as the tooltips and the step frame say it:
--- { text, brief (a few words for the compact line) }, e.g. "on Dusty Crate at 48.9, 85.3", "drops from Prospector
--- Khazgorm (rare, one spawn) at 47.4, 85.8, 92.5% chance", "random drop from A, B + 2 more, 4-12% chance". The place
--- is the spawn on uiMapId nearest (x, y), when given; the chance only one QuestieDB holds. nil for any other objective.
function Objectives.Where(o, uiMapId, x, y)
  local src = itemSource(o)
  if not src then return nil end
  local function at(rows)
    local p = uiMapId and nearest(rows, uiMapId, x, y)
    return p and string.format(" at %.1f, %.1f", p.x * 100, p.y * 100) or ""
  end
  if src.kind == "object" then
    local _, row = nearest(src.objects, uiMapId, x, y)
    local name = (row or src.objects[1]).name or "?"
    return { text = "on " .. name .. at(src.objects), brief = "on " .. name }
  end
  if src.kind == "npc" then
    local n = src.npcs[1]
    local tags = {}
    if RANK[n.rank or 0] then tags[#tags + 1] = RANK[n.rank] end
    if #(n.points or {}) == 1 then tags[#tags + 1] = "one spawn" end
    local text = "drops from " .. (n.name or "?") .. (#tags > 0 and (" (" .. table.concat(tags, ", ") .. ")") or "") .. at(src.npcs)
    return { text = text .. (n.rate and (", " .. percent(n.rate) .. "% chance") or ""), brief = "from " .. (n.name or "?") }
  end
  local list, low, high = {}, nil, nil
  for _, n in ipairs(src.npcs) do
    list[#list + 1] = n.name or "?"
    if n.rate and low ~= false then low, high = math.min(low or n.rate, n.rate), math.max(high or n.rate, n.rate) else low = false end
  end
  for _, obj in ipairs(src.objects) do list[#list + 1] = obj.name or "?" end
  local chance = low and (", " .. percent(low) .. (high > low and ("-" .. percent(high)) or "") .. "% chance") or ""
  return { text = "random drop from " .. names(list) .. chance, brief = "random drop" }
end

-- An objective's tooltip lines: its kind's icon, then what it asks; for a collect, where the item comes from, shown once
-- however many of its pins merge (MapPins.TooltipLines).
local function tipLines(q, o)
  local icon = ICON[o.kind]
  local lines = { { q.name }, { (icon and ("|T" .. icon .. ":12|t ") or "") .. Objectives.Text(o), 1, 1, 1 } }
  local where = Objectives.Where(o)
  if where then lines[3] = { where.text, 0.7, 0.7, 0.7, once = true } end
  return lines
end

-- A quest log line or an objective's name as words to compare: lower case, without the progress ("Raptor slain: 2/6"
-- -> "raptor").
local function words(text)
  text = string.lower(text or "")
  text = string.gsub(text, "%s*:%s*%d+%s*/%s*%d+%s*$", "")
  text = string.gsub(text, "%s+slain$", "")
  return (string.gsub(text, "^%s*(.-)%s*$", "%1"))
end

--- The game's index of each of `objectives` in the quest log `lines` (api.QuestObjectives): the line that names it
--- (its text or its name), else, in list order, the first index no objective named. The data's order need not be the
--- game's, so its position alone could tie an objective to another's progress.
function Objectives.GameIndexes(objectives, lines)
  local claimed, out = {}, {}
  for i, o in ipairs(objectives) do
    local text, name = o.text and words(o.text), o.name and words(o.name)
    for j, line in ipairs(lines) do
      local said = words(line.text)
      if not claimed[j] and said ~= "" and (said == text or said == name) then
        claimed[j], out[i] = true, j
        break
      end
    end
  end
  local free = 1
  for i in ipairs(objectives) do
    if not out[i] then
      while claimed[free] do free = free + 1 end
      claimed[free], out[i] = true, free
    end
  end
  return out
end

-- The quest log lines of a quest; none where the client cannot read them, which leaves the data's order and is
-- journaled once a session.
local unread = false
local function logLines(questId)
  local ok, lines = pcall(api.QuestObjectives, questId)
  if ok and type(lines) == "table" then return lines end
  if not unread and ns.Journal then
    unread = true
    ns.Journal:Append("quest-log-unread", "quest:" .. questId, { error = tostring(lines) })
  end
  return {}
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
    local objectives = q.objectives or {}
    local indexes = Objectives.GameIndexes(objectives, #objectives > 0 and logLines(q.id) or {})
    for i, o in ipairs(objectives) do add(indexes[i], o) end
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

--- Which quests get objective pins: the route's, { [questId] = true } for the quests of the route's current and next
--- steps (Route:Window), an empty set while the route data is still loading; and the scope, "all" (the
--- questObjectivesAll switch, on by default) for every quest in the log with those off the route dimmed, "route" for
--- the route's only. nil and "all" when the route gives no steps (complete mode, no route source): every quest, none
--- dimmed.
function Objectives:Scope()
  local route = ns.Facade.Route
  if not route then return nil, "all" end
  local scope = ns.Features:IsOn("questObjectivesAll") and "all" or "route"
  if route.Loading and route:Loading() then return {}, scope end
  local window = route:Window()
  if not window then return nil, "all" end
  local ids = {}
  for _, item in ipairs(window) do
    for _, element in ipairs(item.step.elements) do
      if element.questId then ids[element.questId] = true end
    end
  end
  return ids, scope
end

local ORIGIN = { own = "where you finished it", seed = "where Next Step players finished it" }

-- The tooltip lines saying where a learned spot came from; a shared one adds what a right-click offers.
local function originLines(spot, origin, senders)
  local names = spot.senders or {}
  if origin == "unverified" then
    return { { "Unverified: shared by " .. table.concat(names, ", "), 0.7, 0.7, 0.7 },
      { "Right-click: Seen it, Wrong spot", 0.5, 0.5, 0.5 } }
  end
  if origin == "shared" then
    local text = (senders or 0) >= 2 and string.format("where %d players in your group or guild finished it", senders)
      or string.format("where %s finished it, checked by you", names[1] or "?")
    return { { "Learned spot: " .. text, 0.6, 0.8, 1 }, { "Right-click: Wrong spot", 0.5, 0.5, 0.5 } }
  end
  return { { "Learned spot: " .. ORIGIN[origin], 0.6, 0.8, 1 } }
end

--- Shows the "Seen it" confirm (Display/Dialog.lua Ask); specs replace it with an answer.
function Objectives.confirm(text, yes, onAnswer)
  ns.Dialog.Ask("TauracleSpotSeen", "Seen this spot?", text, yes, onAnswer)
end

local function here()
  local x, y, inst = api.PlayerWorldPosition()
  return x and { x = x, y = y, inst = inst } or nil
end

--- "Seen it" on objective `index` of `questId`: verifies its shared spot when the player stands within the agree
--- radius of it. Returns whether it did.
function Objectives:SeenSpot(questId, index)
  local key = ns.QuestSpots.Key(questId, index)
  local seen = ns.QuestShare:Seen(key, here())
  ns.Journal:Append("spot-seen", key, { verified = seen })
  if seen then self:Refresh() end
  return seen
end

--- "Wrong spot" on objective `index` of `questId`: hides its shared spot for the player and sends the dispute.
--- Returns the dispute, nil when no shared spot shows.
function Objectives:WrongSpot(questId, index)
  local dispute = ns.QuestShare:Wrong(questId, index, api.PlayerName())
  if not dispute then return nil end
  ns.Journal:Append("spot-disputed", ns.QuestSpots.Key(questId, index), { inst = dispute.inst, x = dispute.x, y = dispute.y })
  if ns.QuestSync then ns.QuestSync:Offer(dispute) end
  self:Refresh()
  return dispute
end

--- The right-click choices on a shared spot's pin, read at the click ({ text, run }): "Seen it" (after a confirm) on
--- an unverified spot while the player stands within the agree radius and is out of combat, then "Wrong spot".
function Objectives:SpotMenu(questId, index)
  local spot = ns.QuestShare and ns.QuestShare:Spot(ns.QuestSpots.Key(questId, index))
  if not spot then return {} end
  local items = {}
  if not spot.verified and not api.InCombat() and ns.QuestShare.CanSee(spot, here()) then
    items[#items + 1] = { text = "Seen it", run = function()
      Objectives.confirm("Mark this shared spot as seen here? It shows as verified for you from now on.", "Seen it",
        function(yes) if yes then Objectives:SeenSpot(questId, index) end end)
    end }
  end
  items[#items + 1] = { text = "Wrong spot", run = function() Objectives:WrongSpot(questId, index) end }
  return items
end

-- An objective with a learned spot (Features/Quests/Spots.lua) gets one pin there instead of its spawn area, on the
-- maps the spot lies on; one sender's unverified shared spot shows dimmed. A shared spot's pin has a right-click menu.
local function spotPin(uiMapId, open, tip)
  if not ns.QuestSpots then return nil end
  local spot, origin, senders = ns.QuestSpots:Best(open.quest.id, open.index, true)
  if not spot then return nil end
  local x, y = api.WorldToMap(spot.inst, spot.x, spot.y, uiMapId)
  if not x then return false end
  local q = open.quest
  local lines = {}
  for i, line in ipairs(tip) do lines[i] = line end
  for _, line in ipairs(originLines(spot, origin, senders)) do lines[#lines + 1] = line end
  local shared = origin == "shared" or origin == "unverified"
  return { key = string.format("objective:%d:%d:spot", q.id, open.index), point = { uiMapId = uiMapId, x = x, y = y }, label = "",
    title = q.name, dot = Objectives.Color(q.id), collapse = true, noSource = true, minimap = true, lines = lines,
    provenance = open.provenance, learned = origin, dim = origin == "unverified" or nil,
    menu = shared and function() return Objectives:SpotMenu(q.id, open.index) end or nil }
end

-- Map units (a twentieth of the map's width); on The Barrens it groups the 3372 QuestieDB objective spawns of
-- data/quests/1413.json into 470 spots. Basis: that measurement.
Objectives.CLUSTER_RADIUS = 0.05

--- `points` (MapPoints on one map) grouped into spots: each point joins the first spot whose first point lies within
--- `radius`, else starts one. Returns { { uiMapId, x, y (the centre of its points), n (how many), points (them) } } in
--- input order.
function Objectives.Cluster(points, radius)
  local spots = {}
  for _, p in ipairs(points) do
    local spot
    for _, s in ipairs(spots) do
      if (s.sx - p.x) ^ 2 + (s.sy - p.y) ^ 2 <= radius * radius then spot = s break end
    end
    if spot then
      spot.n, spot.tx, spot.ty = spot.n + 1, spot.tx + p.x, spot.ty + p.y
      spot.points[spot.n] = p
    else
      spots[#spots + 1] = { uiMapId = p.uiMapId, sx = p.x, sy = p.y, tx = p.x, ty = p.y, n = 1, points = { p } }
    end
  end
  local out = {}
  for i, s in ipairs(spots) do out[i] = { uiMapId = s.uiMapId, x = s.tx / s.n, y = s.ty / s.n, n = s.n, points = s.points } end
  return out
end

-- The tooltip of a spot covering `n` spawns: the objective's line says how many.
local function spotTip(tip, n)
  if n < 2 then return tip end
  local lines = {}
  for i, line in ipairs(tip) do lines[i] = line end
  local line = tip[2]
  lines[2] = { string.format("%s (%d spawns)", line[1], n), line[2], line[3], line[4] }
  return lines
end

--- The pins of the open objectives on `uiMapId`; with `only` ({ [questId] = true }, the route's), only those quests',
--- unless `scope` is "all": then every quest's, those not in `only` dimmed and marked offRoute, after the route's so a
--- merged pin holding a route quest's spot is a route one (MapPins draws the first in front). An objective with a
--- learned spot shows that one spot (nothing here when the spot is on another map), else its QuestieDB spawns on the
--- map grouped into spots (Cluster). Each is a dot in its quest's colour whose repeats collapse in a merged tooltip
--- (Refresh journals the sources).
function Objectives:PinsFor(uiMapId, only, scope)
  local route, other = {}, {}
  for _, open in ipairs(self:Open()) do
    local q, o = open.quest, open.objective
    local offRoute = (only and not only[q.id]) or nil
    if not offRoute or scope == "all" then
      local pins = offRoute and other or route
      local tip = tipLines(q, o)
      local spot = spotPin(uiMapId, open, tip)
      if spot then
        spot.dim, spot.offRoute = spot.dim or offRoute, offRoute
        pins[#pins + 1] = spot
      end
      if spot == nil then
        local here = {}
        for _, p in ipairs(o.points or {}) do
          if p.uiMapId == uiMapId then here[#here + 1] = p end
        end
        for _, c in ipairs(Objectives.Cluster(here, Objectives.CLUSTER_RADIUS)) do
          pins[#pins + 1] = {
            key = string.format("objective:%d:%d:%d:%.3f:%.3f", q.id, open.index, uiMapId, c.x, c.y),
            point = { uiMapId = uiMapId, x = c.x, y = c.y }, label = "", title = q.name, dot = Objectives.Color(q.id),
            collapse = true, noSource = true, minimap = true, lines = spotTip(tip, c.n), provenance = open.provenance,
            dim = offRoute, offRoute = offRoute,
          }
        end
      end
    end
  end
  for _, pin in ipairs(other) do route[#route + 1] = pin end
  return route
end

function Objectives:Refresh()
  local uiMapId = api.PlayerMapId()
  if not uiMapId then return end
  self.byNpc = nil
  local only, scope = self:Scope()
  local pins = ns.Features:IsOn("questObjectives") and self:PinsFor(uiMapId, only, scope) or {}
  -- Dimmed counts each key once, as MapPins:Replace counts the pins.
  local sources, seen, keys, dimmed = {}, {}, {}, 0
  for _, pin in ipairs(pins) do
    local id = pin.provenance and pin.provenance.sourceId
    if id and not seen[id] then seen[id], sources[#sources + 1] = true, id end
    if pin.offRoute and not keys[pin.key] then dimmed = dimmed + 1 end
    keys[pin.key] = true
  end
  table.sort(sources)
  ns.CombatQueue:Run(function()
    local count = ns.MapPins:Replace("objectives", pins)
    local shown = ns.MapPins:Shown("objectives")
    if count ~= self.count or scope ~= self.scope or dimmed ~= self.dimmed or shown ~= self.shown or uiMapId ~= self.mapId then
      self.count, self.scope, self.dimmed, self.shown = count, scope, dimmed, shown
      self.mapId, self.sources = uiMapId, table.concat(sources, ",")
      self:Journal()
    end
  end)
end

--- One objective-pins entry: the pins drawn on the player's map, how many dimmed, and how many show on the world map
--- (shown, 0 while it is closed; CheckShown counts again when it opens on that map).
function Objectives:Journal()
  ns.Journal:Append("objective-pins", "map:" .. self.mapId, { uiMapId = self.mapId, count = self.count,
    dimmed = self.dimmed, scope = self.scope, sources = self.sources, shown = self.shown })
end

--- The world map shows `uiMapId` (nil: it closed): on the map the pins were drawn for, journals how many of them show
--- when that differs from the last count.
function Objectives:CheckShown(uiMapId)
  if not uiMapId or uiMapId ~= self.mapId then return end
  local shown = ns.MapPins:Shown("objectives")
  if shown == self.shown then return end
  self.shown = shown
  self:Journal()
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
  -- HereBeDragons places the pins as the map opens; count them a moment later.
  if api.WatchWorldMap then
    local check = api.Protect("objective pins shown", function(uiMapId) Objectives:CheckShown(uiMapId) end)
    api.WatchWorldMap(function(uiMapId) api.After(0.5, function() check(uiMapId) end) end)
  end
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
