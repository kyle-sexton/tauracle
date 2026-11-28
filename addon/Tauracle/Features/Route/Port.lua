local _, ns = ...

local function applies(filter, ctx) return ns.RouteFilter.Applies(filter, ctx) end

local function firstLevel(name) return tonumber(string.match(name or "", "^(%d+)")) end
local function topLevel(name) return tonumber(string.match(name or "", "^%d+%-(%d+)")) end

local function nextGuide(guide, ctx, byName)
  for entry in string.gmatch(guide.next or "", "[^;]+") do
    local name, filter = string.match(entry, "^%s*(.-)%s*<<%s*(.-)%s*$")
    name = string.match(name or entry, "^%s*(.-)%s*$")
    name = string.match(name, "([^\\]+)$") or name
    if byName[name] and applies(filter, ctx) then return byName[name] end
  end
end

local Port = {}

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

local function reached(state, level, xp)
  local now = state:Level()
  if xp == nil then return now >= level end
  local into, needed = state:Xp()
  if xp >= 0 then return now > level or (now == level and into >= xp) end
  return now >= level or (now == level - 1 and needed - into <= -xp)
end

function Port.Element(element, ctx, state)
  if not applies(element.filter, ctx) then return nil end
  local kind, q = element.kind, element.questId
  if kind == "xp" then return reached(state, element.level, element.xp) and "done" or "open" end
  if kind == "fp" then
    local known = state.KnowsFlight and state:KnowsFlight(element.location)
    if known == nil then return nil end
    return known and "done" or "open"
  end
  if kind == "accept" then
    if state:Done(q) or state:InLog(q) then return "done" end
    return (state.Waits and state:Waits(q)) and "unavailable" or "open"
  end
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
  bindlocation = function(g, state)
    local bound = state.Bound and state:Bound(g.areaId)
    if bound == nil then return true end
    return bound == (g.reverse == true)
  end,
}

function Port.Applies(step, ctx, state)
  if not applies(step.filter, ctx) then return false end
  for _, guard in ipairs(step.guards or {}) do
    local check = GUARDS[guard.kind]
    if check and applies(guard.filter, ctx) and not check(guard, state) then return false end
  end
  return true
end

local KEY_SUFFIX = { accept = "a", turnin = "t", complete = "o" }

function Port.Key(step)
  for _, e in ipairs(step.elements or {}) do
    local suffix = KEY_SUFFIX[e.kind]
    if suffix and e.questId then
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

local function upcomingAggregate(steps, ctx, state, n, level)
  local out = {}
  for i, step in ipairs(steps) do
    if (step.top == nil or step.top >= level) and not step.optional and not step.completewith and not Port.Skipped(step, ctx)
      and Port.Applies(step, ctx, state) then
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
      if not Port.Skipped(step, ctx) then open[i] = count end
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
  if out[1] then
    local passed = {}
    for i = mark, out[1].position - 1 do
      local step = steps[i]
      if open[i] and not step.optional and not step.completewith then
        for _, element in ipairs(step.elements) do
          if Port.Element(element, ctx, state) == "unavailable" then passed[#passed + 1] = element end
        end
      end
    end
    out[1].passed = passed
  end
  return out
end

function Port.Current(steps, ctx, state)
  local first = Port.Upcoming(steps, ctx, state, 1)[1]
  if first then return first.step, first.position, first.passed end
  return nil
end

local function counted(step, ctx, state)
  for _, element in ipairs(step.elements) do
    if Port.Element(element, ctx, state) ~= nil then return true end
  end
  return false
end

local COMPLETEWITH_REACH = 40
local labelsOf = setmetatable({}, { __mode = "k" })

local function labels(steps)
  local found = labelsOf[steps]
  if not found then
    found = {}
    for i, step in ipairs(steps) do
      if step.label and not found[step.label] then found[step.label] = i end
    end
    labelsOf[steps] = found
  end
  return found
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

local KEY_DETOUR, MINOR_DETOUR = 800, 200
Port.TURNIN_DETOUR = 400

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

local function trip(t, hearth)
  local place = hearth and hearth.ready and hearth.place
  if place and (place == t.town or (t.places or {})[place]) then return "hearth" end
  if t.flight then return "fly" end
  return nil
end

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
    local nearest, yards
    for _, t in ipairs(input.trainers or {}) do
      local d = detour(input.player, t.world, input.step)
      if not yards or d < yards or (d == yards and t.id < nearest.id) then nearest, yards = t, d end
    end
    local function stop(t, d, tier, names, priceText, key, how)
      offer(tier, d, "train:" .. t.id, function()
        local reason = "Train: " .. table.concat(names, ", ") .. (key and " (key for your plan)" or "") .. ", " .. priceText
        local text = how and string.format("Train %s: %s to %s", table.concat(training.keyNames, ", "), how, t.town)
        local s = inserted("tauracle:train:" .. t.id, "Train", text or ("Train at " .. t.name), reason, t.point)
        if how == "hearth" then s.travel = "Use your hearthstone: it is bound in " .. input.hearth.place end
        if how == "fly" then s.travel = "Fly to " .. t.town .. " from a flight master (you know its flight path)" end
        return s
      end)
    end
    if #training.key > 0 then
      local keyText = table.concat(training.keyNames, ", ")
      local names = {}
      for _, n in ipairs(training.keyNames) do names[#names + 1] = n end
      if training.minorAffordable then for _, n in ipairs(training.minorNames) do names[#names + 1] = n end end
      local quick, how, d
      for _, t in ipairs(input.trainers or {}) do
        local h = trip(t, input.hearth)
        local dt = detour(input.player, t.world, input.step)
        if h and (not quick or (h == "hearth" and how ~= "hearth") or (h == how and (dt < d or (dt == d and t.id < quick.id)))) then
          quick, how, d = t, h, dt
        end
      end
      local tier = training.waited > 1 and 1 or 2
      if not training.affordable then
        note = string.format("Train %s once you have %s (need %s more)", keyText, training.priceText, training.needText)
      elseif nearest and yards <= KEY_DETOUR then
        stop(nearest, yards, tier, names, training.priceText, true)
      elseif quick then
        stop(quick, d, tier, names, training.priceText, true, how)
      elseif nearest and tier == 1 then
        stop(nearest, yards, 1, names, training.priceText, true)
      end
    elseif #training.minor > 0 and training.minorAffordable and nearest and yards <= MINOR_DETOUR then
      stop(nearest, yards, 3, training.minorNames, training.minorPriceText, false)
    end
  end
  if input.classQuests then
    for _, q in ipairs(input.quests or {}) do
      local named = false
      for _, id in ipairs(q.chain or { q.questId }) do named = named or (input.named or {})[id] == true end
      local yards = detour(input.player, q.world, input.step)
      if not named and (q.key or yards <= KEY_DETOUR) then
        offer(q.key and 1 or 3, yards, "quest:" .. q.questId, function()
          local element = { kind = q.kind, questId = q.questId, text = q.questName }
          return inserted("tauracle:classquest:" .. q.questId, "Class quest", nil, "Class quest: " .. q.name .. (q.key and " (key for your plan)" or ""),
            q.point, { element })
        end)
      end
    end
  end
  for _, t in ipairs(input.turnIns and input.turnins or {}) do
    local yards = detour(input.player, t.world, input.step)
    if not (input.named or {})[t.questId] and yards <= Port.TURNIN_DETOUR then
      offer(3, yards, "turnin:" .. t.questId, function()
        return inserted("tauracle:turnin:" .. t.questId, "Turn in", nil, "Turn in: " .. t.questName .. " (on the way)", t.point,
          { { kind = "turnin", questId = t.questId } })
      end)
    end
  end
  return best and best.make() or nil, note
end

ns.RoutePort = Port
ns.Boot:Step("Features\\Route\\Port.lua")
