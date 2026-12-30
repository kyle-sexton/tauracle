local _, ns = ...

local Port = ns.RoutePort
local aside, blocks, stands, mayApply, tooHigh = Port.IsAside, Port.Blocks, Port.Stands, Port.MayApply, Port.TooHigh

local function carried(step, state)
  for _, e in ipairs(step.elements) do
    if (e.kind == "complete" or e.kind == "turnin") and e.questId and state:InLog(e.questId) then return true end
  end
  return false
end

Port.AWAY_QUESTS = 5

local function takesQuest(step)
  local first = step.elements[1]
  return step.variant == "aggregate" and first ~= nil and first.kind == "accept"
end

local function walked(step, ctx, state, level)
  return (step.top == nil or step.top >= level or carried(step, state) or takesQuest(step)) and stands(step, ctx, state)
end

local function overByQuestLog(step, state)
  for _, e in ipairs(step.elements) do
    if not e.questId or (not state:Done(e.questId) and (e.kind == "accept" or state:InLog(e.questId))) then
      return false
    end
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
  if taken[e.questId] then return not e.noCount and ns.RouteFilter.Applies(e.filter, ctx) end
  return blocks(e, ctx, state)
end

local function awayPays(steps, ctx, state, level)
  if not heldHere(steps, ctx, state, level) then return true end
  local taken, counted, count = {}, {}, 0
  for _, step in ipairs(steps) do
    if step.away and walked(step, ctx, state, level) then
      for _, e in ipairs(step.elements) do
        local q = e.questId
        if
          q
          and e.kind == "accept"
          and Port.Element(e, ctx, state) == "open"
          and not (state.Held and state:Held(q))
        then
          taken[q] = true
        end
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

local function elementKey(e)
  if e.kind == "xp" then return "xp:" .. e.level .. ":" .. tostring(e.xp) end
  if e.kind == "fp" then return "fp:" .. tostring(e.location) end
  return e.kind .. ":" .. tostring(e.questId) .. ":" .. tostring(e.objective) .. ":" .. tostring(e.item)
end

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

function Port.Find(steps, id)
  if id == nil then return nil end
  for i, step in ipairs(steps) do
    if step.id == id then return i end
  end
  return nil
end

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
    if (s.why == "threat" or s.why == "far") and s.position > (shown or 0) then
      return s.position, steps[position].id
    end
  end
  return position
end

local function openCount(step, ctx, state)
  if not stands(step, ctx, state) then return nil end
  local count = 0
  for _, element in ipairs(step.elements) do
    if blocks(element, ctx, state) then count = count + 1 end
  end
  return count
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
  if
    flight
      and (ctx.mark and ctx.mark.led == step.id or beside(steps, i, ctx, state, map) and not tooEarly(step, state, map))
    or held and map == step.point.uiMapId
  then
    return nil
  end
  return held and "threat" or "far", back
end

local function blockedOnlyBy(kind, step, ctx, state)
  local found = false
  for _, e in ipairs(step.elements) do
    if blocks(e, ctx, state) then
      if e.kind ~= kind then return false end
      found = true
    end
  end
  return found
end

function Port.FlightOnly(step, ctx, state) return blockedOnlyBy("fp", step, ctx, state) end

local function grindLevel(step, ctx, state)
  local level = 0
  for _, e in ipairs(step.elements) do
    if e.kind == "xp" and blocks(e, ctx, state) then level = math.max(level, e.level or 0) end
  end
  return level
end

Port.SECTION_GRAY_SHARE = 0.5

local function questWork(e, ctx, state)
  local q = e.questId
  if not q or not ns.RouteFilter.Applies(e.filter, ctx) or state:Done(q) then return nil end
  local logged = state:InLog(q)
  if e.kind == "accept" and not logged and not (state.Abandoned and state:Abandoned(q)) then return q, false end
  if (e.kind == "complete" or e.kind == "turnin") and logged then return q, true end
  return nil
end

local function sectionWork(step, ctx, state, seen, fn)
  for _, e in ipairs(step.elements) do
    local q, logged = questWork(e, ctx, state)
    if q and not seen[q] then
      seen[q] = true
      fn(q, logged)
    end
  end
end

function Port.SectionGray(steps, i, ctx, state)
  if not state.Gray then return false end
  local guide, gray, total, seen = steps[i].guide, 0, 0, {}
  for j = i, #steps do
    local step = steps[j]
    if step.guide ~= guide then break end
    if stands(step, ctx, state) then
      sectionWork(step, ctx, state, seen, function(q, logged)
        if logged then return end
        local worth = state.Worth and state:Worth(q) or 1
        if worth <= 0 then worth = 1 end
        total = total + worth
        if state:Gray(q) then gray = gray + worth end
      end)
    end
  end
  return total > 0 and gray > total * Port.SECTION_GRAY_SHARE
end

local LEVEL_GUARDS = { maxlevel = true, minlevel = true, belowlevel = true }

function Port.Kept(step, ctx, state)
  for _, g in ipairs(step.guards or {}) do
    if LEVEL_GUARDS[g.kind] and ns.RouteFilter.Applies(g.filter, ctx) then return true end
  end
  for _, e in ipairs(step.elements) do
    if e.kind == "xp" then return true end
  end
  for _, e in ipairs(step.elements) do
    local status = (e.kind == "complete" or e.kind == "turnin")
      and e.questId
      and state:InLog(e.questId)
      and Port.Element(e, ctx, state)
    if status == "open" or status == "unfinished" then return true end
  end
  return false
end

local function flushWaiting(waiting, point, out, skipped)
  for _, w in ipairs(waiting) do
    if not w.why or not w.later and (not point or w.step.point.uiMapId == point.uiMapId) then
      out[#out + 1] = { step = w.step, position = w.position }
    elseif not out[1] then
      skipped[#skipped + 1] = { position = w.position, id = w.step.id, why = w.why }
    end
  end
end

local function passedUnavailable(steps, start, position, ctx, state)
  local from = ctx.mark and Port.Find(steps, ctx.mark.from) or start
  if from > start then from = start end
  local passed = {}
  for i = from, position - 1 do
    if openCount(steps[i], ctx, state) then
      for _, element in ipairs(steps[i].elements) do
        if Port.Element(element, ctx, state) == "unavailable" then passed[#passed + 1] = element end
      end
    end
  end
  return passed
end

local function markLaterThreats(waiting, level)
  for _, w in ipairs(waiting) do
    w.later = w.later or (w.why == "threat" and w.back <= level)
  end
end

local function finalizeUpcoming(steps, start, ctx, state, n, out, waiting, skipped)
  for _, w in ipairs(waiting) do
    if not w.why then out[#out + 1] = w end
  end
  for i = #out, n + 1, -1 do
    out[i] = nil
  end
  table.sort(skipped, function(a, b) return a.position < b.position end)
  if out[1] then
    out[1].skipped, out[1].start = skipped, start
    out[1].passed = passedUnavailable(steps, start, out[1].position, ctx, state)
  end
  return out
end

local function effectiveCount(step, i, ctx, state, graySection, out, skipped)
  local count = openCount(step, ctx, state)
  if count and count > 0 and graySection and not Port.Kept(step, ctx, state) then
    if not out[1] then skipped[#skipped + 1] = { position = i, id = step.id, why = "section" } end
    return 0
  end
  return count
end

function Port.Upcoming(steps, ctx, state, n)
  if steps[1] and steps[1].variant == "aggregate" then return upcomingAggregate(steps, ctx, state, n, state:Level()) end
  local start, out = Port.Start(steps, ctx, state), {}
  local skipped, waiting, section, graySection = {}, {}, nil, false
  for i = start, #steps do
    local step = steps[i]
    if step.guide ~= section then
      section, graySection = step.guide, Port.SectionGray(steps, i, ctx, state)
    end
    local count = effectiveCount(step, i, ctx, state, graySection, out, skipped)
    local open = count ~= nil and count > 0
    local alone, back = nil, nil
    if open then
      alone, back = noTripOfItsOwn(steps, i, ctx, state)
    end
    if alone then
      waiting[#waiting + 1] = { step = step, position = i, why = alone, back = back }
    elseif open and waiting[1] and blockedOnlyBy("xp", step, ctx, state) then
      markLaterThreats(waiting, grindLevel(step, ctx, state))
      waiting[#waiting + 1] = { step = step, position = i }
    elseif open then
      flushWaiting(waiting, step.point, out, skipped)
      waiting = {}
      out[#out + 1] = { step = step, position = i }
      if #out >= n then break end
    elseif count and not out[1] then
      local why = Port.Left(step, ctx, state)
      if why then skipped[#skipped + 1] = { position = i, id = step.id, why = why } end
    end
  end
  return finalizeUpcoming(steps, start, ctx, state, n, out, waiting, skipped)
end

function Port.Ahead(steps, ctx, state, position)
  local out, at, section, graySection = {}, {}, nil, false
  for i = position, #steps do
    local step = steps[i]
    if step.guide ~= section then
      section, graySection = step.guide, Port.SectionGray(steps, i, ctx, state)
    end
    if openCount(step, ctx, state) and not (graySection and not Port.Kept(step, ctx, state)) then
      for _, e in ipairs(step.elements) do
        local q = e.questId
        if q and not out[q] then
          local status = Port.Element(e, ctx, state)
          local logged = state:InLog(q)
          if
            (logged and (e.kind == "complete" or e.kind == "turnin") and (status == "open" or status == "unfinished"))
            or (not logged and e.kind == "accept" and (status == "open" or status == "unavailable"))
          then
            out[q], at[q] = true, i
          end
        end
      end
    end
  end
  return out, at
end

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
        if
          (element.kind == "complete" or element.kind == "turnin")
          and not ahead[q]
          and not seen[q]
          and (status == "open" or status == "unfinished")
        then
          seen[q], quests[#quests + 1] = true, q
        end
      end
      if #quests > 0 then out[#out + 1] = { step = step, position = i, quests = quests } end
    end
  end
  return out
end

Port.REALIGN_RED = 3

Port.REALIGN_FULL = 5

Port.REALIGN_GRAY_SHARE = 0.5

Port.REALIGN_WORK, Port.REALIGN_FAR = 60, 900

local function mostlyGrayFrom(steps, i, ctx, state, look, grayBelow)
  local out, last, gray, total = {}, i, 0, 0
  while steps[last + 1] and steps[last + 1].guide == steps[i].guide do
    last = last + 1
  end
  for j = last, i, -1 do
    local step = steps[j]
    if stands(step, ctx, state) then
      for _, e in ipairs(step.elements) do
        local q = questWork(e, ctx, state)
        local l = q and look.level and look.level(q)
        if l then
          total = total + 1
          if l < grayBelow then gray = gray + 1 end
        end
      end
    end
    out[j] = total > 0 and gray > total * Port.REALIGN_GRAY_SHARE
  end
  return out
end

local function weighRealignStep(step, ctx, state, look, level, gray, red, weigh)
  local serves, fit, overLevel, worth, counted, quests = false, false, false, 0, {}, {}
  for _, element in ipairs(step.elements) do
    local id = element.questId
    if id and Port.Element(element, ctx, state) == "open" then
      local q = look.level and look.level(id)
      local pays = false
      if state:InLog(id) then
        if element.kind ~= "accept" and q ~= nil and q >= level - Port.REALIGN_FULL then
          serves, pays = true, true
        end
      else
        if q ~= nil and q >= gray then
          fit, pays = true, true
        end
        if q ~= nil and q > red then overLevel = true end
      end
      if pays and not counted[id] then
        counted[id], quests[#quests + 1] = true, id
        if weigh then worth = worth + (look.xp(id) or 0) end
      end
    end
  end
  return serves, fit, overLevel, worth, quests
end

local function filterBehind(behind, bar)
  local others = {}
  for _, b in ipairs(behind) do
    if b.score >= bar then others[#others + 1] = b end
  end
  table.sort(others, function(a, b)
    if (a.seconds == nil) ~= (b.seconds == nil) then return a.seconds ~= nil end
    if a.seconds ~= b.seconds then return a.seconds < b.seconds end
    return a.position < b.position
  end)
  return others
end

local function recordRealignCandidate(state, i, step, serves, worth, quests, seconds, score, look)
  if look.from ~= nil and i < look.from then
    if serves and state.weigh and worth > 0 and worth >= (look.least or 0) then
      state.behind[#state.behind + 1] =
        { position = i, step = step, quests = quests, worth = worth, seconds = seconds, score = score }
    end
    return false
  end
  if not state.weigh then
    if serves then return true end
    state.fresh = i
    return false
  end
  local why = serves and "log" or "new"
  if not state.best[why] or score > state.best[why].score then state.best[why] = { i = i, score = score } end
  return false
end

local function stepRealignScore(step, weigh, look, worth)
  if not weigh then return nil, 0 end
  local seconds = look.seconds and look.seconds(step) or nil
  return seconds, worth / ((seconds or Port.REALIGN_FAR) + Port.REALIGN_WORK)
end

local function pickRealignResult(steps, acc)
  local pick = acc.best.log or acc.best.new
  if pick then acc.bar = math.max(acc.bar, pick.score) end
  local others = filterBehind(acc.behind, acc.bar)
  if pick then return pick.i, steps[pick.i], acc.best.log and "log" or "new", others end
  if acc.fresh then return acc.fresh, steps[acc.fresh], "new", others end
  return nil, nil, nil, others
end

function Port.Realign(steps, ctx, state, look)
  local level = state:Level()
  local gray, red, weigh = level - (look.greenRange or 5), level + Port.REALIGN_RED, look.xp ~= nil
  local mostlyGray = {}
  local acc = { weigh = weigh, fresh = nil, best = {}, behind = {}, bar = 0 }
  local function passes(i)
    if mostlyGray[i] == nil then mostlyGray = mostlyGrayFrom(steps, i, ctx, state, look, gray) end
    return mostlyGray[i]
  end
  for i, step in ipairs(steps) do
    if (openCount(step, ctx, state) or 0) > 0 then
      local serves, fit, overLevel, worth, quests = weighRealignStep(step, ctx, state, look, level, gray, red, weigh)
      local seconds, score = stepRealignScore(step, weigh, look, worth)
      if weigh and i == look.from then acc.bar = score end
      local eligible = (serves or (fit and (weigh or not acc.fresh))) and not overLevel and not passes(i)
      if eligible and recordRealignCandidate(acc, i, step, serves, worth, quests, seconds, score, look) then
        return i, step, "log", {}
      end
    end
  end
  return pickRealignResult(steps, acc)
end

function Port.Current(steps, ctx, state)
  local first = Port.Upcoming(steps, ctx, state, 1)[1]
  if first then return first.step, first.position, first.passed, first.skipped, first.start end
  return nil
end

local function passedAcceptWhy(e, ctx, state)
  local q = e.questId
  if
    e.kind ~= "accept"
    or e.noCount
    or not ns.RouteFilter.Applies(e.filter, ctx)
    or state:Done(q)
    or state:InLog(q)
    or (state.Abandoned and state:Abandoned(q))
    or (state.Gray and state:Gray(q))
  then
    return nil
  end
  if tooHigh(q, state) then return true end
  local wait = state.Waits and state:Waits(q)
  if wait and wait.needs then return "waits" end
  if state.Held and state:Held(q) then return "held" end
  return nil
end

function Port.Passed(steps, from, to, ctx, state)
  local out = {}
  for i = from, to - 1 do
    local step = steps[i]
    if not aside(step) and not Port.Skipped(step, ctx) and mayApply(step, ctx, state) then
      for _, e in ipairs(step.elements) do
        local why = passedAcceptWhy(e, ctx, state)
        if why then out[e.questId] = why end
      end
    end
  end
  return out
end

function Port.RedBack(passed, state)
  local out = {}
  for q in pairs(passed or {}) do
    if Port.Element({ kind = "accept", questId = q }, {}, state) == "open" and not (state.Held and state:Held(q)) then
      out[#out + 1] = q
    end
  end
  table.sort(out)
  return out
end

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
  for _, carriedLabel in ipairs(step.carriedLabels or {}) do
    if carriedLabel == label then return true end
  end
  return false
end

local function labels(steps)
  local found = labelsOf[steps]
  if not found then
    found = {}
    for i, step in ipairs(steps) do
      if step.label and not found[step.label] then found[step.label] = i end
      for _, carriedLabel in ipairs(step.carriedLabels or {}) do
        found[carriedLabel] = found[carriedLabel] or i
      end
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
      if
        e.kind == "turnin"
        and e.questId == questId
        and ns.RouteFilter.Applies(e.filter, ctx)
        and not Port.Skipped(step, ctx)
        and Port.Applies(step, ctx, state)
      then
        return true
      end
    end
  end
  return false
end

local function matchAlsoCandidate(step, i, e, steps, ctx, state, working, mapId)
  local text = step.text or e.text
  if
    e.kind ~= "complete"
    or not e.questId
    or not text
    or working[e.questId]
    or Port.Element(e, ctx, state) ~= "open"
    or zoneOf(steps, i) ~= mapId
    or Port.Skipped(step, ctx)
    or not Port.Applies(step, ctx, state)
  then
    return nil
  end
  return { position = i, step = step, text = text, questId = e.questId, objective = e.objective }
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
        local found = matchAlsoCandidate(step, i, e, steps, ctx, state, working, mapId)
        if found then
          local target = completewithTarget(steps, i)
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
    local labeled = step.completewith ~= "next" and byLabel[step.completewith or ""]
    if labeled and labeled >= first.position and not counted(step, ctx, state) and Port.Applies(step, ctx, state) then
      add(i, 1)
    end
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

ns.Boot:Step("Features\\Route\\Walk.lua")
