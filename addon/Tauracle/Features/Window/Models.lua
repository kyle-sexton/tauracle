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

-- One spell row as the view draws it: "! " before a quest-taught spell, the rank or form in brackets, the cost and
-- level on the right, the notes after the name and in the tooltip under the game's own. A trainer spell available now
-- leads a click to the trainer (`trainer`); one in a later group says on a click why not yet (`wait`).
local function spellRow(r, group, level)
  local tooltip = {}
  if r.where then tooltip[1] = "Starts in " .. r.where end
  if r.price then tooltip[#tooltip + 1] = "Costs " .. r.price end
  for _, note in ipairs(r.notes or {}) do tooltip[#tooltip + 1] = note end
  local now, wait = group == "now", nil
  if not (now or r.quest) then
    wait = (level and r.level > level) and string.format("Tauracle: %s opens at level %d (you are %d); nothing to train yet.", r.name, r.level, level)
      or string.format("Tauracle: %s is not trainable yet: %s.", r.name, #(r.notes or {}) > 0 and table.concat(r.notes, ", ") or "not learnable now")
  end
  return { spellId = r.spellId, icon = r.icon, uiMapId = r.uiMapId, trainer = (now and not r.quest) or nil, wait = wait,
    text = (r.quest and "! " or "") .. r.name .. (r.subtext and (" (" .. r.subtext .. ")") or ""),
    right = (r.price and (r.price .. "   ") or "") .. r.level,
    note = #(r.notes or {}) > 0 and table.concat(r.notes, ", ") or nil, tooltip = tooltip }
end

-- The spell list (Training:List): a search box, then each group's rows, the total under Available Now.
local function spellSections(sections, list)
  local search = add(sections, "What can I train?", {}, { search = { value = list.filter or "" } })
  if #list.groups == 0 then
    search.lines[1] = (list.filter or "") ~= "" and string.format('No spell matches "%s".', list.filter) or "Nothing left to train."
  end
  for _, g in ipairs(list.groups) do
    local spells = {}
    for i, r in ipairs(g.rows) do spells[i] = spellRow(r, g.id, list.level) end
    local lines = g.id == "now" and list.total and { list.total } or {}
    add(sections, string.format("%s (%d)", g.title, #g.rows), lines, { tone = g.id, spells = spells })
  end
end

--- The spell list both the window's Training tab and the spellbook's page draw: spellSections, then the learned
--- spells no action bar holds (`unplaced`, TrainingSpellbook.Read: { { id, name } }), when there are any.
function Models.SpellList(list, unplaced)
  local sections = {}
  spellSections(sections, list)
  if unplaced and #unplaced > 0 then
    local named = {}
    for i, s in ipairs(unplaced) do named[i] = s.name end
    add(sections, "Your bars", { "Not on your bars: " .. table.concat(named, ", ") .. "." })
  end
  return sections
end

--- The spellbook's "What can I train?" page: SpellList, then a line naming what its clicks do.
function Models.SpellbookPage(list, unplaced)
  local sections = Models.SpellList(list, unplaced)
  sections[#sections + 1] = { lines = { "Hover a spell for details; Shift-click to link it; right-click to ignore it; click a trainer spell to point the arrow at your trainer, a quest spell for its map. A glow in the spellbook marks a spell not on your bars." } }
  return sections
end

--- Training: the spell list (Training:List, as WhatsTraining's "What can I train?": Section.search = { value } is a
--- search box; Section.spells = { { spellId, icon?, text, right, note?, tooltip = { string }, uiMapId?, trainer? (a
--- trainer teaches it) } } with
--- `tone` "now" | "soon" | "later"), then `training`'s sections (Training:Extras), then the talent plan ("> " marks
--- the first plan step the talents lack) under how many points are unspent: with none, that step is one the
--- player's spent points passed over. `spend` (Talents:SpendAction) is the plan's one-click Spend button. `unplaced`
--- (Models.SpellList) adds the spells not on the bars under the list.
function Models.Training(training, talentLines, unspent, spend, list, unplaced)
  local sections = list and Models.SpellList(list, unplaced) or {}
  for _, s in ipairs(training) do sections[#sections + 1] = s end
  if #talentLines > 0 then
    local lines = {}
    if (unspent or 0) > 0 then
      lines[1] = string.format("%d unspent talent point%s.", unspent, unspent == 1 and "" or "s")
    else
      for _, l in ipairs(talentLines) do
        if l:sub(1, 2) == "> " then lines[1] = "No unspent talent points; > is the first plan step your talents lack." break end
      end
    end
    for _, l in ipairs(talentLines) do lines[#lines + 1] = l end
    add(sections, "Talent plan", lines, spend and { actions = { spend } } or nil)
  end
  return sections
end

local WHERE = { equipped = "worn", bags = "in your bags", merchant = "at the merchant", auction = "at the auction house",
  loot = "in the loot", reward = "as a quest reward" }
local TRIGGER = { manual = "by hand", merchant = "merchant opened", bags = "bags changed", auction = "auction house results",
  loot = "loot opened", reward = "quest reward shown" }
-- Why Pawn's verdict was not compared (Sources/Pawn/Live.lua skipReason, and no-pawn when Pawn is not loaded).
local SKIPPED = { ["pawn-silent-equipped"] = "worn (Pawn does not score an item you wear)", ["pawn-not-ready"] = "Pawn's data not loaded",
  ["no-tauracle-score"] = "no scale in your plan", ["not-pawn-scored"] = "scored from another source than Pawn",
  ["scale-hidden-in-pawn"] = "your scale is hidden in Pawn", ["no-pawn"] = "Pawn not loaded" }

-- "10 worn (...), 1 Pawn's data not loaded", most first.
local function skippedText(skipped)
  local list = {}
  for reason, n in pairs(skipped or {}) do list[#list + 1] = { reason = reason, n = n } end
  table.sort(list, function(a, b) return a.n ~= b.n and a.n > b.n or a.reason < b.reason end)
  for i, s in ipairs(list) do list[i] = s.n .. " " .. (SKIPPED[s.reason] or s.reason) end
  return table.concat(list, ", ")
end

--- Gear: whether the check runs by itself, and the last check (GearCheck.last, nil before any) with where its items
--- came from, what was checked and what was skipped and why, its upgrades and where Pawn disagrees. Check gear runs
--- one by hand from the Tools tab.
function Models.Gear(last, running, clock, auto)
  local sections = {}
  local intro = auto and "Checked automatically when a merchant, loot, a quest reward or the auction house opens, and when your bags change."
    or "Automatic checks are off (Check gear automatically, in the Gear options). Check gear on the Tools tab runs one."
  if not last then
    add(sections, "Gear check", { intro, running and "Checking every item in reach..." or "No gear check yet this session." })
    return sections
  end
  local c = last.counts
  local found = {}
  for _, key in ipairs({ "merchant", "auction", "loot", "reward" }) do
    if (c[key] or 0) > 0 then found[#found + 1] = string.format(", %d %s", c[key], WHERE[key]) end
  end
  local reach = (c.equipped or 0) + (c.bags or 0) + (c.merchant or 0) + (c.auction or 0) + (c.loot or 0) + (c.reward or 0)
  local checked = string.format("Checked %d items in reach (%d worn, %d in bags%s): %d gear, %d not gear", reach,
    c.equipped or 0, c.bags or 0, table.concat(found), last.items, last.notGear or 0)
  if (last.unloaded or 0) > 0 then checked = checked .. string.format(", %d never loaded", last.unloaded) end
  if (last.capped or 0) > 0 then checked = checked .. string.format(", %d did not fit in the Journal", last.capped) end
  local pawn = string.format("Pawn compared %d of the %d gear items: agrees on %d, disagrees on %d.", last.compared, last.items,
    last.agree, last.disagree)
  local skipped = skippedText(last.skipped)
  if skipped ~= "" then pawn = pawn .. " Not compared: " .. skipped .. "." end
  add(sections, string.format("Gear check at %s, %s", clock(last.time), TRIGGER[last.source or "manual"] or last.source),
    { intro, checked .. ".", pawn })
  local lines = {}
  for i, u in ipairs(last.upgrades) do lines[i] = string.format("%s%s: %s", u.link, u.source and (" " .. (WHERE[u.source] or u.source)) or "", u.line) end
  add(sections, "Upgrades", #lines > 0 and lines or { "None of the items checked is an upgrade." })
  lines = {}
  for i, d in ipairs(last.disagreements) do
    lines[i] = string.format("%s: Tauracle says %s, Pawn says %s", d.link, d.tauracle and "upgrade" or "no upgrade", d.pawn and "upgrade" or "no upgrade")
  end
  if #lines > 0 then add(sections, "Pawn disagrees", lines) end
  return sections
end

-- The quest log triage's parts (Quests:Triage), in the order the tab lists them.
local TRIAGE = { { "turnin", "Turn in on the way" }, { "elsewhere", "Ready to turn in elsewhere" },
  { "abandon", "Not worth finishing" }, { "keep", "Keep" } }

--- Quests: the report, then the quest log sorted into Turn in, Ready elsewhere, Not worth finishing and Keep
--- (Quests:Triage: { turnin, elsewhere, abandon, keep } lists of { id, name, level?, reason }), each quest with why; `abandon` (Quests:AbandonAction) is the
--- Not worth finishing part's one-click button.
function Models.Quests(report, triage, abandon)
  local sections = withReport(report)
  local total = 0
  for _, part in ipairs(TRIAGE) do
    local lines = {}
    for i, q in ipairs(triage[part[1]] or {}) do
      lines[i] = string.format("%s%s (%d): %s", q.level and ("[" .. q.level .. "] ") or "", q.name, q.id, q.reason)
    end
    total = total + #lines
    local extra = part[1] == "abandon" and abandon and { actions = { abandon } } or nil
    if #lines > 0 then add(sections, string.format("%s (%d)", part[2], #lines), lines, extra) end
  end
  if total == 0 then add(sections, "Quest log", { "No open quests in your log." }) end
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

-- What Tauracle is and whose work it builds on, as the licences ask (GPL notices, ForeverDB's visible link). Text only.
Models.ABOUT = {
  "Tauracle advises your leveling (the route, quests, gear, training and talents) and never acts for you. "
    .. "This page is the last section of the Tools tab in the Tauracle window, opened from its minimap button or /taur.",
  "Tauracle is free software under the GNU General Public License v3.0 (GPL-3.0), with no warranty: https://www.gnu.org/licenses/gpl-3.0.html",
  "Quest data: QuestieDB by the Questie team (GPL-3.0).",
  "Quest data checked against ForeverDB: https://foreverdb.net",
  "Quest data reference: Wowhead (wowhead.com).",
  "Route order: RestedXP guides (CC BY-NC-SA 4.0).",
  "Learned spots, cave entrances and travel: Next Step by Seratur, used with his permission.",
  "Trainer spells and prices: WhatsTraining by Sveng (MIT).",
  "Gathering nodes: GatherLite by Wuild (MIT).",
}

--- Tools: the report, a button for every command, each source's state ({ { id, status } }), the game API probe, the
--- learned spots (spots = { own, caves, shared, agreed }, when known), and last, About Tauracle and its credits.
function Models.Tools(report, sources, spots)
  local sections = withReport(report)
  add(sections, "Commands", {}, { actions = {
    { label = "Check gear", command = "check", args = { "gear" } },
    { label = "Dump this map's quests", command = "dump", args = { "quests" } },
    { label = "Dump all quests", command = "dump", args = { "quests", "all" } },
    { label = "Quests off the route", command = "orphans" },
    { label = "Rerun setup", command = "setup" },
    { label = "Set up combat again", command = "combat" },
    { label = "Undo last setup", command = "combat", args = { "undo" } },
    { label = "Preview bar layout", command = "combat", args = { "preview" } },
    { label = "Undo bar layout", command = "combat", args = { "layout", "undo" } },
    { label = "Route preview", command = "route", args = { "preview" }, input = { label = "Level", value = "" } },
    { label = "Why", command = "why", input = { label = "Quest id", value = "" } },
  } })
  local lines = {}
  for i, s in ipairs(sources) do lines[i] = s.id .. ": " .. tostring(s.status) end
  add(sections, "Sources", lines)
  add(sections, "Game API", {
    "Dump API lists which quest map and objective functions this game client has, here and in the Log tab (kind api).",
  }, { actions = { { label = "Dump API", command = "dump", args = { "api" } } } })
  if spots then
    add(sections, "Learned spots", {
      string.format("Yours: %d objective spots, %d cave entrances.", spots.own, spots.caves),
      string.format("Shared by your group and guild: %d, %d objectives with a verified one (kept 30 days).", spots.shared, spots.agreed),
    }, { actions = { { label = "Clear shared spots", command = "share", args = { "clear" } } } })
  end
  local about = {}
  for i, line in ipairs(Models.ABOUT) do about[i] = line end
  add(sections, "About Tauracle and credits", about)
  return sections
end

ns.WindowModels = Models
ns.Boot:Step("Features\\Window\\Models.lua")
