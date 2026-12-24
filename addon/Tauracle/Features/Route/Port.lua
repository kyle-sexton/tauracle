-- Route slice port (RouteSource, implemented by Sources/*) and the route rules every route source shares.
--   RouteSource: StepsFor(ctx) -> RouteStep[], the steps of the guides chained for the character, in order
--   ctx = { class, race, faction, level, game, gender, locale, variant = "standard" | "survival", state? }
--   RouteStep = { id, guide, index, first, top, variant, elements, guards, warnings, text?, point?, filter?,
--     optional?, completewith?, away?, near? }; away, near (aggregate steps): a band not reached on another continent, a step on the player's;
--     warnings = { text | { text, filter } } (a filtered one is for the characters its filter applies to)
--   RouteElement = { kind = "accept" | "complete" | "turnin" | "xp" | "fp" | "text", questId?, objective?, item?, count?, reward?, level?,
--     xp?, location?, text?, filter? } or a hint for the automations and helpers: "fly" (location), "home" (areaId?), "hs",
--     "gossip" (options = gossip option ids), "skipgossip" (choices?), "use" (itemId), "target" (name), "deathskip",
--     "acceptany" (questIds: RestedXP's accept of whichever one of these quests the character is offered)
--   RouteStep also carries points? (the waypoints after `point`), lines? = { { uiMapId, instance?, space?, points =
--     { { x, y } } } } and pins? = { { uiMapId, x, y, label? } } for the map (Features/Route/Pins.lua).
-- A route state (ctx.state, which the Aggregate source reads chains from) answers Done(q), InLog(q), Complete(q) (ready to turn in), Objective(q, i), Level(), Xp() (into level,
-- needed), and optionally Bound(areaId) (whether the hearth is bound there; nil when unknown) and KnowsFlight(location)
-- (whether the character has that flight path; nil until Tauracle has read the flight master's map once), and
-- Waits(q) (why a quest not yet taken cannot be taken now: { needs = questId } or { took = questId }; nil when it can or
-- the state cannot tell), and Objectives(q) (how many objectives the live quest log lists; nil when unknown).
-- Progress counts quest, xp and fp (get the flight path) elements; text and travel steps are hints; completewith steps,
-- and optional ones with a condition the route cannot check, never block, and neither does a quest the player cannot take yet.
local _, ns = ...

local function applies(filter, ctx) return ns.RouteFilter.Applies(filter, ctx) end

local function firstLevel(name) return tonumber(string.match(name or "", "^(%d+)")) end
local function topLevel(name) return tonumber(string.match(name or "", "^%d+%-(%d+)")) end

local function nextGuide(guide, ctx, byName)
  local last
  for entry in string.gmatch(guide.next or "", "[^;]+") do
    local name, filter = string.match(entry, "^%s*(.-)%s*<<%s*(.-)%s*$")
    name = string.match(name or entry, "^%s*(.-)%s*$")
    name = string.match(name, "([^\\]+)$") or name
    if byName[name] then
      if applies(filter, ctx) then return byName[name] end
      last = byName[name]
    end
  end
  return last
end

local function guideFits(guide, ctx)
  return guide.variant == ctx.variant
    and (guide.faction == nil or guide.faction == ctx.faction)
    and applies(guide.filter, ctx)
end

local Port = {}

local function firstApplying(lines, ctx)
  for _, line in ipairs(lines) do
    if applies(line.filter, ctx) then return line.value end
  end
  return nil
end

local function aside(step) return step.completewith ~= nil or (step.optional == true and step.unchecked == true) end

local CHECKBOX =
  { accept = true, acceptany = true, turnin = true, complete = true, collect = true, xp = true, fp = true }

local function resolve(step, ctx)
  if step.textIf then
    local parts = {}
    for _, line in ipairs(step.textIf) do
      if applies(line.filter, ctx) then parts[#parts + 1] = line.value end
    end
    step.text = #parts > 0 and table.concat(parts, " ") or nil
  end
  if step.gotoIf then
    step.point, step.points = nil, nil
    for _, g in ipairs(step.gotoIf) do
      if applies(g.filter, ctx) then
        if step.point then
          step.points = step.points or {}
          step.points[#step.points + 1] = g.point
        else
          step.point = g.point
        end
      end
    end
  end
  local parent
  for _, e in ipairs(step.elements) do
    if e.kind == "nocount" then
      if parent and applies(e.filter, ctx) then parent.noCount = true end
    else
      if CHECKBOX[e.kind] then e.noCount = nil end
      if CHECKBOX[e.kind] and applies(e.filter, ctx) then parent = e end
    end
  end
end

--- The steps of the character's guides, chained from the lowest-level guide made for them along `next`. A guide whose
--- own `#maxlevel` is below ctx.level adds no steps but still leads on along its `next` (RXPGuides IsGuideActive's
--- LevelCheck); Tauracle never drops a guide by the level range in its name.
function Port.Chain(guides, ctx)
  local byName, start = {}, nil
  for _, guide in ipairs(guides) do
    if guideFits(guide, ctx) then
      byName[guide.name] = byName[guide.name] or guide
      if
        guide.defaultfor
        and guide.defaultfor ~= ""
        and applies(guide.defaultfor, ctx)
        and (not start or (firstLevel(guide.name) or 99) < (firstLevel(start.name) or 99))
      then
        start = guide
      end
    end
  end
  local steps, seen, guide = {}, {}, start
  while guide and not seen[guide] do
    seen[guide] = true
    local outleveled = guide.maxlevel ~= nil and ctx.level ~= nil and ctx.level > guide.maxlevel
    for i, step in ipairs(outleveled and {} or guide.steps) do
      local n = step.n or i
      step.id, step.guide, step.index, step.variant = guide.name .. "#" .. n, guide.name, n, guide.variant
      step.first, step.top = firstLevel(guide.name), topLevel(guide.name)
      if step.completewithIf then step.completewith = firstApplying(step.completewithIf, ctx) end
      if step.labelIf then step.label = firstApplying(step.labelIf, ctx) end
      if step.optionalIf then
        step.optional = nil
        for _, line in ipairs(step.optionalIf) do
          if applies(line.filter, ctx) then step.optional = true end
        end
      end
      if step.labels then
        step.carriedLabels = {}
        for _, lines in ipairs(step.labels) do
          step.carriedLabels[#step.carriedLabels + 1] = firstApplying(lines, ctx)
        end
      end
      resolve(step, ctx)
      steps[#steps + 1] = step
    end
    guide = nextGuide(guide, ctx, byName)
  end
  return steps
end

local function reached(state, level, xp)
  local now = state:Level()
  if xp == nil then return now >= level end
  local into, needed = state:Xp()
  if xp > 0 and xp < 1 then return now > level or (now == level and into >= xp * needed) end
  if xp >= 0 then return now > level or (now == level and into >= xp) end
  return now >= level or (now == level - 1 and needed - into <= -xp)
end

local function ready(q, state)
  if state:Complete(q) then return true end
  local count = state.Objectives and state:Objectives(q)
  if count == nil then return false end
  for i = 1, count do
    if not state:Objective(q, i) then return false end
  end
  return true
end

local function objectiveDone(e, q, state)
  return state:Complete(q)
    or (e.objective and state:Objective(q, e.objective))
    or e.objFlags == 0
    or (e.objMax and state.Fulfilled and (state:Fulfilled(q, e.objective) or 0) >= e.objMax)
    or (e.item and state.Items and (state:Items(e.item) or 0) >= (e.count or 1))
end

local function tooHigh(q, state)
  local now = state:Level()
  local level = state.QuestLevel and not (state.Errand and state:Errand(q)) and state:QuestLevel(q) or nil
  local required = state.RequiredLevel and state:RequiredLevel(q)
  return (level ~= nil and level > now + Port.REALIGN_RED) or (required or 0) > now
end

--- "done", "open", "unavailable" (an accept the player cannot take yet, state:Waits), or nil when the element does not
--- count (a hint, filtered out, or a turn-in of a quest never taken). A quest element the route leaves for speed is nil
--- with why as the second return: "grey" (state:Gray, the game's gray rule: an accept, or the objectives and turn-in of
--- a quest in the log not finished yet; a finished one is still handed in), "red" (D51: an accept of a quest too high for
--- the player, tooHigh; a quest in the log is never red) or "abandoned" (an accept of a quest the player abandoned and has
--- not taken again, state:Abandoned).
function Port.Element(element, ctx, state)
  if element.noCount or not applies(element.filter, ctx) then return nil end
  local kind, q = element.kind, element.questId
  if kind == "xp" then return reached(state, element.level, element.xp) and "done" or "open" end
  if kind == "fp" then
    local known = state.KnowsFlight and state:KnowsFlight(element.location)
    if known == nil then return nil end
    return known and "done" or "open"
  end
  if kind == "accept" then
    if state:Done(q) or state:InLog(q) then return "done" end
    if state.Abandoned and state:Abandoned(q) then return nil, "abandoned" end
    if state.Gray and state:Gray(q) then return nil, "grey" end
    if tooHigh(q, state) then return nil, "red" end
    local back = state.Held and state:Held(q)
    if back and (back == true or (state.GrayAt and state:GrayAt(q, back))) then return nil, "threat" end
    return (state.Waits and state:Waits(q)) and "unavailable" or "open"
  end
  if kind ~= "turnin" and kind ~= "complete" then return nil end
  if state:Done(q) then return "done" end
  if not state:InLog(q) then return nil end
  if kind == "complete" and objectiveDone(element, q, state) then return "done" end
  if state.Gray and not ready(q, state) and state:Gray(q) then return nil, "grey" end
  if state.Held and not ready(q, state) and state:Held(q) then return nil, "threat" end
  if kind == "turnin" and not ready(q, state) then return "unfinished" end
  return "open"
end

function Port.StartText(item, held, step, questId)
  local name, from = item.name or "the item", item.from and item.from[1]
  if held then return "Use " .. name end
  if not (from and from.name) or from.kind == "quest" then return nil end
  for _, e in ipairs(step and step.elements or {}) do
    if e.kind == "turnin" and e.questId == questId then return nil end
  end
  if from.kind == "object" and from.name == name then return "Loot and use " .. name end
  local second = item.from[2] and item.from[2].name
  local who = from.name .. (#item.from > 2 and " or others" or second and (" or " .. second) or "")
  return string.format("%s %s, loot and use %s", from.kind == "object" and "Open" or "Kill", who, name)
end

function Port.FinishText(turnInText) return "Finish " .. string.gsub(turnInText, "^Turn in ", "") end

local function stops(status, element)
  return status == "open" or (status == "unfinished" and not element.skipIfIncomplete)
end

local function blocks(element, ctx, state)
  local status = Port.Element(element, ctx, state)
  return stops(status, element)
end

local function anyQuest(g, holds)
  for _, q in ipairs(g.questIds or { g.questId }) do
    if holds(q) then return true end
  end
  return false
end

local function groupQuests(state) return state.GroupQuests ~= nil and state:GroupQuests() == true end

local function reputationReached(g, state)
  if not state.Standing then return nil end
  local standing = state:Standing(g.factionId)
  if standing == nil then
    if g.standing > 4 then return false end
    return nil
  end
  if standing ~= g.standing then return standing > g.standing end
  if g.value then return nil end
  return true
end

local GUARDS = {
  minreputation = function(g, state) return reputationReached(g, state) ~= false end,
  belowreputation = function(g, state) return reputationReached(g, state) ~= true end,
  minlevel = function(g, state) return reached(state, g.level, g.xp) end,
  belowlevel = function(g, state) return not reached(state, g.level, g.xp) end,
  maxlevel = function(g, state) return state:Level() <= g.level end,
  isOnQuest = function(g, state)
    return anyQuest(g, function(q) return state:InLog(q) end)
  end,
  isNotOnQuest = function(g, state)
    return not anyQuest(g, function(q) return state:InLog(q) end)
  end,
  isQuestComplete = function(g, state) return state:InLog(g.questId) and state:Complete(g.questId) end,
  isQuestNotComplete = function(g, state) return not (state:InLog(g.questId) and state:Complete(g.questId)) end,
  isQuestTurnedIn = function(g, state)
    return anyQuest(g, function(q) return state:Done(q) end)
  end,
  isQuestAvailable = function(g, state)
    return anyQuest(g, function(q) return not state:Done(q) end)
  end,
  money = function(g, state)
    local money = state.Money and state:Money()
    if money == nil then return true end
    if g.op == "<" then return money >= g.copper end
    return money < g.copper
  end,
  itemcount = function(g, state)
    if not state.Items then return true end
    local count = 0
    for _, item in ipairs(g.items) do
      local n = state:Items(item)
      if n == nil then return true end
      count = count + n
    end
    if g.eq and count == g.count then return true end
    if g.op == "<" then return count < g.count end
    if g.op == ">" then return count > g.count end
    return not g.eq and count >= g.count
  end,
  skill = function(g, state)
    local level = state.Skill and state:Skill(g.skill)
    if level == nil then return true end
    return (level >= g.level) == (g.below == true)
  end,
  train = function(g, state)
    local known = state.KnowsSpell and state:KnowsSpell(g.spellId)
    if known == nil then return true end
    return known == (g.reverse == true)
  end,
  dungeon = function(g) return g.without == true end,
  group = function(_, state) return groupQuests(state) end,
  solo = function(_, state) return not groupQuests(state) end,
  zoneskip = function(g, state)
    local map = state.MapId and state:MapId()
    if map == nil then return true end
    local inside = false
    for _, m in ipairs(g.maps) do
      if m == map then inside = true end
    end
    return inside == (g.reverse == true)
  end,
  subzoneskip = function(g, state)
    local inside = state.InArea and state:InArea(g.areaId, g.mapless)
    if inside == nil then return true end
    return inside == (g.reverse == true)
  end,
  anyTurnedIn = function(g, state)
    return anyQuest(g, function(q) return state:Done(q) end)
  end,
  noneTaken = function(g, state)
    return not anyQuest(g, function(q) return state:Done(q) or state:InLog(q) end)
  end,
  lesson = function(g, state)
    for _, ids in ipairs(g.taught) do
      if not anyQuest({ questIds = ids }, function(q) return state:Done(q) end) then return true end
    end
    return false
  end,
  bindlocation = function(g, state)
    local bound = state.Bound and state:Bound(g.areaId)
    if bound == nil then return true end
    return bound == (g.reverse == true)
  end,
}

local function followsUp(step, guard, ctx, state)
  if guard.kind ~= "isOnQuest" then return false end
  local handed, open = false, false
  for _, e in ipairs(step.elements or {}) do
    if e.kind == "turnin" and e.questId and state:Done(e.questId) then
      handed = handed or anyQuest(guard, function(q) return q == e.questId end)
    elseif e.kind == "accept" and Port.Element(e, ctx, state) == "open" then
      open = true
    end
  end
  return handed and open
end

function Port.Applies(step, ctx, state)
  if not applies(step.filter, ctx) then return false end
  for _, guard in ipairs(step.guards or {}) do
    local check = GUARDS[guard.kind]
    if check and applies(guard.filter, ctx) and not check(guard, state) and not followsUp(step, guard, ctx, state) then
      return false
    end
  end
  return true
end

local KEY_SUFFIX = { accept = "a", turnin = "t", complete = "o" }

function Port.Before(name, other, how)
  if name ~= other then return other end
  if how == "took" then return "its other version" end
  if how == "deeper" then return "the part before that" end
  return "its earlier part"
end

--- The key a note or skip on a step is kept under, which a route regeneration leaves alone: its first quest element as
--- "<questId>:a" (accept), "<questId>:o<n>" (objective n; "o" alone for the whole quest) or "<questId>:t" (turn-in);
--- the step's id ("guide#index") for a step without a quest.
function Port.Key(step)
  for _, e in ipairs(step.elements or {}) do
    local suffix = KEY_SUFFIX[e.kind]
    if suffix and e.questId then
      if e.kind == "complete" and e.item then return e.questId .. ":c" .. e.item end
      return e.questId .. ":" .. suffix .. (e.kind == "complete" and e.objective and tostring(e.objective) or "")
    end
  end
  return step.id
end

function Port.Skipped(step, ctx)
  if ctx.skipped and next(ctx.skipped) and (ctx.skipped[Port.Key(step)] or ctx.skipped[step.id]) then return true end
  local point = step.point
  return ctx.excluded ~= nil and point ~= nil and point.uiMapId ~= nil and ctx.excluded[point.uiMapId] ~= nil
end

local function stands(step, ctx, state)
  return not aside(step) and not Port.Skipped(step, ctx) and Port.Applies(step, ctx, state)
end

local QUEST_FIRST = { isOnQuest = true, isQuestComplete = true, isQuestTurnedIn = true, anyTurnedIn = true }

local function mayApply(step, ctx, state)
  if not applies(step.filter, ctx) then return false end
  for _, guard in ipairs(step.guards or {}) do
    local check = not QUEST_FIRST[guard.kind] and GUARDS[guard.kind]
    if check and applies(guard.filter, ctx) and not check(guard, state) then return false end
  end
  return true
end

local LEFT_RANK = { grey = 1, red = 2, abandoned = 3, threat = 4 }

--- Why a step that applies has no open element though a quest element on it is not done: "grey", "red" or
--- "abandoned" (Port.Element's second return; in that order when several), nil when it has none such.
function Port.Left(step, ctx, state)
  local found
  for _, element in ipairs(step.elements) do
    local status, why = Port.Element(element, ctx, state)
    if stops(status, element) then return nil end
    if why and (not found or LEFT_RANK[why] < LEFT_RANK[found]) then found = why end
  end
  return found
end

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

function Port.Highlight(step, ctx, state)
  for _, element in ipairs(step.elements) do
    if (element.kind == "accept" or element.kind == "turnin") and Port.Element(element, ctx, state) == "open" then
      return (element.kind == "accept" and "quest:" or "turnin:") .. element.questId .. ":"
    end
  end
end

function Port.MapPoint(point, convert)
  if not point or not point.uiMapId then return nil end
  if point.space == "world" then
    local x, y = convert(point.instance, point.x, point.y, point.uiMapId)
    if x and y then return { uiMapId = point.uiMapId, x = x, y = y }, true end
  end
  if point.zx and point.zy then return { uiMapId = point.uiMapId, x = point.zx, y = point.zy }, false end
  return nil
end

--- The lowest guide level (step.first) of the steps whose point is on each map: { [uiMapId] = level }, the level a route
--- first sends the player to a zone.
function Port.MapLevels(steps)
  local out = {}
  for _, step in ipairs(steps) do
    local map = step.point and step.point.uiMapId
    if map and step.first and (out[map] == nil or step.first < out[map]) then out[map] = step.first end
  end
  return out
end

--- The steps of any of `guides` for this character (variant, faction and filters, as Port.Chain picks guides) with a
--- point and a complete element of quest `questId`, in data order: where a guide outside the chain finishes an objective
--- (a dungeon guide's "Speak with someone in Ratchet" at Sputtervalve).
function Port.Elsewhere(guides, ctx, questId)
  local out = {}
  for _, guide in ipairs(guides or {}) do
    if guideFits(guide, ctx) then
      for _, step in ipairs(guide.steps or {}) do
        if step.point and applies(step.filter, ctx) then
          for _, e in ipairs(step.elements) do
            if e.kind == "complete" and e.questId == questId and applies(e.filter, ctx) then
              out[#out + 1] = step
              break
            end
          end
        end
      end
    end
  end
  return out
end

function Port.GroupOnly(step)
  for _, g in ipairs(step.guards or {}) do
    if g.kind == "group" then return true end
  end
  return false
end

function Port.LeadKey(step)
  local e = step.elements and step.elements[1]
  return e and e.questId and table.concat({ tostring(step.id), tostring(e.kind), tostring(e.questId) }, "|") or nil
end

Port.IsAside, Port.Blocks, Port.Stands, Port.MayApply = aside, blocks, stands, mayApply
Port.TooHigh, Port.GroupQuests = tooHigh, groupQuests
ns.RoutePort = Port
ns.Boot:Step("Features\\Route\\Port.lua")
