local _, ns = ...

local api = ns.ClientApi

local Helpers = {}

Helpers.MACRO = "TAUR_Target"
Helpers.ICON = "Ability_Hunter_SniperShot"
Helpers.MACRO_LIMIT = 255
local HEARTHSTONE = 6948

local function hearthTakesPlayerThere(text)
  local automation, bound = ns.Facade.Automation, api.BindLocation()
  if not (automation and automation.NamesPlace(text, bound) and api.HearthReady()) then return false end
  return not (automation.SamePlace(bound, api.ZoneText()) or automation.SamePlace(bound, api.SubZoneText()))
end

--- The current route step's item: the `.use` item in the bags, else the hearthstone on a hearth step; then the line's
--- text and the step's quest, for the bar's tooltip.
function Helpers.ButtonItem(window, ctx, count)
  local hearth
  for _, item in ipairs(window or {}) do
    if item.part == 1 then
      local questId
      for _, element in ipairs(item.step.elements) do
        if element.questId and not questId and ns.RouteFilter.Applies(element.filter, ctx) then
          questId = element.questId
        end
      end
      for _, element in ipairs(item.step.elements) do
        if ns.RouteFilter.Applies(element.filter, ctx) then
          if element.kind == "use" and count(element.itemId) > 0 then return element.itemId, element.text, questId end
          if element.kind == "hs" then hearth = hearth or element end
        end
      end
    end
  end
  if hearth and count(HEARTHSTONE) > 0 and hearthTakesPlayerThere(hearth.text) then return HEARTHSTONE, hearth.text end
  return nil
end

--- How far each quest's nearest open objective is from the player: { [questId] = squared map distance }, counting only
--- objective points on the player's map (`open` as QuestObjectives:Open returns it).
function Helpers.Distances(open, uiMapId, x, y)
  local out = {}
  if not (uiMapId and x and y) then return out end
  for _, o in ipairs(open or {}) do
    local id = o.quest and o.quest.id
    for _, p in ipairs(id and o.objective and o.objective.points or {}) do
      if p.uiMapId == uiMapId then
        local d = (p.x - x) ^ 2 + (p.y - y) ^ 2
        if not out[id] or d < out[id] then out[id] = d end
      end
    end
  end
  return out
end

--- The bags' usable quest items in bar order, cut to `input.limit`, then how many there were before the cut. Each
--- { itemId, questId, title, role, text }: role "route" for the route step's item (always first), "source",
--- "objective" or "spell" for an item QuestieDB ties to a quest in the log and the client gives a use spell, "log" for
--- the quest log's own usable item, "start" for an item that starts a quest not yet done or taken (no use spell
--- needed: using it opens the quest). Quest items come by their quest's nearest open objective, then log order, then
--- quest starters. A `special` item of a quest in `tracker` (api.TrackerQuests: it has a tracker button) stays off unless
--- `showTracked`, the route's never. `input`: { bag, log, special = api.QuestLogSpecialItems(), tracker, route?, questItems,
--- startQuest(itemId), questName(questId), completed(questId), distance(questId), hidden, showTracked, limit }.
function Helpers.QuestItems(input)
  local bag, inLog, logOrder, tracked = {}, {}, {}, {}
  for _, b in ipairs(input.bag or {}) do
    bag[b.id] = b
  end
  for i, q in ipairs(input.log or {}) do
    inLog[q.id], logOrder[q.id] = q, i
  end
  if not input.showTracked then
    for questId, itemId in pairs(input.special or {}) do
      if input.tracker and input.tracker[questId] then tracked[itemId] = true end
    end
  end
  local hidden, list, picked = input.hidden or {}, {}, {}
  local function add(itemId, questId, role, text)
    if picked[itemId] or hidden[tostring(itemId)] or (role ~= "route" and tracked[itemId]) then return end
    picked[itemId] = true
    local q = questId and inLog[questId]
    local distance = q and input.distance and input.distance(questId) or nil
    local title = q and q.title or (questId and input.questName and input.questName(questId)) or nil
    local rank = role == "route" and 0 or role == "start" and 3 or distance and 1 or 2
    list[#list + 1] = {
      itemId = itemId,
      questId = questId,
      title = title,
      role = role,
      text = text,
      rank = rank,
      distance = distance,
      order = logOrder[questId] or 0,
    }
  end
  local route = input.route
  if route and route.itemId then add(route.itemId, route.questId, "route", route.text) end
  for _, q in ipairs(input.log or {}) do
    if not q.complete then
      for _, item in ipairs(input.questItems and input.questItems(q.id) or {}) do
        local b = bag[item.itemId]
        if b and b.spell then add(item.itemId, q.id, item.role) end
      end
    end
    local special = input.special and input.special[q.id]
    if special and bag[special] then add(special, q.id, "log") end
  end
  for _, b in ipairs(input.bag or {}) do
    local q = b.questId and b.active and inLog[b.questId]
    if q and not q.complete and b.spell then add(b.id, b.questId, "objective") end
  end
  for _, b in ipairs(input.bag or {}) do
    local questId = b.questId
    if questId and b.active then
      questId = nil
    elseif not questId and input.startQuest then
      questId = input.startQuest(b.id)
    end
    if questId and not inLog[questId] and not (input.completed and input.completed(questId)) then
      add(b.id, questId, "start")
    end
  end
  table.sort(list, function(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    if a.distance and b.distance and a.distance ~= b.distance then return a.distance < b.distance end
    if a.order ~= b.order then return a.order < b.order end
    return a.itemId < b.itemId
  end)
  local total = #list
  for i = total, (input.limit or 4) + 1, -1 do
    list[i] = nil
  end
  return list, total
end

local DO = {
  source = "The quest gave you this: click it where the objective is.",
  objective = "Click it to use it for the objective.",
  spell = "Click it to cast what the objective asks for.",
  log = "The quest log names it as this quest's item: click it where the objective is.",
}

--- The lines under a bar button's item tooltip: the quest it is for and what to do, the quest log's open objectives
--- (`todo`), and how to hide it.
function Helpers.TipLines(entry, todo)
  local lines = {}
  if entry.role == "start" then
    lines[1] = "Tauracle: click it to start " .. (entry.title and ("the quest " .. entry.title) or "its quest") .. "."
  else
    if entry.title then lines[#lines + 1] = "Tauracle: for " .. entry.title .. "." end
    if entry.role == "route" then lines[#lines + 1] = "Route step: " .. (entry.text or "use it now.") end
    if DO[entry.role] then lines[#lines + 1] = DO[entry.role] end
    if todo and #todo > 0 then lines[#lines + 1] = "Still to do: " .. table.concat(todo, "; ") end
  end
  lines[#lines + 1] = "Right-click: hide it from this bar. Turn the bar off on the Now tab or in Settings, Automation."
  return lines
end

local function aimedFirst(names, window, aimOf)
  for _, item in ipairs(window) do
    local aim = item.part == 1 and aimOf(item.step) or nil
    for i, name in ipairs(aim and aim.name and aim.mode ~= "loop" and names or {}) do
      if name == aim.name then
        table.insert(names, 1, table.remove(names, i))
        return
      end
    end
  end
end

function Helpers.MacroBody(window, ctx, aimOf)
  local names, seen = {}, {}
  for _, item in ipairs(window or {}) do
    if item.part == 1 then
      for _, element in ipairs(item.step.elements) do
        if
          element.kind == "target"
          and element.name
          and not seen[element.name]
          and ns.RouteFilter.Applies(element.filter, ctx)
        then
          seen[element.name] = true
          names[#names + 1] = element.name
        end
      end
    end
  end
  if #names == 0 and aimOf then
    for _, item in ipairs(window or {}) do
      local aim = item.part == 1 and aimOf(item.step) or nil
      if aim and aim.name and aim.mode ~= "loop" and not seen[aim.name] then
        seen[aim.name] = true
        names[#names + 1] = aim.name
      end
    end
  end
  if #names > 1 and aimOf then aimedFirst(names, window, aimOf) end
  local lines, size = {}, 0
  for _, name in ipairs(names) do
    local line = "/targetexact " .. name
    local grown = size + #line + (#lines > 0 and 1 or 0)
    if grown > Helpers.MACRO_LIMIT then break end
    table.insert(lines, 1, line)
    size = grown
  end
  return table.concat(lines, "\n")
end

local SIZE, GAP, SIDE_GAP = 36, 4, 12

function Helpers.Width(count) return count * SIZE + math.max(count - 1, 0) * GAP end

function Helpers.Layout(step, half, width)
  local x = step.right + SIDE_GAP
  if half and x + width > half then x = step.left - SIDE_GAP - width end
  return x, step.top
end

function Helpers:Place()
  local f, line = self.bar, ns.RouteLine
  if not (f and line and line.Rect) or f:IsUserPlaced() or api.InCombat() then return end
  local parent = api.Global("UIParent")
  local w = parent.GetWidth and parent:GetWidth()
  local x, y = Helpers.Layout(line:Rect(parent), w and w / 2, f:GetWidth() or SIZE)
  f:ClearAllPoints()
  f:SetPoint("TOPLEFT", parent, "TOP", x, y)
  local spot = x .. "," .. y
  if spot ~= self.spot then
    self.spot = spot
    ns.Journal:Append("helper", "item-bar-place", { x = x, y = y })
  end
end

local function bar()
  if Helpers.bar then return Helpers.bar end
  local f = api.CreateFrame("Frame", "TauracleQuestItemBar", api.Global("UIParent"))
  f:SetSize(SIZE, SIZE)
  f:SetMovable(true)
  f:SetClampedToScreen(true)
  f:Hide()
  Helpers.bar, Helpers.buttons = f, {}
  Helpers:Place()
  return f
end

local function objectivesLeft(questId)
  local out = {}
  for _, o in ipairs(questId and api.QuestObjectives(questId) or {}) do
    if not o.finished and o.text and o.text ~= "" then out[#out + 1] = o.text end
  end
  return out
end

-- Button 1 keeps the old single button's name, so a /click TauracleQuestItemButton macro or binding still works.
local function button(i)
  local f = bar()
  if Helpers.buttons[i] then return Helpers.buttons[i] end
  local b = api.CreateFrame(
    "Button",
    i == 1 and "TauracleQuestItemButton" or ("TauracleQuestItemButton" .. i),
    f,
    "SecureActionButtonTemplate"
  )
  b:SetSize(SIZE, SIZE)
  b:SetMovable(true)
  b:SetUserPlaced(false)
  b:ClearAllPoints()
  b:SetPoint("LEFT", f, "LEFT", (i - 1) * (SIZE + GAP), 0)
  b:RegisterForClicks("AnyUp", "AnyDown")
  b:RegisterForDrag("LeftButton")
  b:SetScript("OnDragStart", function()
    if not api.InCombat() then f:StartMoving() end
  end)
  b:SetScript("OnDragStop", function() f:StopMovingOrSizing() end)
  b:SetScript("OnEnter", function(self)
    local entry = self.entry
    if entry then api.ShowItemTooltip(self, entry.itemId, Helpers.TipLines(entry, objectivesLeft(entry.questId))) end
  end)
  b:SetScript("OnLeave", function() api.HideTooltip() end)
  b:SetScript("PostClick", function(self, mouse)
    if mouse == "RightButton" and self.entry then Helpers:HideItem(self.entry.itemId) end
  end)
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetAllPoints()
  b:Hide()
  Helpers.buttons[i] = b
  return b
end

function Helpers.Key(list)
  local parts = {}
  for i, entry in ipairs(list) do
    parts[i] = entry.itemId .. ":" .. tostring(entry.questId) .. ":" .. entry.role
  end
  return table.concat(parts, ",")
end

--- Puts `list` (QuestItems' entries) on the bar's secure buttons, left to right, and hides the bar when it is empty.
--- Only the left button uses the item ("type1"): a right-click resolves to no action and hides the item instead.
function Helpers:ShowItems(list)
  if api.InCombat() then return false end
  local f = bar()
  for i, entry in ipairs(list) do
    local b = button(i)
    b:SetAttribute("type1", "item")
    b:SetAttribute("item", "item:" .. entry.itemId)
    b.icon:SetTexture(api.ItemIcon(entry.itemId))
    b.entry = entry
    b:Show()
  end
  for i = #list + 1, #self.buttons do
    self.buttons[i].entry = nil
    self.buttons[i]:Hide()
  end
  if #list > 0 then
    f:SetWidth(Helpers.Width(#list))
    self:Place()
    f:Show()
  else
    f:Hide()
  end
  self.shownKey = Helpers.Key(list)
  local items = {}
  for i, entry in ipairs(list) do
    items[i] = entry.itemId
  end
  ns.Journal:Append("helper", "item-bar", { items = items })
  local window = ns.Facade.Window
  if window and window.tab == "now" then window:Refresh() end
  return true
end

Helpers.HIDDEN, Helpers.SIZE_KEY, Helpers.TRACKED = "questItemBar.hidden", "questItemBarSize", "questItemBarTracked"

function Helpers:HideItem(itemId)
  local hidden = {}
  for k, v in pairs(ns.Settings:Get(Helpers.HIDDEN) or {}) do
    hidden[k] = v
  end
  hidden[tostring(itemId)] = true
  ns.Settings:Set(Helpers.HIDDEN, hidden)
  ns.Journal:Append("helper", "item-hidden", { item = itemId })
end

local function ask(method, ...)
  local answer = ns.Sources and ns.Sources:Ask("QuestSource", method, ...)
  return answer and answer.value
end

function Helpers:BarInput(route)
  local objectives = ns.QuestObjectives
  local open = objectives and api.Protect("QuestItemDistance", function() return objectives:Open() end)() or {}
  local distances = Helpers.Distances(open, api.PlayerMapPosition())
  local special, specialQuests = api.QuestLogSpecialItems(), {}
  for questId in pairs(special) do
    specialQuests[#specialQuests + 1] = questId
  end
  return {
    bag = api.BagItems(),
    log = api.QuestLogEntries(),
    special = special,
    tracker = api.TrackerQuests(specialQuests),
    route = route,
    questItems = function(id) return ask("QuestItems", id) end,
    startQuest = function(id) return ask("ItemStartsQuest", id) end,
    questName = function(id) return ask("QuestName", id) end,
    completed = api.IsQuestCompleted,
    distance = function(id) return distances[id] end,
    hidden = ns.Settings:Get(Helpers.HIDDEN) or {},
    showTracked = ns.Features:IsOn(Helpers.TRACKED),
    limit = tonumber(ns.Settings:Get(Helpers.SIZE_KEY)) or 4,
  }
end

local WHERE = "right of the step frame unless you dragged it"

--- The Now tab's line about the bar: what it shows and where it is, or that it is off and where to turn it on.
function Helpers.NowLines(on, list, total, nameOf)
  if not on then return { "Quest item bar: off. Turn it on below or in Settings, Automation, Quest item bar." } end
  if #list == 0 then
    return {
      "Quest item bar ("
        .. WHERE
        .. "): hidden until a usable quest item the quest tracker does not show is in your bags.",
    }
  end
  local names = {}
  for i, entry in ipairs(list) do
    local why = entry.role == "route" and "route step"
      or entry.role == "start" and ("starts " .. (entry.title or "a quest"))
      or entry.title
      or "quest"
    names[i] = (nameOf(entry.itemId) or ("item " .. entry.itemId)) .. " (" .. why .. ")"
  end
  local line = "Quest item bar (" .. WHERE .. "): " .. table.concat(names, ", ") .. "."
  if total > #list then
    line = line .. " " .. (total - #list) .. " more do not fit: raise Quest item bar buttons in Settings, Automation."
  end
  return { line }
end

function Helpers:NowSections()
  local on = ns.Features:IsOn("questItemButton")
  local lines = Helpers.NowLines(
    on,
    self.list or {},
    self.total or 0,
    function(id) return api.ItemName("item:" .. id) end
  )
  local switch = {
    label = on and "Turn off quest item bar" or "Turn on quest item bar",
    run = function() ns.Features:Set("questItemButton", not on) end,
  }
  return { { title = "Quest items", lines = lines, actions = { switch } } }
end

function Helpers:WriteMacro(body)
  if api.InCombat() then return false end
  local macros, existing = api.Macros(), nil
  for _, m in ipairs(macros.list) do
    if m.name == self.MACRO then existing = m end
  end
  if existing and existing.body == body then
    self.body = body
    return true
  end
  local ok
  if existing then
    ok = api.EditMacro(self.MACRO, body, self.ICON)
  elseif macros.free > 0 and body ~= "" then
    ok = api.CreateMacro(self.MACRO, body, self.ICON)
  end
  if ok then
    self.body = body
    local count = body == "" and 0 or select(2, string.gsub(body, "\n", "")) + 1
    ns.Journal:Append("helper", "target-macro", { targets = count, created = existing == nil })
  end
  return ok == true
end

function Helpers:Refresh()
  local window, ctx
  if ns.Facade.Route then
    window, ctx = ns.Facade.Route:Window()
  end
  local list, total = {}, 0
  if ns.Features:IsOn("questItemButton") then
    local itemId, text, questId = Helpers.ButtonItem(window, ctx, api.ItemCount)
    local route = itemId and { itemId = itemId, text = text, questId = questId } or nil
    local input = api.Protect("QuestItemBar", function() return Helpers:BarInput(route) end)()
    list, total = Helpers.QuestItems(input or { route = route, limit = tonumber(ns.Settings:Get(Helpers.SIZE_KEY)) })
  end
  self.list, self.total = list, total
  local key = Helpers.Key(list)
  local route = ns.Facade.Route
  local aimOf = route and route.Aim and api.Protect("TargetMacroAim", function(step) return route:Aim(step, ctx) end)
    or nil
  local body = ns.Features:IsOn("targetMacro") and Helpers.MacroBody(window, ctx, aimOf) or nil
  ns.CombatQueue:Run(function()
    if key ~= Helpers.shownKey then Helpers:ShowItems(list) end
    if body and body ~= "" and body ~= Helpers.body then Helpers:WriteMacro(body) end
  end)
end

function Helpers:Schedule()
  if self.scheduled then return end
  self.scheduled = true
  api.After(0.3, function()
    Helpers.scheduled = false
    Helpers:Refresh()
  end)
end

local function schedule() Helpers:Schedule() end
for _, event in ipairs({
  "PLAYER_ENTERING_WORLD",
  "ZONE_CHANGED_NEW_AREA",
  "ZONE_CHANGED",
  "ZONE_CHANGED_INDOORS",
  "QUEST_ACCEPTED",
  "QUEST_REMOVED",
  "QUEST_TURNED_IN",
  "QUEST_LOG_UPDATE",
  "PLAYER_LEVEL_UP",
  "GET_ITEM_INFO_RECEIVED",
  "PLAYER_XP_UPDATE",
  "BAG_UPDATE_DELAYED",
  "PLAYER_REGEN_ENABLED",
  "HEARTHSTONE_BOUND",
}) do
  ns.Events:On(event, schedule)
end
ns.Features:OnChange("questItemButton", schedule)
ns.Features:OnChange("targetMacro", schedule)
ns.Settings:OnChange(Helpers.HIDDEN, schedule)
ns.Settings:OnChange(Helpers.SIZE_KEY, schedule)
ns.Settings:OnChange(Helpers.TRACKED, schedule)
local function place()
  ns.CombatQueue:Run(function() Helpers:Place() end)
end
if ns.RouteLine and ns.RouteLine.OnPlace then ns.RouteLine:OnPlace(place) end
ns.Events:On("UI_SCALE_CHANGED", place)
ns.Events:On("DISPLAY_SIZE_CHANGED", place)
ns.Events:On("PLAYER_LOGIN", function()
  local window = ns.Facade.Window
  if window then window:Extend("now", function() return Helpers:NowSections() end) end
end)

ns.Facade:Register("Helpers", Helpers)
ns.Boot:Step("Features\\Automation\\Helpers.lua")
