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

-- `next` is "A;B << Hunter;Group\C": the first guide this route has whose filter applies, else the last one it has
-- (RestedXP uses the last one listed when none applies).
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

local Port = {}

local function firstApplying(lines, ctx)
  for _, line in ipairs(lines) do
    if applies(line.filter, ctx) then return line.value end
  end
  return nil
end

local function aside(step) return step.completewith ~= nil or (step.optional == true and step.unchecked == true) end

local CHECKBOX = { accept = true, acceptany = true, turnin = true, complete = true, collect = true, xp = true, fp = true }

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
    local outlevelled = guide.maxlevel ~= nil and ctx.level ~= nil and ctx.level > guide.maxlevel
    for i, step in ipairs(outlevelled and {} or guide.steps) do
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
        for _, lines in ipairs(step.labels) do step.carriedLabels[#step.carriedLabels + 1] = firstApplying(lines, ctx) end
      end
      resolve(step, ctx)
      steps[#steps + 1] = step
    end
    guide = nextGuide(guide, ctx, byName)
  end
  return steps
end

-- At `level` (with `xp` into it when xp >= 1, or that fraction of the way into it when 0 < xp < 1), or -xp short of
-- `level` when xp < 0.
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

local function tooHigh(q, state)
  local now = state:Level()
  local level = state.QuestLevel and not (state.Errand and state:Errand(q)) and state:QuestLevel(q) or nil
  local required = state.RequiredLevel and state:RequiredLevel(q)
  return (level ~= nil and level > now + Port.REALIGN_RED) or (required or 0) > now
end

--- "done", "open", "unavailable" (an accept the player cannot take yet, state:Waits), or nil when the element does not
--- count (a hint, filtered out, or a turn-in of a quest never taken). A quest element the route leaves for speed is nil
--- with why as the second return: "grey" (state:Grey, the game's grey rule: an accept, or the objectives and turn-in of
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
    if state.Grey and state:Grey(q) then return nil, "grey" end
    if tooHigh(q, state) then return nil, "red" end
    local back = state.Held and state:Held(q)
    if back and (back == true or (state.GreyAt and state:GreyAt(q, back))) then return nil, "threat" end
    return (state.Waits and state:Waits(q)) and "unavailable" or "open"
  end
  if kind ~= "turnin" and kind ~= "complete" then return nil end
  if state:Done(q) then return "done" end
  if not state:InLog(q) then return nil end
  if kind == "complete" and (state:Complete(q) or (element.objective and state:Objective(q, element.objective))) then return "done" end
  if kind == "complete" and element.objFlags == 0 then return "done" end
  if kind == "complete" and element.objMax and state.Fulfilled and (state:Fulfilled(q, element.objective) or 0) >= element.objMax then return "done" end
  if kind == "complete" and element.item and state.Items and (state:Items(element.item) or 0) >= (element.count or 1) then return "done" end
  if state.Grey and not state:Complete(q) and state:Grey(q) then return nil, "grey" end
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

local function blocks(element, ctx, state)
  local status = Port.Element(element, ctx, state)
  return status == "open" or (status == "unfinished" and not element.skipIfIncomplete)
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
  isOnQuest = function(g, state) return anyQuest(g, function(q) return state:InLog(q) end) end,
  isNotOnQuest = function(g, state) return not anyQuest(g, function(q) return state:InLog(q) end) end,
  isQuestComplete = function(g, state) return state:InLog(g.questId) and state:Complete(g.questId) end,
  isQuestNotComplete = function(g, state) return not (state:InLog(g.questId) and state:Complete(g.questId)) end,
  isQuestTurnedIn = function(g, state) return anyQuest(g, function(q) return state:Done(q) end) end,
  isQuestAvailable = function(g, state) return anyQuest(g, function(q) return not state:Done(q) end) end,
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
    for _, q in ipairs(g.questIds) do if state:Done(q) then return true end end
    return false
  end,
  noneTaken = function(g, state)
    for _, q in ipairs(g.questIds) do if state:Done(q) or state:InLog(q) then return false end end
    return true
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
    if check and applies(guard.filter, ctx) and not check(guard, state) and not followsUp(step, guard, ctx, state) then return false end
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

local function carried(step, state)
  for _, e in ipairs(step.elements) do
    if (e.kind == "complete" or e.kind == "turnin") and e.questId and state:InLog(e.questId) then return true end
  end
  return false
end

-- Basis: a round trip is two REALIGN_FAR legs, about 11.3k xp of grinding at 35 (Fill.MobXp over Fill.KillSeconds,
-- https://github.com/kyle-sexton/tauracle/blob/feat/wow-forever-addon/addon/Tauracle/Features/Route/Fill.lua), 5 quests of 30-40.
Port.AWAY_QUESTS = 5

local function takesQuest(step)
  local first = step.elements[1]
  return step.variant == "aggregate" and first ~= nil and first.kind == "accept"
end

local function walked(step, ctx, state, level)
  return (step.top == nil or step.top >= level or carried(step, state) or takesQuest(step)) and not aside(step) and not Port.Skipped(step, ctx)
    and Port.Applies(step, ctx, state)
end

local function overByQuestLog(step, state)
  for _, e in ipairs(step.elements) do
    if not e.questId or (not state:Done(e.questId) and (e.kind == "accept" or state:InLog(e.questId))) then return false end
  end
  return true
end

function Port.Open(step, ctx, state, level)
  if overByQuestLog(step, state) or not walked(step, ctx, state, level) then return nil end
  for _, element in ipairs(step.elements) do
    if Port.Element(element, ctx, state) == "open" then return element end
  end
  return nil
end

local function heldHere(steps, ctx, state, level)
  for _, step in ipairs(steps) do
    if step.near and walked(step, ctx, state, level) then
      for _, e in ipairs(step.elements) do
        if select(2, Port.Element(e, ctx, state)) == "threat" then return true end
      end
    end
  end
  return false
end

local function handedIn(e, taken, ctx, state)
  if taken[e.questId] then return not e.noCount and applies(e.filter, ctx) end
  local status = Port.Element(e, ctx, state)
  return status == "open" or (status == "unfinished" and not e.skipIfIncomplete)
end

local function awayPays(steps, ctx, state, level)
  if not heldHere(steps, ctx, state, level) then return true end
  local taken, counted, count = {}, {}, 0
  for _, step in ipairs(steps) do
    if step.away and walked(step, ctx, state, level) then
      for _, e in ipairs(step.elements) do
        local q = e.questId
        if q and e.kind == "accept" and Port.Element(e, ctx, state) == "open" and not (state.Held and state:Held(q)) then taken[q] = true end
        if q and e.kind == "turnin" and not counted[q] and handedIn(e, taken, ctx, state) then
          counted[q] = true
          count = count + 1
          if count >= Port.AWAY_QUESTS then return true end
        end
      end
    end
  end
  return false
end

local crossings = setmetatable({}, { __mode = "k" })

function Port.Crossing(steps, ctx, state, level)
  local round = Port.refresh
  local memo = round ~= nil and crossings[steps]
  if memo and memo.round == round and memo.state == state and memo.level == level then return memo.value end
  local value = awayPays(steps, ctx, state, level)
  if round ~= nil then crossings[steps] = { round = round, state = state, level = level, value = value } end
  return value
end

-- Aggregate routes run to thousands of steps and keep no mark: their quests are done in any order (some through
-- RestedXP), so one pass stops at the n-th open step, from the bands the player has not outlevelled.
local function upcomingAggregate(steps, ctx, state, n, level)
  local out, crossing = {}, nil
  for i, step in ipairs(steps) do
    if not (step.away and crossing == false) and Port.Open(step, ctx, state, level) then
      if step.away and crossing == nil then crossing = Port.Crossing(steps, ctx, state, level) end
      if not step.away or crossing then
        out[#out + 1] = { step = step, position = i }
        if #out >= n then return out end
      end
    end
  end
  return out
end

-- What a counted element stands for, whichever step names it: kind and quest (and objective), level and xp, or flight path.
local function elementKey(e)
  if e.kind == "xp" then return "xp:" .. e.level .. ":" .. tostring(e.xp) end
  if e.kind == "fp" then return "fp:" .. tostring(e.location) end
  return e.kind .. ":" .. tostring(e.questId) .. ":" .. tostring(e.objective) .. ":" .. tostring(e.item)
end

--- Where the route stood before the saved mark (D28(b)): the last step with a finished quest or xp element no
--- earlier step names, over the guides the player has not outlevelled by the range in their names; a known flight
--- path sets no mark. Only a character with no saved mark starts from it, so an upgrade leaves the route where it was.
function Port.LegacyMark(steps, ctx, state)
  local level, mark, seen = state:Level(), 1, {}
  for i, step in ipairs(steps) do
    if (step.top == nil or step.top >= level) and Port.Applies(step, ctx, state) then
      for _, element in ipairs(step.elements) do
        local status = Port.Element(element, ctx, state)
        local key = status ~= nil and elementKey(element)
        local first = key and not seen[key]
        if key then seen[key] = true end
        if status == "done" and first and element.kind ~= "fp" then mark = i end
      end
    end
  end
  return mark
end

--- The position of the step with id `id` in `steps`, or nil.
function Port.Find(steps, id)
  if id == nil then return nil end
  for i, step in ipairs(steps) do
    if step.id == id then return i end
  end
  return nil
end

--- The position the walk starts from: ctx.mark = { id?, from? } is the saved mark (the step the route showed last);
--- one whose step this route lacks, or {} (nothing saved yet), starts from Port.LegacyMark; no ctx.mark starts at 1.
function Port.Start(steps, ctx, state)
  local mark = ctx.mark
  if mark == nil then return 1 end
  return Port.Find(steps, mark.id) or Port.LegacyMark(steps, ctx, state)
end

function Port.MarkAt(steps, mark, position, skipped)
  local at = mark and Port.Find(steps, mark.id)
  local shown = at and Port.Find(steps, mark.shown)
  if shown and position <= shown then return nil end
  for _, s in ipairs(skipped or {}) do
    if shown and s.position == shown then return at, steps[position].id end
  end
  for _, s in ipairs(skipped or {}) do
    if (s.why == "threat" or s.why == "far") and s.position > (shown or 0) then return s.position, steps[position].id end
  end
  return position
end

-- How many counted elements of a step are open, or nil when the step is not one to do: it does not apply, the player
-- set it aside, or it completes with another (or is optional with a condition the route cannot check).
local function openCount(step, ctx, state)
  if aside(step) or Port.Skipped(step, ctx) or not Port.Applies(step, ctx, state) then return nil end
  local count = 0
  for _, element in ipairs(step.elements) do
    if blocks(element, ctx, state) then count = count + 1 end
  end
  return count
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

local function beside(steps, i, ctx, state, map)
  if map == nil or map == steps[i].point.uiMapId then return true end
  for j = i - 1, 1, -1 do
    local before = steps[j]
    if before.point and mayApply(before, ctx, state) then
      for _, e in ipairs(before.elements) do
        local status = Port.Element(e, ctx, state)
        if status == "done" or (status ~= nil and e.kind ~= "fp") then return before.point.uiMapId == map end
      end
    end
  end
  return false
end

local function tooEarly(step, state, map)
  local there = step.point.uiMapId
  local from = map ~= there and state.ZoneFrom and state:ZoneFrom(there)
  return from ~= nil and from ~= false and from > state:Level() + Port.REALIGN_RED
end

local function noTripOfItsOwn(steps, i, ctx, state)
  local step, held, flight, back = steps[i], false, false, 0
  if not step.point then return nil end
  for _, e in ipairs(step.elements) do
    if blocks(e, ctx, state) then
      if e.kind == "fp" then
        flight = true
      elseif e.kind == "accept" and state.Held and state:Held(e.questId) then
        local level = state:Held(e.questId)
        held, back = true, math.max(back, type(level) == "number" and level or math.huge)
      else
        return nil
      end
    end
  end
  local map = state.MapId and state:MapId()
  if flight and (ctx.mark and ctx.mark.led == step.id or beside(steps, i, ctx, state, map) and not tooEarly(step, state, map)) or held and map == step.point.uiMapId then return nil end
  return held and "threat" or "far", back
end

function Port.FlightOnly(step, ctx, state)
  local flight = false
  for _, e in ipairs(step.elements) do
    if blocks(e, ctx, state) then
      if e.kind ~= "fp" then return false end
      flight = true
    end
  end
  return flight
end

local function grindLevel(step, ctx, state)
  local level = 0
  for _, e in ipairs(step.elements) do
    if e.kind == "xp" and blocks(e, ctx, state) then level = math.max(level, e.level or 0) end
  end
  return level
end

local function onlyGrind(step, ctx, state)
  for _, e in ipairs(step.elements) do
    if blocks(e, ctx, state) and e.kind ~= "xp" then return false end
  end
  return true
end

-- Port.Left's choice when a step has more than one reason: the lower wins.
local LEFT_RANK = { grey = 1, red = 2, abandoned = 3, threat = 4 }

--- Why a step that applies has no open element though a quest element on it is not done: "grey", "red" or
--- "abandoned" (Port.Element's second return; in that order when several), nil when it has none such.
function Port.Left(step, ctx, state)
  local found
  for _, element in ipairs(step.elements) do
    local _, why = Port.Element(element, ctx, state)
    if blocks(element, ctx, state) then return nil end
    if why and (not found or LEFT_RANK[why] < LEFT_RANK[found]) then found = why end
  end
  return found
end

-- D49: the walk passes a guide's remaining steps once more than this share of their quest work, weighed by the
-- experience each quest pays now (state:Worth; 1 each when the state cannot tell), is grey. Basis: owner decision D49
-- (">50% by expected XP"), the same half as REALIGN_GREY_SHARE.
Port.SECTION_GREY_SHARE = 0.5

-- The quest work a step holds for the section rule: accepts of quests neither taken nor done (nor abandoned), and
-- objectives and turn-ins of quests in the log; each quest once per section (`seen`). Calls fn(questId, logged).
local function sectionWork(step, ctx, state, seen, fn)
  for _, e in ipairs(step.elements) do
    local q = e.questId
    if q and not seen[q] and applies(e.filter, ctx) and not state:Done(q) then
      local logged = state:InLog(q)
      if (e.kind == "accept" and not logged and not (state.Abandoned and state:Abandoned(q)))
        or ((e.kind == "complete" or e.kind == "turnin") and logged) then
        seen[q] = true
        fn(q, logged)
      end
    end
  end
end

--- Whether the walk passes the steps of steps[i]'s guide from i on (D49): more than SECTION_GREY_SHARE of their quest
--- work, by experience, is grey (state:Grey). The steps that hold open work of a quest in the log stay (Port.Kept).
--- A state with no Grey never passes a section.
function Port.SectionGrey(steps, i, ctx, state)
  if not state.Grey then return false end
  local guide, grey, total, seen = steps[i].guide, 0, 0, {}
  for j = i, #steps do
    local step = steps[j]
    if step.guide ~= guide then break end
    if not aside(step) and not Port.Skipped(step, ctx) and Port.Applies(step, ctx, state) then
      sectionWork(step, ctx, state, seen, function(q, logged)
        if logged then return end
        local worth = state.Worth and state:Worth(q) or 1
        if worth <= 0 then worth = 1 end
        total = total + worth
        if state:Grey(q) then grey = grey + worth end
      end)
    end
  end
  return total > 0 and grey > total * Port.SECTION_GREY_SHARE
end

-- The level gates RestedXP authors on a step (.maxlevel, .xp N skip, .xp <N skip) and its grind steps (.xp N): with
-- "Skip overleveled steps" (RXPGuides enableXpStepSkipping, on by default; LevelCheck and the maxlevel element) those
-- gates decide such a step, so the grey-section rule leaves it to them.
local LEVEL_GUARDS = { maxlevel = true, minlevel = true, belowlevel = true }

--- Whether a step in a section the walk passes (Port.SectionGrey) stays: RestedXP gates it by level (it stands or goes
--- by its own gate), or it holds an open objective or turn-in of a quest in the log.
function Port.Kept(step, ctx, state)
  for _, g in ipairs(step.guards or {}) do
    if LEVEL_GUARDS[g.kind] and applies(g.filter, ctx) then return true end
  end
  for _, e in ipairs(step.elements) do
    if e.kind == "xp" then return true end
  end
  for _, e in ipairs(step.elements) do
    local status = (e.kind == "complete" or e.kind == "turnin") and e.questId and state:InLog(e.questId)
      and Port.Element(e, ctx, state)
    if status == "open" or status == "unfinished" then
      return true
    end
  end
  return false
end

--- Up to n steps to do, from now on, each { step, position }, as RestedXP walks a guide: from the saved mark
--- (Port.Start), each step that applies and has an open quest, xp or flight path element, in order. The walk passes a
--- step whose elements are done, whose guards or filter leave it out, or that the player set aside; a step done
--- before the walk reaches it (a quest taken early, a flight path learned early) is passed when reached, never
--- jumped to, so an open step before it is never left behind. An accept the player cannot take yet (state:Waits)
--- never blocks, and neither does a grey quest or an abandoned accept (Port.Element). The first also carries `passed`:
--- those accepts on the steps from ctx.mark.from (else the start) up to it, which is why the route moved on; and
--- `skipped`: { { position, id, why } } for the steps from the start up to it left only because their quests are grey, red or
--- abandoned (Port.Left). The first's position is the mark to save.
function Port.Upcoming(steps, ctx, state, n)
  if steps[1] and steps[1].variant == "aggregate" then return upcomingAggregate(steps, ctx, state, n, state:Level()) end
  local start, out = Port.Start(steps, ctx, state), {}
  local skipped, waiting = {}, {}
  local section, greySection
  for i = start, #steps do
    if steps[i].guide ~= section then
      section, greySection = steps[i].guide, Port.SectionGrey(steps, i, ctx, state)
    end
    local count = openCount(steps[i], ctx, state)
    if count and count > 0 and greySection and not Port.Kept(steps[i], ctx, state) then
      if not out[1] then skipped[#skipped + 1] = { position = i, id = steps[i].id, why = "section" } end
      count = 0
    end
    local alone, back
    if (count or 0) > 0 then alone, back = noTripOfItsOwn(steps, i, ctx, state) end
    if alone then
      waiting[#waiting + 1] = { step = steps[i], position = i, why = alone, back = back }
    elseif (count or 0) > 0 and waiting[1] and onlyGrind(steps[i], ctx, state) then
      local level = grindLevel(steps[i], ctx, state)
      for _, w in ipairs(waiting) do w.later = w.later or (w.why == "threat" and w.back <= level) end
      waiting[#waiting + 1] = { step = steps[i], position = i }
    elseif (count or 0) > 0 then
      local point = steps[i].point
      for _, w in ipairs(waiting) do
        if not w.why or not w.later and (not point or w.step.point.uiMapId == point.uiMapId) then
          out[#out + 1] = { step = w.step, position = w.position }
        elseif not out[1] then
          skipped[#skipped + 1] = { position = w.position, id = w.step.id, why = w.why }
        end
      end
      waiting = {}
      out[#out + 1] = { step = steps[i], position = i }
      if #out >= n then break end
    elseif count and not out[1] then
      local why = Port.Left(steps[i], ctx, state)
      if why then skipped[#skipped + 1] = { position = i, id = steps[i].id, why = why } end
    end
  end
  for _, w in ipairs(waiting) do
    if not w.why then out[#out + 1] = w end
  end
  for i = #out, n + 1, -1 do out[i] = nil end
  table.sort(skipped, function(a, b) return a.position < b.position end)
  if out[1] then
    out[1].skipped, out[1].start = skipped, start
    local from = ctx.mark and Port.Find(steps, ctx.mark.from) or start
    if from > start then from = start end
    local passed = {}
    for i = from, out[1].position - 1 do
      if openCount(steps[i], ctx, state) then
        for _, element in ipairs(steps[i].elements) do
          if Port.Element(element, ctx, state) == "unavailable" then passed[#passed + 1] = element end
        end
      end
    end
    out[1].passed = passed
  end
  return out
end

--- { [questId] = true } for the quests the walk from `position` on will act on (the one rule behind the Quests tab's
--- "on the route" and Port.Behind): a quest in the log only through an open objective or turn-in, any other through an
--- open accept or one it cannot take yet ("unavailable"), on a step the walk does (it applies, is not set aside,
--- optional or completewith, and is not passed with a grey section, Port.SectionGrey). A grey quest, an abandoned
--- accept, or an accept of a quest already taken is no work.
function Port.Ahead(steps, ctx, state, position)
  local out, at, section, greySection = {}, {}, nil, false
  for i = position, #steps do
    local step = steps[i]
    if step.guide ~= section then section, greySection = step.guide, Port.SectionGrey(steps, i, ctx, state) end
    if openCount(step, ctx, state) and not (greySection and not Port.Kept(step, ctx, state)) then
      for _, e in ipairs(step.elements) do
        local q = e.questId
        if q and not out[q] then
          local status = Port.Element(e, ctx, state)
          local logged = state:InLog(q)
          if (logged and (e.kind == "complete" or e.kind == "turnin") and (status == "open" or status == "unfinished"))
            or (not logged and e.kind == "accept" and (status == "open" or status == "unavailable")) then
            out[q], at[q] = true, i
          end
        end
      end
    end
  end
  return out, at
end

--- The steps behind `position` (the route's current step) that hold an open objective or turn-in of a quest in the
--- player's log which no counted element from `position` on names, in route order: { { step, position, quests } }.
--- The route never walks back to them; they keep the quest on the route (Route:Uses), and a finished one is offered
--- as a turn-in on the way (Port.Priority). Steps that do not apply or that the player set aside are left out.
function Port.Behind(steps, ctx, state, position)
  if steps[1] and steps[1].variant == "aggregate" then return {} end
  local ahead = Port.Ahead(steps, ctx, state, position)
  local out = {}
  for i = 1, math.min(position - 1, #steps) do
    local step = steps[i]
    if openCount(step, ctx, state) then
      local quests, seen = {}, {}
      for _, element in ipairs(step.elements) do
        local q = element.questId
        local status = Port.Element(element, ctx, state)
        if (element.kind == "complete" or element.kind == "turnin") and not ahead[q] and not seen[q]
          and (status == "open" or status == "unfinished") then
          seen[q], quests[#quests + 1] = true, q
        end
      end
      if #quests > 0 then out[#out + 1] = { step = step, position = i, quests = quests } end
    end
  end
  return out
end

-- Realign's danger and grey bounds: a step is never landed on when one of its open quests is more than RED levels
-- above the player (Basis: owner's brief, "not more than 3 above"; the game colours 3-4 above orange, 5+ red). The walk
-- passes such accepts too (Port.Element, D51).
Port.REALIGN_RED = 3

-- Realign goes to a quest already in the log only when it pays full experience: quest level >= player level -
-- REALIGN_FULL. Basis: the quest experience penalty (Features/Quests/Rules.lua Rules.Xp) cuts the experience of a quest
-- more than 5 levels below the player, down to Forever's floor of half (Rules.XP_FLOOR) from 7 below.
Port.REALIGN_FULL = 5

-- A guide's steps from a Realign candidate on are mostly grey when more than this share of their quest work (accepts of
-- quests not taken, objectives and turn-ins of quests in the log, of known level) is grey. Basis: owner's brief ("never
-- land on a step whose whole guide section ahead is mostly grey"); half is where most of the section pays grey xp.
Port.REALIGN_GREY_SHARE = 0.5

-- D48's travel weighing: seconds of work at a step (talking, handing in) added to its travel, and the travel counted for
-- a step whose place cannot be measured (another continent, no point). Basis: judgment (a minute at a quest giver; a
-- quarter hour is about a zone and a flight away).
Port.REALIGN_WORK, Port.REALIGN_FAR = 60, 900

-- Whether the steps of steps[i]'s guide from i on are mostly grey (REALIGN_GREY_SHARE) for quests below `greyBelow`.
local function mostlyGrey(steps, i, ctx, state, look, greyBelow)
  local guide, grey, total = steps[i].guide, 0, 0
  for j = i, #steps do
    local step = steps[j]
    if step.guide ~= guide then break end
    if not aside(step) and not Port.Skipped(step, ctx) and Port.Applies(step, ctx, state) then
      for _, e in ipairs(step.elements) do
        local q = e.questId
        local work = q and applies(e.filter, ctx) and not state:Done(q)
          and ((e.kind == "accept" and not state:InLog(q) and not (state.Abandoned and state:Abandoned(q)))
            or ((e.kind == "complete" or e.kind == "turnin") and state:InLog(q)))
        local l = work and look.level and look.level(q)
        if l then
          total = total + 1
          if l < greyBelow then grey = grey + 1 end
        end
      end
    end
  end
  return total > 0 and grey > total * Port.REALIGN_GREY_SHARE
end

--- Where Realign puts this character for the fastest leveling, over the steps that apply (the guides' #maxlevel, the
--- steps' filters and guards), are not set aside and have an open element (Port.Element: never a grey quest or an
--- abandoned accept), passing every step whose guide is mostly grey from it on (REALIGN_GREY_SHARE) or that has an open
--- accept above the player's level + REALIGN_RED: first the earliest step with an open objective or turn-in of a quest
--- in the log that pays full experience (REALIGN_FULL; no pickup travel), else the earliest with an open accept of a
--- quest of known level and not grey. Grey is the game's rule (QuestieLib GetDifficultyColor): quest level < player level -
--- greenRange. look = { level = function(questId) -> quest level or nil, greenRange }. Returns the position, the step
--- and why ("log" | "new"), or nil when no step qualifies. Steps without a quest (xp, flight paths, hints) are passed.
function Port.Realign(steps, ctx, state, look)
  local level = state:Level()
  local grey, red = level - (look.greenRange or 5), level + Port.REALIGN_RED
  local weigh = look.xp ~= nil
  local fresh, best, behind = nil, {}, {}
  local bar = 0
  for i, step in ipairs(steps) do
    if (openCount(step, ctx, state) or 0) > 0 then
      local serves, fit, tooHigh, worth, counted, quests = false, false, false, 0, {}, {}
      for _, element in ipairs(step.elements) do
        local id = element.questId
        if id and Port.Element(element, ctx, state) == "open" then
          local q = look.level and look.level(id)
          local pays = false
          if state:InLog(id) then
            if element.kind ~= "accept" and q ~= nil and q >= level - Port.REALIGN_FULL then serves, pays = true, true end
          else
            if q ~= nil and q >= grey then fit, pays = true, true end
            if q ~= nil and q > red then tooHigh = true end
          end
          if pays and not counted[id] then
            counted[id], quests[#quests + 1] = true, id
            if weigh then worth = worth + (look.xp(id) or 0) end
          end
        end
      end
      local back = look.from ~= nil and i < look.from
      local seconds = weigh and look.seconds and look.seconds(step) or nil
      local score = weigh and worth / ((seconds or Port.REALIGN_FAR) + Port.REALIGN_WORK) or 0
      if weigh and i == look.from then bar = score end
      if (serves or (fit and (weigh or not fresh))) and not tooHigh and not mostlyGrey(steps, i, ctx, state, look, grey) then
        if back then
          if serves and weigh and worth > 0 and worth >= (look.least or 0) then
            behind[#behind + 1] = { position = i, step = step, quests = quests, worth = worth, seconds = seconds, score = score }
          end
        elseif not weigh then
          if serves then return i, step, "log", {} end
          fresh = i
        else
          local why = serves and "log" or "new"
          if not best[why] or score > best[why].score then best[why] = { i = i, score = score } end
        end
      end
    end
  end
  local pick = best.log or best.new
  if pick then bar = math.max(bar, pick.score) end
  local aside = {}
  for _, b in ipairs(behind) do
    if b.score >= bar then aside[#aside + 1] = b end
  end
  table.sort(aside, function(a, b)
    if (a.seconds == nil) ~= (b.seconds == nil) then return a.seconds ~= nil end
    if a.seconds ~= b.seconds then return a.seconds < b.seconds end
    return a.position < b.position
  end)
  if pick then return pick.i, steps[pick.i], best.log and "log" or "new", aside end
  if fresh then return fresh, steps[fresh], "new", aside end
  return nil, nil, nil, aside
end

--- The step to do now, its position, the elements passed on the way, the steps left as grey or abandoned and the
--- position the walk started from (Port.Upcoming's first).
function Port.Current(steps, ctx, state)
  local first = Port.Upcoming(steps, ctx, state, 1)[1]
  if first then return first.step, first.position, first.passed, first.skipped, first.start end
  return nil
end

function Port.Passed(steps, from, to, ctx, state)
  local out = {}
  for i = from, to - 1 do
    local step = steps[i]
    if not aside(step) and not Port.Skipped(step, ctx) and mayApply(step, ctx, state) then
      for _, e in ipairs(step.elements) do
        local q = e.questId
        if e.kind == "accept" and not e.noCount and applies(e.filter, ctx) and not state:Done(q) and not state:InLog(q)
          and not (state.Abandoned and state:Abandoned(q)) and not (state.Grey and state:Grey(q)) then
          local wait = state.Waits and state:Waits(q)
          if tooHigh(q, state) then
            out[q] = true
          elseif wait and wait.needs then
            out[q] = "waits"
          elseif state.Held and state:Held(q) then
            out[q] = "held"
          end
        end
      end
    end
  end
  return out
end

--- Of the accepts passed earlier (`passed`, Port.Passed), those the walk would stop at now (Port.Element) and no threat holds; sorted by id.
--- They come back as stops on the way or the Later: line (Port.Priority input.red), never by moving the mark back (D51).
function Port.RedBack(passed, state)
  local out = {}
  for q in pairs(passed or {}) do
    if Port.Element({ kind = "accept", questId = q }, {}, state) == "open" and not (state.Held and state:Held(q)) then out[#out + 1] = q end
  end
  table.sort(out)
  return out
end

-- Whether a step has an element that counts for progress (Port.Element answers for it).
local function counted(step, ctx, state)
  for _, element in ipairs(step.elements) do
    if Port.Element(element, ctx, state) ~= nil then return true end
  end
  return false
end

local COMPLETEWITH_REACH = 40
local labelsOf = setmetatable({}, { __mode = "k" })

local function hasLabel(step, label)
  if step.label == label then return true end
  for _, carried in ipairs(step.carriedLabels or {}) do
    if carried == label then return true end
  end
  return false
end

local function labels(steps)
  local found = labelsOf[steps]
  if not found then
    found = {}
    for i, step in ipairs(steps) do
      if step.label and not found[step.label] then found[step.label] = i end
      for _, carried in ipairs(step.carriedLabels or {}) do found[carried] = found[carried] or i end
    end
    labelsOf[steps] = found
  end
  return found
end

local function zoneOf(steps, i)
  local guide = steps[i].guide
  for d = 1, #steps do
    local before, after = steps[i - d], steps[i + d]
    if not (before and before.guide == guide) and not (after and after.guide == guide) then return nil end
    for _, s in ipairs({ before, after }) do
      if s and s.guide == guide and s.point and s.point.uiMapId then return s.point.uiMapId end
    end
  end
  return nil
end

local function completewithTarget(steps, i)
  local label, guide = steps[i].completewith, steps[i].guide
  if label == "next" then return i + 1 end
  for j = i + 1, #steps do
    if steps[j].guide ~= guide then return nil end
    if hasLabel(steps[j], label) then return j end
  end
  return nil
end

local function turninOnRoute(steps, ctx, state, questId)
  for j = 1, #steps do
    local step = steps[j]
    for _, e in ipairs(step.elements) do
      if e.kind == "turnin" and e.questId == questId and applies(e.filter, ctx) and not Port.Skipped(step, ctx)
        and Port.Applies(step, ctx, state) then
        return true
      end
    end
  end
  return false
end

function Port.Also(steps, ctx, state, position, mapId)
  if not mapId or not steps[position] then return nil end
  local working = {}
  for _, e in ipairs(steps[position].elements) do
    if e.kind == "complete" and e.questId then working[e.questId] = true end
  end
  local closed
  for i = position, 1, -1 do
    local step = steps[i]
    if step.completewith and not step.optional then
      for _, e in ipairs(step.elements) do
        local text = step.text or e.text
        if e.kind == "complete" and e.questId and text and not working[e.questId] and Port.Element(e, ctx, state) == "open"
          and zoneOf(steps, i) == mapId and not Port.Skipped(step, ctx) and Port.Applies(step, ctx, state) then
          local target = completewithTarget(steps, i)
          local found = { position = i, step = step, text = text, questId = e.questId, objective = e.objective }
          if not (target and target <= position) then return found end
          if not closed and turninOnRoute(steps, ctx, state, e.questId) then closed = found end
        end
      end
    end
  end
  return closed
end

function Port.Window(steps, ctx, state)
  local upcoming = Port.Upcoming(steps, ctx, state, 2)
  local out, seen = {}, {}
  local function add(i, part)
    if seen[i] then return end
    seen[i] = true
    out[#out + 1] = { step = steps[i], part = part, position = i }
  end
  local function hintsBefore(position, stop, part)
    for i = position - 1, stop + 1, -1 do
      local step = steps[i]
      if counted(step, ctx, state) then return end
      if Port.Applies(step, ctx, state) then add(i, part) end
    end
  end
  local first = upcoming[1]
  if not first then return out end
  hintsBefore(first.position, 0, 1)
  local byLabel = labels(steps)
  for i = first.position - 1, math.max(1, first.position - COMPLETEWITH_REACH), -1 do
    local step = steps[i]
    local labelled = step.completewith ~= "next" and byLabel[step.completewith or ""]
    if labelled and labelled >= first.position and not counted(step, ctx, state) and Port.Applies(step, ctx, state) then add(i, 1) end
  end
  add(first.position, 1)
  local second = upcoming[2]
  if second then
    hintsBefore(second.position, first.position, 2)
    add(second.position, 2)
  end
  table.sort(out, function(a, b) return a.position < b.position end)
  return out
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

-- Training stops and class quests put ahead of the guide's step. Yards a stop may add to the walk to the next route
-- step (Guide.Detour): a key spell's trainer within KEY_DETOUR, a minor spell's within MINOR_DETOUR (about the same
-- town), a class quest within KEY_DETOUR. Basis: judgment (a zone is about 1000-3000 yards across).
local KEY_DETOUR, MINOR_DETOUR = 800, 200
-- A key class quest's limit on the way: about twice KEY_DETOUR, the quest itself being what the plan waits on.
-- Basis: judgment, to tune in play.
local KEY_QUEST_DETOUR = 2 * KEY_DETOUR
-- A stop the route shows now keeps its place up to STAY times its limit, so a walk along the limit never swaps it with
-- the guide's step and back. Basis: judgment (wide enough for a walk around one mob camp).
local STAY = 1.5
-- Yards a finished quest's finisher may add to the walk and still be turned in on the way (the quest log triage and the
-- route's turn-in stop). Basis: judgment (between a minor and a key spell's trainer: a short walk off the road).
Port.TURNIN_DETOUR = 400
-- Yards an open objective of a quest in the log may add to the walk to the next step and still be offered on the way
-- (D46, finding 6). Basis: the turn-in stop's TURNIN_DETOUR, so finishing and handing in share one reach.
Port.WORK_DETOUR = Port.TURNIN_DETOUR

function Port.OffMap(point, w, input)
  local map = point and point.uiMapId
  if not (input.maps and next(input.maps) and map) or input.maps[map] then return nil end
  local function near(p)
    return p and w and p.inst == w.inst and math.sqrt((p.x - w.x) ^ 2 + (p.y - w.y) ^ 2) <= KEY_DETOUR
  end
  return (near(input.player) or near(input.step)) and "border" or "far"
end

function Port.Sample(points, n)
  local size = #(points or {})
  if size <= n then return points or {} end
  local out = {}
  for i = 1, n do out[i] = points[math.floor((i - 1) * size / n) + 1] end
  return out
end

function Port.OnTheWay(points, ends)
  local best = math.huge
  for _, e in ipairs(ends or {}) do
    for i = 1, #points do
      local yards = ns.RouteGuide.Detour(points[i], e, points[i + 1])
      if yards < best then best = yards end
    end
  end
  return best
end

local function mapPoint(p) return p and { uiMapId = p.uiMapId, zx = p.x, zy = p.y } or nil end

local function inserted(id, label, text, reason, point, elements)
  return { id = id, guide = "Tauracle", index = 0, variant = "inserted", label = label, elements = elements or {}, guards = {},
    warnings = {}, text = text, reason = reason, point = mapPoint(point) }
end
Port.Inserted = inserted

-- How a place's town (a trainer's, or a class quest's map) is quickly reached: "hearth" (the hearthstone ready and
-- bound in a place on its map), "fly" (a known flight path to the town), or nil.
local function trip(t, hearth)
  local place = hearth and hearth.ready and hearth.place
  if place and (place == t.town or (t.places or {})[place]) then return "hearth" end
  if t.flight then return "fly" end
  return nil
end

-- The trainer to go to: one on the player's own map (`here`) first, then the shortest detour, then the id; and its
-- detour.
local function nearestTrainer(trainers, player, step, detour)
  local nearest, yards
  for _, t in ipairs(trainers or {}) do
    local d = detour(player, t.world, step)
    local better = not nearest or (t.here and not nearest.here)
      or ((t.here == true) == (nearest.here == true) and (d < yards or (d == yards and t.id < nearest.id)))
    if better then nearest, yards = t, d end
  end
  return nearest, yards
end

-- Where a stop speeds leveling, the one reach rule of training stops and class quests. Over `places` (trainers, or a
-- class quest's own point: { id, world, here?, town?, places?, flight? }): the nearest (nearestTrainer) when on the
-- player's map or within `limit` yards of the walk (STAY times that while the route shows its stop, `shown` being the
-- shown stop's id and `kind` its id prefix); else, for a key stop only, the one a quick trip reaches (the hearth over
-- a flight, then the shortest detour, then the id). Returns the place, its detour and the trip ("hearth" | "fly" | nil
-- when near); nil when no place speeds leveling. Also returns the nearest and its detour.
local function reach(places, input, detour, limit, key, kind, shown)
  local nearest, yards = nearestTrainer(places, input.player, input.step, detour)
  local kept = nearest and shown ~= nil and shown == kind .. nearest.id
  if nearest and (nearest.here or yards <= limit * (kept and STAY or 1)) then return nearest, yards, nil, nearest, yards end
  if not key then return nil, nil, nil, nearest, yards end
  local quick, how, d, cost
  for _, t in ipairs(places or {}) do
    local h = trip(t, input.hearth)
    local dt = detour(input.player, t.world, input.step)
    local ct = dt
    if h == "fly" and t.landing and t.world and t.landing.inst == t.world.inst then
      ct = detour(input.player, t.landing, input.step) + detour(t.landing, t.world)
    end
    if h and (not quick or (h == "hearth" and how ~= "hearth") or (h == how and (ct < cost or (ct == cost and t.id < quick.id)))) then
      quick, how, d, cost = t, h, dt, ct
    end
  end
  return quick, d, how, nearest, yards
end

-- The travel leg of a stop at `t` reached by trip `how` ("hearth" | "fly"); the flight automation flies to `fly.to`
-- (the taxi name of the flight master serving `t`) from any flight master.
local function travel(s, t, how, hearth)
  s.fly, s.trip = { to = t.flight, town = t.town }, how
  if how == "hearth" then s.travel = "Use your hearthstone: it is bound in " .. hearth.place end
  if how == "fly" then s.travel = "Fly to " .. t.town .. " from a flight master (you know its flight path)" end
  return s
end

-- The stop at trainer `t`, its id `kind` .. the trainer's id. `how` ("hearth" | "fly") is the quick trip to its town,
-- named as the travel leg.
local function trainStop(kind, t, reason, text, how, hearth)
  return travel(inserted(kind .. t.id, "Train", text or ("Train at " .. t.name), reason, t.point), t, how, hearth)
end

--- The stop at the class trainer the player asked for (a spell row of the Training tab): the nearest, as Priority
--- picks it (own map first, then the shortest detour), reached by hearth or flight when it is off the player's map and
--- one serves it. Its id ("tauracle:chosen-train:<npcId>") is not the training stop's, so a skip of either leaves the
--- other. `name` is the spell; input is Priority's { player, step, detour?, hearth?, trainers }. nil without a trainer.
function Port.TrainerStop(input, name)
  local detour = input.detour or (ns.RouteGuide and ns.RouteGuide.Detour) or function() return math.huge end
  local t = nearestTrainer(input.trainers, input.player, input.step, detour)
  if not t then return nil end
  local how = not t.here and trip(t, input.hearth) or nil
  local text = how and string.format("Train %s: %s to %s", name, how, t.town)
  return trainStop("tauracle:chosen-train:", t, "Train: " .. name .. " (you chose it in the Training tab)", text, how, input.hearth)
end

Port.GOALS = {
  fast = { weigh = true, risky = true, holdShare = 1.5, keepAll = false },
  safe = { weigh = true, risky = false, holdShare = 1, keepAll = false },
  complete = { weigh = false, risky = false, holdShare = 1, keepAll = true },
}

function Port.Goal(goal) return Port.GOALS[goal] or Port.GOALS.fast end

function Port.Worth(w, bar, goal)
  local rule = Port.Goal(goal)
  if w.risky and not rule.risky then return false end
  if not rule.weigh or bar == nil then return true end
  return (w.perMinute or 0) > bar
end

--- The step the route puts ahead of the guide's now, or nil; and a note for the step line (a key spell is due but the
--- money is short: "need ..."). Pure: Features/Route/Service.lua gathers the input.
---   input = { stops (the switch), classQuests = "now" | "way" | "off" (the choice), player, step (world points: the player, the guide's step), named =
---     { [questId] = true } (quests the guide's steps from here on name), detour = Guide.Detour?, training =
---     Training:Priorities()?, hearth = { ready, place = the bind location's name }?, trainers = { { id, name, point =
---     MapPoint, world, here? = on the player's map, town? = the name of the trainer's map, places? = { [area name] =
---     true } on that map, flight? = the taxi name of a known flight master serving the trainer, landing? = its world point } }, quests = { { spellId, name, key, waited, questId, kind = "accept" |
---     "complete" | "turnin", questName, point?, world?, town?, places?, flight? (as a trainer's, for the point's map),
---     chain = { questId } } }, shown? = the id of the inserted stop the route shows now (kept up to STAY times its limit) }
--- Each stop goes by one reach rule (reach): within its limit, else for a key one a quick trip (hearth first, then
--- flight) to its town. Tiers, the lowest wins, then the shortest detour, then the id: 1 a key spell due more than a
--- level ago (any distance; the travel leg then names the dock or zone crossing), or a key class quest the player can
--- take within KEY_DETOUR or a quick trip away; 2 a key spell with a trainer within KEY_DETOUR or on the player's own
--- map (which wins over a nearer one), or else a quick trip to a trainer's town, from the level-up that makes it due (a
--- long-waited one far off takes the quick trip too, at tier 1, and its `travel` names the hearth or flight for the step
--- frame's travel leg); 3 a minor spell within MINOR_DETOUR, or a minor class quest within KEY_DETOUR, or a finished quest (`turnIns` on, input.turnins = { { questId, questName, point?, world?, by? (who takes it),
--- zone? } }) whose
--- finisher is within TURNIN_DETOUR, or a flight path the character lacks (`flightPaths` on, input.unlearned =
--- Flights:Unlearned's list) whose flight master is within TURNIN_DETOUR and not Port.FarFlight (input.maps, mapLevel,
--- level; each one left so goes into input.farFlights = { { id, name, why } } when given). A class quest or turn-in the guide names further on is left to the guide, so
--- taking it early never moves the route's mark past the steps between.
--- Class quests "way" (On the way) go by that rule, a key one within KEY_QUEST_DETOUR; "now" (Right away) puts each
--- one the guide does not name at tier 1, however far (past KEY_DETOUR a quick trip names the travel leg). On "way",
--- a third return is the class quest left for later when one is open but not offered: { questId, key, yards,
--- questName, zone?, point?, more = how many others wait, text = Port.Later's line }.
--- D51: input.red = { { questId, questName, world, point, zone?, why } } (Port.RedBack: accepts passed earlier that the
--- player can take now; why as Port.Passed gives it) are offered at tier 3 within WORK_DETOUR as an accept stop; with no class quest
--- left for later, the nearest other one becomes the Later: line (title "Quest, later"). The guide's later steps name
--- such a quest only for its turn-in, so `named` does not hold one back.
function Port.Priority(input)
  local detour = input.detour or (ns.RouteGuide and ns.RouteGuide.Detour) or function() return math.huge end
  local best, note
  local function offer(tier, yards, id, make)
    if not best or tier < best.tier or (tier == best.tier and (yards < best.yards or (yards == best.yards and id < best.id))) then
      best = { tier = tier, yards = yards, id = id, make = make }
    end
  end
  local training = input.training
  if input.stops and training then
    -- The reason states Training:CostLabel's cost of exactly the spells it lists, key spells first:
    -- "6 skills, 2g 43s at Thunder Bluff: Rip (key for your plan), also Rejuvenation, Moonfire".
    local function stop(t, d, tier, reason, how)
      offer(tier, d, "train:" .. t.id, function()
        local text = how and string.format("Train %s: %s to %s", table.concat(training.keyNames, ", "), how, t.town)
        return trainStop("tauracle:train:", t, reason, text, how, input.hearth)
      end)
    end
    local minorText = table.concat(training.minorNames, ", ")
    if #training.key > 0 then
      local keyText = table.concat(training.keyNames, ", ")
      local reason = training.keyCost .. ": " .. keyText .. " (key for your plan)"
      if training.minorAffordable and #training.minorNames > 0 then
        reason = training.allCost .. ": " .. keyText .. " (key for your plan), also " .. minorText
      end
      local t, d, how, nearest, yards = reach(input.trainers, input, detour, KEY_DETOUR, true, "tauracle:train:", input.shown)
      local tier = training.waited > 1 and 1 or 2
      if not training.affordable then
        note = string.format("Train %s once you have %s (need %s more)", keyText, training.priceText, training.needText)
      elseif t then
        stop(t, d, tier, reason, how)
      elseif nearest and tier == 1 then
        stop(nearest, yards, 1, reason)
      end
    elseif #training.minor > 0 and training.minorAffordable then
      local t, d = reach(input.trainers, input, detour, MINOR_DETOUR, false, "tauracle:train:", input.shown)
      if t then stop(t, d, 3, training.minorCost .. ": " .. minorText) end
    end
  end
  local mode, later, waiting = input.classQuests, nil, 0
  if mode == "now" or mode == "way" then
    for _, q in ipairs(input.quests or {}) do
      local named = false
      for _, id in ipairs(q.chain or { q.questId }) do named = named or (input.named or {})[id] == true end
      -- The quest's own point, with no `here`: a zone map spans thousands of yards, so only the detour or a trip counts.
      local at = { id = q.questId, world = q.world, town = q.town, places = q.places, flight = q.flight, landing = q.landing }
      local t, yards, how, away, _
      if mode == "now" then
        t, yards = at, detour(input.player, q.world, input.step)
        how = yards > KEY_DETOUR and trip(at, input.hearth) or nil
      else
        t, yards, how, _, away = reach({ at }, input, detour, q.key and KEY_QUEST_DETOUR or KEY_DETOUR, q.key, "tauracle:classquest:", input.shown)
      end
      if not named and t then
        offer((q.key or mode == "now") and 1 or 3, yards, "quest:" .. q.questId, function()
          local element = { kind = q.kind, questId = q.questId, text = q.questName }
          local s = inserted("tauracle:classquest:" .. q.questId, "Class quest", nil, "Class quest: " .. q.name .. (q.key and " (key for your plan)" or ""),
            q.point, { element })
          return how and travel(s, at, how, input.hearth) or s
        end)
      elseif not named then
        -- The one named for later: a key quest first, then the nearest, then the id.
        waiting = waiting + 1
        local key = q.key == true
        if not later or (key and not later.key) or (key == later.key and (away < later.yards or (away == later.yards and q.questId < later.questId))) then
          later = { questId = q.questId, key = key, yards = away, questName = q.questName, zone = q.town, point = q.point }
        end
      end
    end
  end
  if later then
    later.more = waiting - 1
    later.text = Port.Later(later)
  end
  local redLater, redWaiting = nil, 0
  for _, r in ipairs(input.red or {}) do
    local yards = detour(input.player, r.world, input.step)
    local off = Port.OffMap(r.point, r.world, input)
    if yards <= Port.WORK_DETOUR and off ~= "far" then
      offer(3, yards, "red:" .. r.questId, function()
        local where = (off and r.zone) and ("in " .. r.zone .. ", on your way") or "on your way"
        local why = r.why == "waits" and "passed while another quest came first" or r.why == "held" and "passed when it was too dangerous"
          or r.why == "failed" and "you failed it"
          or "passed when it was too high"
        return inserted("tauracle:red:" .. r.questId, "On the way", nil, "Pick up " .. r.questName .. " (" .. why .. "; " .. where .. ")",
          r.point, { { kind = "accept", questId = r.questId } })
      end)
    else
      redWaiting = redWaiting + 1
      if not redLater or yards < redLater.yards or (yards == redLater.yards and r.questId < redLater.questId) then
        redLater = { questId = r.questId, key = false, yards = yards, questName = r.questName, zone = r.zone, point = r.point }
      end
    end
  end
  if not later and redLater then
    later, redLater.more, redLater.title = redLater, redWaiting - 1, "Quest, later"
    later.text = "Later: pick up " .. later.questName .. (later.zone and (" (" .. later.zone .. ")") or "")
      .. (later.more > 0 and (" (+" .. later.more .. ")") or "")
  end
  for _, t in ipairs(input.turnIns and input.turnins or {}) do
    local yards = detour(input.player, t.world, input.step)
    if not (input.named or {})[t.questId] and yards <= Port.TURNIN_DETOUR and Port.OffMap(t.point, t.world, input) ~= "far" then
      offer(3, yards, "turnin:" .. t.questId, function()
        -- On the way from here only when the finisher is near the player; else it lies by the walk to the next step.
        local near = input.player and t.world and input.player.inst == t.world.inst
          and math.sqrt((input.player.x - t.world.x) ^ 2 + (input.player.y - t.world.y) ^ 2) <= KEY_DETOUR
        -- A finisher the quest's name already names ("Ziz Fizziks") is not named twice.
        local by = t.by and not string.find(t.questName, t.by, 1, true) and (" to " .. t.by) or ""
        -- The zone is named whether or not the data knows the finisher (an object, say, takes some quests).
        local what = (t.by or t.zone) and ("Turn in " .. t.questName .. by .. (t.zone and (" in " .. t.zone) or "")) or ("Turn in: " .. t.questName)
        return inserted("tauracle:turnin:" .. t.questId, "Turn in", nil, what .. (near and " (on the way)" or " (near your next step)"), t.point,
          { { kind = "turnin", questId = t.questId } })
      end)
    end
  end
  -- D46: open objectives of quests in the log (grey ones too) whose nearest place is a short detour, whether or not the
  -- guide names them later; finding 6: a quest the route never names, its talk objective included.
  for _, w in ipairs(input.work or {}) do
    local yards = detour(input.player, w.world, input.step)
    local off = Port.OffMap(w.point, w.world, input)
    if yards <= Port.WORK_DETOUR and off ~= "far" and Port.Worth(w, w.bar or input.bar, input.goal) then
      offer(3, yards, "work:" .. w.questId, function()
        local what = (w.talk and w.place) and ("Talk to " .. w.place .. ": " .. w.questName)
          or ("Finish " .. w.questName .. (w.place and (": " .. w.place) or ""))
        local where = (off and w.zone) and ("in " .. w.zone .. ", on your way") or "on your way"
        local s = inserted("tauracle:work:" .. w.questId, w.talk and "Talk" or "On the way", nil,
          what .. (w.why == "off-route" and (" (not on the route; " .. where .. ")") or (" (" .. where .. ")")), w.point,
          { { kind = "complete", questId = w.questId } })
        s.why = w.why
        return s
      end)
    end
  end
  for _, f in ipairs(input.flightPaths and input.unlearned or {}) do
    local yards = detour(input.player, f.world, input.step)
    local learn = input.learn == f.id
    local far = not learn and yards <= Port.TURNIN_DETOUR and Port.FarFlight(f, input)
    if far and input.farFlights then input.farFlights[#input.farFlights + 1] = { id = f.id, name = f.name, why = far } end
    if learn or (yards <= Port.TURNIN_DETOUR and not far) then
      offer(3, yards, "fp:" .. f.id, function()
        return inserted("tauracle:fp:" .. f.id, "Flight path", nil, Port.FlightPathText(f.town, f.name),
          f.point, { { kind = "fp", location = f.location } })
      end)
    end
  end
  return best and best.make() or nil, note, later
end

--- The flight path stop's text: "Get the <town> flight path (<master>)", the town's own leading "The" left out so the
--- article is said once ("Get the Sepulcher flight path (Karos Razok)").
function Port.FlightPathText(town, master)
  local place = string.gsub(town or "?", "^[Tt][Hh][Ee]%s+", "")
  return string.format("Get the %s flight path (%s)", place, master or "?")
end

--- Why a flight master a short detour away (Priority's flight path stop) is still no stop on the way, or nil when it is
--- one: "map" when input.maps ({ [uiMapId] = true }: the player's map and the next guide step's) does not hold its map,
--- so it serves neither where the player is nor where the route goes; "level" when its map's level (input.mapLevel(
--- uiMapId): the lowest level of a guide the route sends there, nil when none does) is above input.level + REALIGN_RED,
--- a zone the route reaches only later. Both apply only when the input carries them.
function Port.FarFlight(f, input)
  local map = f.point and f.point.uiMapId
  if input.maps and next(input.maps) and map and not input.maps[map] then return "map" end
  local level = input.mapLevel and map and input.mapLevel(map)
  if level and input.level and level > input.level + Port.REALIGN_RED then return "level" end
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
    if guide.variant == ctx.variant and (guide.faction == nil or guide.faction == ctx.faction) and applies(guide.filter, ctx) then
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

-- An absent quest giver (D47): the player within ABSENT_YARDS of the giver's place for ABSENT_SECONDS with no sighting.
-- Basis: owner decision D47 ("not seen within 40 yd of the step point for 15 s").
Port.ABSENT_YARDS, Port.ABSENT_SECONDS = 40, 15

local function bit(value, mask) return value ~= nil and math.floor(value / mask) % 2 == 1 end

-- Words in a guide step's text that say its NPC may be gone: { pattern, why }, matched lower-case in this order.
local ABSENT_WORDS = { { "escort", "escort" }, { "another player", "event" }, { "event", "event" }, { "respawn", "respawn" },
  { "patrol", "patrol" } }

--- Why the NPC an accept or turn-in element names may be away from its place, from data: "escort" (QuestieDB marks the
--- quest party-accept, questFlags 2, and completed by event, specialFlags 2: cmangos' escort quests; or the step's text
--- says escort), "event", "respawn" or "patrol" (the step's text), "patrol" (the NPC walks a QuestieDB path), "rare"
--- (QuestieDB rank 2 or 4); nil for an NPC that stands at its place. info = QuestSource:Quest, npc = QuestSource:Npc.
function Port.MayBeAbsent(step, element, info, npc)
  if element.kind ~= "accept" and element.kind ~= "turnin" then return nil end
  if info and bit(info.flags, 2) and bit(info.special, 2) then return "escort" end
  local text = string.lower(step.text or "")
  for _, w in ipairs(ABSENT_WORDS) do
    if string.find(text, w[1], 1, true) then return w[2] end
  end
  if npc and npc.paths then return "patrol" end
  if npc and (npc.rank == 2 or npc.rank == 4) then return "rare" end
  return nil
end

--- Whether a watched giver is absent now: watch = { since? (when the player came within ABSENT_YARDS of the giver's place,
--- cleared on leaving), seen? (the last sighting: nameplate, mouseover, target, a conversation), taken? (a conversation
--- with the giver that did not offer the step's quest), absent? (when an earlier call found the giver absent) }. Absent
--- once taken, or ABSENT_SECONDS near with no sighting since arriving; it stays absent (the player walks off to the
--- meanwhile step) until a sighting after that verdict. Returns "taken", "unseen" or nil.
function Port.Absent(watch, now)
  local seen = watch.seen or -math.huge
  if watch.taken and seen <= watch.taken then return "taken" end
  if watch.absent and seen < watch.absent then return "unseen" end
  if watch.since and now - watch.since >= Port.ABSENT_SECONDS and seen < watch.since then return "unseen" end
  return nil
end

local ABSENT_WHY = { escort = "escort under way or respawning", event = "event under way or respawning",
  respawn = "respawning", patrol = "patrolling or respawning", rare = "a rare spawn, not up now" }

--- The stop the route shows while the giver of `step` is absent: the walk's next step (`next`) as an inserted
--- "Meanwhile" stop, whose reason reads "Muglash is not here (escort under way or respawning). Meanwhile: <next step>".
--- The guide's step keeps the route's mark; it is shown again once the giver is seen.
function Port.Meanwhile(step, next, name, why, nextText, verdict)
  local reason = string.format("%s %s (%s). Meanwhile: %s", name or "The quest giver",
    verdict == "taken" and "does not offer the quest now" or "is not here", ABSENT_WHY[why] or ABSENT_WHY.respawn, nextText or next.text or "the next step")
  local s = inserted("tauracle:meanwhile:" .. tostring(next.id), "Meanwhile", next.text, reason, nil, next.elements)
  s.point, s.points, s.warnings, s.guards, s.absent = next.point, next.points, next.warnings or {}, next.guards or {}, step.id
  return s
end

Port.MEANWHILE_SECONDS = 90

function Port.MeanwhileStep(upcoming, look)
  for _, item in ipairs(upcoming or {}) do
    local seconds = look.seconds(item.step)
    if look.here ~= nil and look.zone(item.step) == look.here and seconds and seconds <= Port.MEANWHILE_SECONDS then return item end
  end
  return nil
end

function Port.SideStop(items)
  local near
  for _, it in ipairs(items or {}) do
    local better = not near
      or ((it.seconds ~= nil) and (near.seconds == nil or it.seconds < near.seconds))
      or (it.seconds == near.seconds and it.questId < near.questId)
    if better then near = it end
  end
  if not near then return nil end
  local what = near.kind == "turnin" and ("Turn in " .. near.questName) or ("Finish " .. near.questName)
  local s = inserted("tauracle:aside:" .. near.questId, "On the way", nil, what .. " (in your log; the route waits for you)", near.point,
    { { kind = near.kind, questId = near.questId } })
  s.why = "aside"
  return s
end

--- The step frame's dim line for a class quest left for later ({ questName, zone?, more = how many others wait }):
--- "Later: class quest The Great Cat Spirit (Darnassus) (+1)".
function Port.Later(later)
  return "Later: class quest " .. later.questName .. (later.zone and (" (" .. later.zone .. ")") or "")
    .. (later.more > 0 and (" (+" .. later.more .. ")") or "")
end

function Port.GroupOnly(step)
  for _, g in ipairs(step.guards or {}) do
    if g.kind == "group" then return true end
  end
  return false
end
local groupOnly = Port.GroupOnly

function Port.GroupLater(steps, ctx, state)
  if groupQuests(state) then return nil end
  local level = state:Level()
  local open = setmetatable({ GroupQuests = function() return true end }, { __index = state })
  local first, more, seen = nil, 0, {}
  for _, step in ipairs(steps or {}) do
    if step.variant == "aggregate" and step.ability and (step.first or 0) <= level and groupOnly(step) and not aside(step)
      and not Port.Skipped(step, ctx) and Port.Applies(step, ctx, open) then
      for _, e in ipairs(step.elements) do
        if e.kind == "accept" and not seen[e.questId] and Port.Element(e, ctx, open) == "open" then
          seen[e.questId] = true
          if first then more = more + 1 else first = { step = step, element = e } end
          break
        end
      end
    end
  end
  if not first then return nil end
  local name = string.gsub(first.element.text or ("quest " .. first.element.questId), " %(%d+ xp%)$", "")
  return { questId = first.element.questId, key = false, group = true, title = "Group quest, later", questName = name,
    point = first.step.point, more = more,
    text = "Later: group quest " .. name .. " (Group quests on the route is off)" .. (more > 0 and (" (+" .. more .. ")") or "") }
end

function Port.LeadKey(step)
  local e = step.elements and step.elements[1]
  return e and e.questId and table.concat({ tostring(step.id), tostring(e.kind), tostring(e.questId) }, "|") or nil
end

ns.RoutePort = Port
ns.Boot:Step("Features\\Route\\Port.lua")
