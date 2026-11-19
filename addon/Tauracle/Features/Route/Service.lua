-- Route slice: the next step of the leveling route (level-fast mode), shown in the route line, with the
-- step's quest pin highlighted. It advances on quest, level and zone events. Mode and safe come from the
-- character's choice (Kernel/Plan): "complete" mode turns the route off; safe follows the survival route
-- and shows its warnings. Port: RouteSource (Features/Route/Port.lua).
local _, ns = ...

local api = ns.ClientApi

local turnedIn, levelUp = {}, nil

-- The game as the route rules read it. A quest turned in this session counts as done at once, and the level
-- from PLAYER_LEVEL_UP before UnitLevel has caught up.
local state = {
  Done = function(_, q) return turnedIn[q] == true or api.IsQuestCompleted(q) end,
  InLog = function(_, q) return not turnedIn[q] and api.IsQuestInLog(q) end,
  Complete = function(_, q) return api.IsQuestComplete(q) end,
  Objective = function(_, q, i) return api.QuestObjectiveDone(q, i) end,
  Level = function() return math.max(levelUp or 0, api.PlayerLevel() or 1) end,
  Xp = function() return api.PlayerXP() end,
}

local Route = {}

--- RouteContext for the logged-in character.
function Route:Context()
  local safe = ns.Plan:Safe()
  return {
    class = api.PlayerClass(), race = api.PlayerRaceFile(), faction = api.PlayerFaction(), level = state:Level(),
    game = "FOREVER", gender = api.PlayerGender(), locale = api.Locale(),
    mode = ns.Plan:Mode(), safe = safe, variant = safe and "survival" or "standard",
  }
end

--- Sourced<RouteStep>?: the step to do now; nil when the route is off, no source answers, or the route ends.
function Route:Current()
  local ctx = self:Context()
  if ctx.mode == "complete" or not ns.Sources then return nil end
  local answer = ns.Sources:Ask("RouteSource", "StepsFor", ctx)
  if not answer then return nil end
  local step, position = ns.RoutePort.Current(answer.value, ctx, state)
  if not step then return nil end
  return { value = step, position = position, provenance = answer.provenance }
end

function Route:Point(step) return (ns.RoutePort.MapPoint(step.point, api.MapPosFromWorld)) end

--- What the route line shows for a step: its text with the open quest texts, where it is, and in safe mode
--- the step's warnings.
function Route:View(step, safe)
  local ctx, parts = self:Context(), {}
  if step.text then parts[1] = step.text end
  local quests = {}
  for _, element in ipairs(step.elements) do
    if element.text and ns.RoutePort.Element(element, ctx, state) == "open" then quests[#quests + 1] = element.text end
  end
  if #quests > 0 then parts[#parts + 1] = table.concat(quests, ", ") end
  local view = { text = #parts > 0 and table.concat(parts, " - ") or "Next route step" }
  local point = self:Point(step)
  if point then
    view.where = string.format("%s %.1f, %.1f", api.MapName(point.uiMapId) or ("map " .. point.uiMapId), point.x * 100, point.y * 100)
  end
  if safe and #step.warnings > 0 then view.careful = step.warnings end
  return view
end

local function questIds(step)
  local ids, seen = {}, {}
  for _, element in ipairs(step.elements) do
    local q = element.questId
    if q and not seen[q] then
      seen[q] = true
      ids[#ids + 1] = q
    end
  end
  return ids
end

--- Recomputes the step; on a change it journals the step, redraws the line and moves the pin highlight.
function Route:Refresh()
  local current = self:Current()
  local id = current and current.value.id or nil
  if id == self.lastId then return current end
  self.lastId = id
  local view, highlight
  if current then
    local step, ctx = current.value, self:Context()
    local uiMapId, x, y = api.PlayerMapPosition()
    ns.Journal:Append("route-step", step.id, {
      guide = step.guide, index = step.index, variant = step.variant, level = ctx.level, quests = questIds(step),
      text = step.text, source = current.provenance.sourceId, uiMapId = uiMapId, x = x, y = y,
    })
    view = self:View(step, ctx.safe)
    highlight = ns.RoutePort.Highlight(step, ctx, state)
  end
  ns.RouteLine:Show(view)
  self.highlight = highlight
  if not self.highlightQueued then
    self.highlightQueued = true
    ns.CombatQueue:Run(function()
      Route.highlightQueued = false
      ns.MapPins:Highlight(Route.highlight)
    end)
  end
  return current
end

-- Quest log updates come in bursts; one refresh per burst.
function Route:Schedule()
  if self.scheduled then return end
  self.scheduled = true
  api.After(0.2, function()
    Route.scheduled = false
    Route:Refresh()
  end)
end

local function schedule() Route:Schedule() end
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_LOG_UPDATE", "PLAYER_XP_UPDATE" }) do
  ns.Events:On(event, schedule)
end
ns.Events:On("QUEST_TURNED_IN", function(questId)
  if questId then turnedIn[questId] = true end
  schedule()
end)
ns.Events:On("PLAYER_LEVEL_UP", function(level)
  levelUp = tonumber(level)
  schedule()
end)

ns.Facade:Register("Route", Route)
ns.Boot:Step("Features\\Route\\Service.lua")
