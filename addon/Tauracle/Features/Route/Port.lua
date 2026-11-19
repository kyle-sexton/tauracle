-- Route slice port (RouteSource, implemented by Sources/*) and the route rules every route source shares.
--   RouteSource: StepsFor(ctx) -> RouteStep[], the steps of the guides chained for the character, in order
--   ctx = { class, race, faction, level, game, gender, locale, variant = "standard" | "survival" }
--   RouteStep = { id, guide, index, first, top, variant, elements, guards, warnings, dangers?, text?, point?, filter?,
--     optional?, completewith? }; dangers = { { name, level, elite } } (aggregate steps: hostile NPCs near the step)
--   RouteElement = { kind = "accept" | "complete" | "turnin" | "xp" | "text", questId?, objective?, level?, xp?, text?, filter? }
-- A route state answers Done(q), InLog(q), Complete(q) (ready to turn in), Objective(q, i), Level(), Xp() (into level, needed).
-- Progress counts quest and xp elements only; text and travel steps are hints; optional and completewith steps never block.
local _, ns = ...

local function applies(filter, ctx) return ns.RouteFilter.Applies(filter, ctx) end

local function firstLevel(name) return tonumber(string.match(name or "", "^(%d+)")) end
local function topLevel(name) return tonumber(string.match(name or "", "^%d+%-(%d+)")) end

-- `next` is "A;B << Hunter;Group\C": the first guide this route has whose filter applies.
local function nextGuide(guide, ctx, byName)
  for entry in string.gmatch(guide.next or "", "[^;]+") do
    local name, filter = string.match(entry, "^%s*(.-)%s*<<%s*(.-)%s*$")
    name = string.match(name or entry, "^%s*(.-)%s*$")
    name = string.match(name, "([^\\]+)$") or name
    if byName[name] and applies(filter, ctx) then return byName[name] end
  end
end

local Port = {}

--- The steps of the character's guides, chained from the lowest-level guide made for them along `next`.
function Port.Chain(guides, ctx)
  local byName, start = {}, nil
  for _, guide in ipairs(guides) do
    if guide.variant == ctx.variant and (guide.faction == nil or guide.faction == ctx.faction) and applies(guide.filter, ctx) then
      byName[guide.name] = byName[guide.name] or guide
      if guide.defaultfor and guide.defaultfor ~= "" and applies(guide.defaultfor, ctx)
        and (not start or (firstLevel(guide.name) or 99) < (firstLevel(start.name) or 99)) then
        start = guide
      end
    end
  end
  local steps, seen, guide = {}, {}, start
  while guide and not seen[guide] do
    seen[guide] = true
    for i, step in ipairs(guide.steps) do
      step.id, step.guide, step.index, step.variant = guide.name .. "#" .. i, guide.name, i, guide.variant
      step.first, step.top = firstLevel(guide.name), topLevel(guide.name)
      steps[#steps + 1] = step
    end
    guide = nextGuide(guide, ctx, byName)
  end
  return steps
end

-- At `level` (with `xp` into it when xp >= 0), or -xp short of `level` when xp < 0.
local function reached(state, level, xp)
  local now = state:Level()
  if xp == nil then return now >= level end
  local into, needed = state:Xp()
  if xp >= 0 then return now > level or (now == level and into >= xp) end
  return now >= level or (now == level - 1 and needed - into <= -xp)
end

--- "done", "open", or nil when the element does not count (a hint, filtered out, or a quest never taken).
function Port.Element(element, ctx, state)
  if not applies(element.filter, ctx) then return nil end
  local kind, q = element.kind, element.questId
  if kind == "xp" then return reached(state, element.level, element.xp) and "done" or "open" end
  if kind == "accept" then return (state:Done(q) or state:InLog(q)) and "done" or "open" end
  if kind ~= "turnin" and kind ~= "complete" then return nil end
  if state:Done(q) then return "done" end
  if not state:InLog(q) then return nil end
  if kind == "complete" and (state:Complete(q) or (element.objective and state:Objective(q, element.objective))) then return "done" end
  return "open"
end

local GUARDS = {
  minlevel = function(g, state) return reached(state, g.level, g.xp) end,
  belowlevel = function(g, state) return not reached(state, g.level, g.xp) end,
  maxlevel = function(g, state) return state:Level() <= g.level end,
  isOnQuest = function(g, state) return state:InLog(g.questId) end,
  isNotOnQuest = function(g, state) return not state:InLog(g.questId) end,
  isQuestComplete = function(g, state) return state:InLog(g.questId) and state:Complete(g.questId) end,
  isQuestNotComplete = function(g, state) return not (state:InLog(g.questId) and state:Complete(g.questId)) end,
  isQuestTurnedIn = function(g, state) return state:Done(g.questId) end,
  isQuestAvailable = function(g, state) return not state:Done(g.questId) and not state:InLog(g.questId) end,
  anyTurnedIn = function(g, state)
    for _, q in ipairs(g.questIds) do if state:Done(q) then return true end end
    return false
  end,
  noneTurnedIn = function(g, state)
    for _, q in ipairs(g.questIds) do if state:Done(q) then return false end end
    return true
  end,
}

--- Whether a step is for this character now: its filter and every guard that applies to them.
function Port.Applies(step, ctx, state)
  if not applies(step.filter, ctx) then return false end
  for _, guard in ipairs(step.guards or {}) do
    local check = GUARDS[guard.kind]
    if check and applies(guard.filter, ctx) and not check(guard, state) then return false end
  end
  return true
end

--- Up to n steps to do, from now on, each { step, position }: steps that apply, block and are not done, at or
--- after the last step with a finished quest or xp element, so a quest the player skipped never pulls the
--- route back. Aggregate steps never set that mark: their quests are done in any order (some through RestedXP).
--- Guides whose top level is below the player's are skipped.
-- Aggregate routes run to thousands of steps and set no mark, so one pass stops at the n-th open step.
local function upcomingAggregate(steps, ctx, state, n, level)
  local out = {}
  for i, step in ipairs(steps) do
    if (step.top == nil or step.top >= level) and not step.optional and not step.completewith and Port.Applies(step, ctx, state) then
      for _, element in ipairs(step.elements) do
        if Port.Element(element, ctx, state) == "open" then
          out[#out + 1] = { step = step, position = i }
          if #out >= n then return out end
          break
        end
      end
    end
  end
  return out
end

function Port.Upcoming(steps, ctx, state, n)
  if steps[1] and steps[1].variant == "aggregate" then return upcomingAggregate(steps, ctx, state, n, state:Level()) end
  local level, open, mark = state:Level(), {}, 1
  for i, step in ipairs(steps) do
    if (step.top == nil or step.top >= level) and Port.Applies(step, ctx, state) then
      local count = 0
      for _, element in ipairs(step.elements) do
        local status = Port.Element(element, ctx, state)
        if status == "done" then
          if step.variant ~= "aggregate" then mark = i end
        elseif status == "open" then
          count = count + 1
        end
      end
      open[i] = count
    end
  end
  local out = {}
  for i = mark, #steps do
    local step = steps[i]
    if (open[i] or 0) > 0 and not step.optional and not step.completewith then
      out[#out + 1] = { step = step, position = i }
      if #out >= n then break end
    end
  end
  return out
end

--- The step to do now and its position (Port.Upcoming's first).
function Port.Current(steps, ctx, state)
  local first = Port.Upcoming(steps, ctx, state, 1)[1]
  if first then return first.step, first.position end
  return nil
end

--- Whether a route has a guide for this level: one whose level range (step.first..step.top) holds it, or no
--- guide with a level range at all. A route that only has guides above or below the level gives way to the next.
function Port.Serves(steps, level)
  local ranged = false
  for _, step in ipairs(steps) do
    if step.first and step.top then
      ranged = true
      if step.first <= level and level <= step.top then return true end
    end
  end
  return not ranged
end

--- The pin key prefix to highlight for a step: its first open accept ("quest:<id>:") or turn-in ("turnin:<id>:").
function Port.Highlight(step, ctx, state)
  for _, element in ipairs(step.elements) do
    if (element.kind == "accept" or element.kind == "turnin") and Port.Element(element, ctx, state) == "open" then
      return (element.kind == "accept" and "quest:" or "turnin:") .. element.questId .. ":"
    end
  end
end

--- A step point as a MapPoint: a world point through convert(instance, x, y, uiMapId), else the guide's own
--- map coordinates. Returns the MapPoint and whether it was converted.
function Port.MapPoint(point, convert)
  if not point or not point.uiMapId then return nil end
  if point.space == "world" then
    local x, y = convert(point.instance, point.x, point.y, point.uiMapId)
    if x and y then return { uiMapId = point.uiMapId, x = x, y = y }, true end
  end
  if point.zx and point.zy then return { uiMapId = point.uiMapId, x = point.zx, y = point.zy }, false end
  return nil
end

ns.RoutePort = Port
ns.Boot:Step("Features\\Route\\Port.lua")
