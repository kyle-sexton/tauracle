-- The Tauracle window's tabs as data. Each model is built from plain inputs only (Features/Window/Service.lua
-- gathers them from the slices), so a spec builds it from a hand-written table. A tab is a list of sections:
--   Section = { title, lines = { string }, actions? = { Action }, choice? = { label, value, choices, command } }
--   Action  = { label, command, args? = { string }, input? = { label, value, text? } } (text: any characters, not a number)
-- An action names a /taur command (Core/Bootstrap.lua) and its words; one with an input asks the window for a value,
-- which becomes the last word.
local _, ns = ...

local Models = {}

Models.TABS = {
  { id = "now", label = "Now" }, { id = "training", label = "Training" }, { id = "gear", label = "Gear" },
  { id = "quests", label = "Quests" }, { id = "gathering", label = "Gathering" }, { id = "log", label = "Log" },
  { id = "tools", label = "Tools" }, { id = "settings", label = "Settings" },
}

-- The tab each /taur command opens with its output.
Models.COMMAND_TABS = {
  route = "now", train = "training", talents = "training", check = "gear", why = "quests", orphans = "quests",
  dump = "tools", status = "tools", options = "settings", note = "now", share = "tools",
}

local function add(sections, title, lines, extra)
  local s = { title = title, lines = lines }
  for k, v in pairs(extra or {}) do s[k] = v end
  sections[#sections + 1] = s
  return s
end

-- The report a command left for the tab, first.
local function withReport(report)
  local sections = {}
  if report then add(sections, report.title, report.lines) end
  return sections
end

local function routeLines(view)
  local lines = {}
  for _, warning in ipairs(view.careful or {}) do lines[#lines + 1] = "Careful: " .. warning end
  if view.travel then lines[#lines + 1] = "First: " .. view.travel end
  lines[#lines + 1] = view.text .. (view.where and (" (" .. view.where .. ")") or "")
  return lines
end

--- Now: the report, the alerts (notices, newest first), the current route step, the step list (the next steps, each
--- with its warnings and the player's note), then each section a later phase adds (`extra`). input = { report?, notices
--- = { { time, text } }, clock(time), loading?, current? = view, upcoming = { view }, extra = { Section } };
--- view = { text, where?, careful? = { string }, travel?, note? }.
function Models.Now(input)
  local sections = withReport(input.report)
  local alerts = {}
  for i, n in ipairs(input.notices or {}) do alerts[i] = input.clock(n.time) .. "  " .. n.text end
  if #alerts > 0 then add(sections, "Alerts", alerts) end
  if input.current then
    add(sections, "Route step", routeLines(input.current))
  else
    add(sections, "Route step", { input.loading and "The route is loading." or "No route step for this character now." })
  end
  local next = {}
  for i, view in ipairs(input.upcoming or {}) do
    next[#next + 1] = i .. ". " .. view.text .. (view.where and (" (" .. view.where .. ")") or "")
    if view.careful then next[#next + 1] = "    Careful: " .. table.concat(view.careful, "; ") end
    if view.note then next[#next + 1] = "    Your note: " .. view.note end
  end
  if #next > 0 then add(sections, "Next steps", next) end
  for _, s in ipairs(input.extra or {}) do sections[#sections + 1] = s end
  return sections
end

--- Training: what Training:Sections gives, then the talent plan ("> " marks the next point).
function Models.Training(training, talentLines)
  local sections = {}
  for _, s in ipairs(training) do sections[#sections + 1] = s end
  if #talentLines > 0 then add(sections, "Talent plan", talentLines) end
  return sections
end

--- Gear: the last gear check (GearCheck.last, nil before any), or a note that one is running; and its button.
function Models.Gear(last, running, clock)
  local sections = {}
  if running then
    add(sections, "Gear check", { "Checking every item in reach..." })
  elseif not last then
    add(sections, "Gear check", { "No gear check yet this session. It compares what you wear, carry, and see at an open merchant or auction house with Pawn." })
  else
    local c = last.counts
    add(sections, "Gear check at " .. clock(last.time), {
      string.format("%d items: %d worn, %d in bags, %d at the merchant, %d at the auction house.", last.items, c.equipped, c.bags, c.merchant, c.auction),
      string.format("Pawn compared %d: agrees on %d, disagrees on %d.", last.compared, last.agree, last.disagree),
    })
    local lines = {}
    for i, u in ipairs(last.upgrades) do lines[i] = u.link .. ": " .. u.line end
    add(sections, "Upgrades", #lines > 0 and lines or { "None of the items checked is an upgrade." })
    lines = {}
    for i, d in ipairs(last.disagreements) do
      lines[i] = string.format("%s: Tauracle says %s, Pawn says %s", d.link, d.tauracle and "upgrade" or "no upgrade", d.pawn and "upgrade" or "no upgrade")
    end
    if #lines > 0 then add(sections, "Pawn disagrees", lines) end
  end
  sections[#sections].actions = { { label = "Check gear", command = "check", args = { "gear" } } }
  return sections
end

--- Quests: the report, then each quest in the log { id, name, level?, xp, onRoute, complete? }, route quests first.
function Models.Quests(report, quests)
  local sections = withReport(report)
  local on, off = {}, {}
  for _, q in ipairs(quests) do
    local line = string.format("%s%s (%d)%s%s", q.level and ("[" .. q.level .. "] ") or "", q.name, q.id,
      q.xp > 0 and (", " .. q.xp .. " xp") or "", q.complete and ", ready to turn in" or "")
    if q.onRoute then on[#on + 1] = line else off[#off + 1] = line end
  end
  if #quests == 0 then add(sections, "Quest log", { "No open quests in your log." }) end
  if #on > 0 then add(sections, "On the route", on) end
  if #off > 0 then add(sections, "Not on the route (abandoning one is yours to decide)", off) end
  add(sections, "Why is a quest not shown?", {}, { actions = { { label = "Why", command = "why", input = { label = "Quest id", value = "" } } } })
  return sections
end

local PROFESSIONS = { { "mining", "Mining", "ore" }, { "herbalism", "Herbalism", "herb" }, { "fishing", "Fishing", "fishing" } }

--- Gathering: each gathering skill, and the nodes the map pins show on this map by kind. skills = { mining = n, ... },
--- counts = { ore = n, herb = n, container = n, fishing = n }.
function Models.Gathering(skills, counts, mapName)
  local lines = {}
  for _, p in ipairs(PROFESSIONS) do
    local skill = skills[p[1]] or 0
    lines[#lines + 1] = skill > 0 and string.format("%s %d", p[2], skill) or (p[2] .. ": not trained")
  end
  local sections = {}
  add(sections, "Professions", lines)
  local nodes = {}
  for _, p in ipairs(PROFESSIONS) do
    if (skills[p[1]] or 0) > 0 then nodes[#nodes + 1] = string.format("%s nodes: %d", p[2], counts[p[3]] or 0) end
  end
  nodes[#nodes + 1] = string.format("Chests: %d", counts.container or 0)
  add(sections, "On " .. (mapName or "this map"), nodes)
  return sections
end

local MAX_LOG, MAX_VALUE = 60, 40

local function value(v)
  if type(v) == "table" then
    local n = 0
    for _ in pairs(v) do n = n + 1 end
    return "{" .. n .. "}"
  end
  local text = tostring(v)
  return #text > MAX_VALUE and (text:sub(1, MAX_VALUE - 3) .. "...") or text
end

--- One Journal entry as a line: "20:31:05 trainer level:12  count=2, total=600".
function Models.LogLine(entry, clock)
  local keys = {}
  for k in pairs(entry.data or {}) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local parts = {}
  for i, k in ipairs(keys) do parts[i] = tostring(k) .. "=" .. value(entry.data[k]) end
  return string.format("%s %s %s%s", clock(entry.time), entry.kind, tostring(entry.subject or ""), #parts > 0 and ("  " .. table.concat(parts, ", ")) or "")
end

--- Log: the newest Journal entries first (60 at most), only `kind`'s when given, under a choice of every kind.
function Models.Log(entries, kind, clock)
  local kinds, seen, lines = { { value = "all", label = "All kinds" } }, {}, {}
  local names = {}
  for _, e in ipairs(entries) do
    if not seen[e.kind] then
      seen[e.kind] = true
      names[#names + 1] = e.kind
    end
  end
  table.sort(names)
  for _, name in ipairs(names) do kinds[#kinds + 1] = { value = name, label = name } end
  for i = #entries, 1, -1 do
    local e = entries[i]
    if (not kind or kind == "all" or e.kind == kind) and #lines < MAX_LOG then lines[#lines + 1] = Models.LogLine(e, clock) end
  end
  if #lines == 0 then lines[1] = "No entries." end
  return { { title = "Journal, newest first (saved to disk on /reload)", lines = lines,
    choice = { label = "Show", value = kind or "all", choices = kinds, command = "log" } } }
end

--- Tools: the report, a button for every command, each source's state ({ { id, status } }), and the learned spots
--- (spots = { own, caves, shared, agreed }, when known).
function Models.Tools(report, sources, spots)
  local sections = withReport(report)
  add(sections, "Commands", {}, { actions = {
    { label = "Check gear", command = "check", args = { "gear" } },
    { label = "Dump this map's quests", command = "dump", args = { "quests" } },
    { label = "Dump all quests", command = "dump", args = { "quests", "all" } },
    { label = "Quests off the route", command = "orphans" },
    { label = "Rerun setup", command = "setup" },
    { label = "Set up combat again", command = "combat" },
    { label = "Route preview", command = "route", args = { "preview" }, input = { label = "Level", value = "" } },
    { label = "Why", command = "why", input = { label = "Quest id", value = "" } },
  } })
  local lines = {}
  for i, s in ipairs(sources) do lines[i] = s.id .. ": " .. tostring(s.status) end
  add(sections, "Sources", lines)
  if spots then
    add(sections, "Learned spots", {
      string.format("Yours: %d objective spots, %d cave entrances.", spots.own, spots.caves),
      string.format("Shared by your group and guild: %d, %d objectives two players agree on (kept 30 days).", spots.shared, spots.agreed),
    }, { actions = { { label = "Clear shared spots", command = "share", args = { "clear" } } } })
  end
  return sections
end

ns.WindowModels = Models
ns.Boot:Step("Features\\Window\\Models.lua")
