local _, ns = ...

local Models = {}

Models.TABS = {
  { id = "now", label = "Now" },
  { id = "training", label = "Training" },
  { id = "gear", label = "Gear" },
  { id = "quests", label = "Quests" },
  { id = "gathering", label = "Gathering" },
  { id = "log", label = "Log" },
  { id = "tools", label = "Tools" },
  { id = "settings", label = "Settings" },
}

Models.COMMAND_TABS = {
  route = "now",
  train = "training",
  talents = "training",
  check = "gear",
  why = "quests",
  orphans = "quests",
  dump = "tools",
  status = "tools",
  options = "settings",
  note = "now",
  share = "tools",
}

local function add(sections, title, lines, extra)
  local s = { title = title, lines = lines }
  for k, v in pairs(extra or {}) do
    s[k] = v
  end
  sections[#sections + 1] = s
  return s
end

local function withReport(report)
  local sections = {}
  if report then add(sections, report.title, report.lines) end
  return sections
end

local function stepText(view) return view.text .. (view.where and (" (" .. view.where .. ")") or "") end

local function routeLines(view)
  local lines = {}
  for _, warning in ipairs(view.careful or {}) do
    lines[#lines + 1] = "Careful: " .. warning
  end
  if view.travel then lines[#lines + 1] = "First: " .. view.travel end
  lines[#lines + 1] = stepText(view)
  return lines
end

function Models.Now(input)
  local sections = withReport(input.report)
  local alerts = {}
  for i, n in ipairs(input.notices or {}) do
    alerts[i] = input.clock(n.time) .. "  " .. n.text
  end
  if #alerts > 0 then add(sections, "Alerts", alerts) end
  if input.current then
    add(sections, "Route step", routeLines(input.current))
  else
    add(
      sections,
      "Route step",
      { input.loading and "The route is loading." or "No route step for this character now." }
    )
  end
  local next = {}
  for i, view in ipairs(input.upcoming or {}) do
    next[#next + 1] = i .. ". " .. stepText(view)
    if view.careful then next[#next + 1] = "    Careful: " .. table.concat(view.careful, "; ") end
    if view.note then next[#next + 1] = "    Your note: " .. view.note end
  end
  if #next > 0 then add(sections, "Next steps", next) end
  for _, s in ipairs(input.extra or {}) do
    sections[#sections + 1] = s
  end
  return sections
end

local function spellRow(r, group, level)
  local tooltip = {}
  if r.where then tooltip[1] = "Starts in " .. r.where end
  if r.price then tooltip[#tooltip + 1] = "Costs " .. r.price end
  for _, note in ipairs(r.notes or {}) do
    tooltip[#tooltip + 1] = note
  end
  local now, wait = group == "now", nil
  if not (now or r.quest) then
    wait = (level and r.level > level)
        and string.format("Tauracle: %s opens at level %d (you are %d); nothing to train yet.", r.name, r.level, level)
      or string.format(
        "Tauracle: %s is not trainable yet: %s.",
        r.name,
        #(r.notes or {}) > 0 and table.concat(r.notes, ", ") or "not learnable now"
      )
  end
  return {
    spellId = r.spellId,
    icon = r.icon,
    uiMapId = r.uiMapId,
    trainer = (now and not r.quest) or nil,
    wait = wait,
    text = (r.quest and "! " or "") .. r.name .. (r.subtext and (" (" .. r.subtext .. ")") or ""),
    right = (r.price and (r.price .. "   ") or "") .. r.level,
    note = #(r.notes or {}) > 0 and table.concat(r.notes, ", ") or nil,
    tooltip = tooltip,
  }
end

local function spellSections(sections, list)
  local search = add(sections, "What can I train?", {}, { search = { value = list.filter or "" } })
  if #list.groups == 0 then
    search.lines[1] = (list.filter or "") ~= "" and string.format('No spell matches "%s".', list.filter)
      or "Nothing left to train."
  end
  for _, g in ipairs(list.groups) do
    local spells = {}
    for i, r in ipairs(g.rows) do
      spells[i] = spellRow(r, g.id, list.level)
    end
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
    for i, s in ipairs(unplaced) do
      named[i] = s.name
    end
    add(sections, "Your bars", { "Not on your bars: " .. table.concat(named, ", ") .. "." })
  end
  return sections
end

--- The spellbook's "What can I train?" page: SpellList, then a line naming what its clicks do.
function Models.SpellbookPage(list, unplaced)
  local sections = Models.SpellList(list, unplaced)
  sections[#sections + 1] = {
    lines = {
      "Hover a spell for details; Shift-click to link it; right-click to ignore it; click a trainer spell to point the arrow at your trainer, a quest spell for its map. A glow in the spellbook marks a spell not on your bars.",
    },
  }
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
  for _, s in ipairs(training) do
    sections[#sections + 1] = s
  end
  if #talentLines > 0 then
    local lines = {}
    if (unspent or 0) > 0 then
      lines[1] = string.format("%d unspent talent point%s.", unspent, unspent == 1 and "" or "s")
    else
      for _, l in ipairs(talentLines) do
        if l:sub(1, 2) == "> " then
          lines[1] = "No unspent talent points; > is the first plan step your talents lack."
          break
        end
      end
    end
    for _, l in ipairs(talentLines) do
      lines[#lines + 1] = l
    end
    add(sections, "Talent plan", lines, spend and { actions = { spend } } or nil)
  end
  return sections
end

local WHERE = {
  equipped = "worn",
  bags = "in your bags",
  merchant = "at the merchant",
  auction = "at the auction house",
  loot = "in the loot",
  reward = "as a quest reward",
}
local TRIGGER = {
  manual = "by hand",
  merchant = "merchant opened",
  bags = "bags changed",
  auction = "auction house results",
  loot = "loot opened",
  reward = "quest reward shown",
}
local SKIPPED = {
  ["pawn-silent-equipped"] = "worn (Pawn does not score an item you wear)",
  ["pawn-not-ready"] = "Pawn's data not loaded",
  ["no-tauracle-score"] = "no scale in your plan",
  ["not-pawn-scored"] = "scored from another source than Pawn",
  ["scale-hidden-in-pawn"] = "your scale is hidden in Pawn",
  ["no-pawn"] = "Pawn not loaded",
}

local function skippedText(skipped)
  local list = {}
  for reason, n in pairs(skipped or {}) do
    list[#list + 1] = { reason = reason, n = n }
  end
  table.sort(list, function(a, b) return a.n ~= b.n and a.n > b.n or a.reason < b.reason end)
  for i, s in ipairs(list) do
    list[i] = s.n .. " " .. (SKIPPED[s.reason] or s.reason)
  end
  return table.concat(list, ", ")
end

function Models.Gear(last, running, clock, auto)
  local sections = {}
  local intro = auto
      and "Checked automatically when a merchant, loot, a quest reward or the auction house opens, and when your bags change."
    or "Automatic checks are off (Check gear automatically, in the Gear options). Check gear on the Tools tab runs one."
  if not last then
    add(
      sections,
      "Gear check",
      { intro, running and "Checking every item in reach..." or "No gear check yet this session." }
    )
    return sections
  end
  local c = last.counts
  local found = {}
  for _, key in ipairs({ "merchant", "auction", "loot", "reward" }) do
    if (c[key] or 0) > 0 then found[#found + 1] = string.format(", %d %s", c[key], WHERE[key]) end
  end
  local reach = (c.equipped or 0)
    + (c.bags or 0)
    + (c.merchant or 0)
    + (c.auction or 0)
    + (c.loot or 0)
    + (c.reward or 0)
  local checked = string.format(
    "Checked %d items in reach (%d worn, %d in bags%s): %d gear, %d not gear",
    reach,
    c.equipped or 0,
    c.bags or 0,
    table.concat(found),
    last.items,
    last.notGear or 0
  )
  if (last.unloaded or 0) > 0 then checked = checked .. string.format(", %d never loaded", last.unloaded) end
  if (last.capped or 0) > 0 then checked = checked .. string.format(", %d did not fit in the Journal", last.capped) end
  local pawn = string.format(
    "Pawn compared %d of the %d gear items: agrees on %d, disagrees on %d.",
    last.compared,
    last.items,
    last.agree,
    last.disagree
  )
  local skipped = skippedText(last.skipped)
  if skipped ~= "" then pawn = pawn .. " Not compared: " .. skipped .. "." end
  add(
    sections,
    string.format("Gear check at %s, %s", clock(last.time), TRIGGER[last.source or "manual"] or last.source),
    { intro, checked .. ".", pawn }
  )
  local lines = {}
  for i, u in ipairs(last.upgrades) do
    lines[i] = string.format("%s%s: %s", u.link, u.source and (" " .. (WHERE[u.source] or u.source)) or "", u.line)
  end
  add(sections, "Upgrades", #lines > 0 and lines or { "None of the items checked is an upgrade." })
  lines = {}
  for i, d in ipairs(last.disagreements) do
    lines[i] = string.format(
      "%s: Tauracle says %s, Pawn says %s",
      d.link,
      d.tauracle and "upgrade" or "no upgrade",
      d.pawn and "upgrade" or "no upgrade"
    )
  end
  if #lines > 0 then add(sections, "Pawn disagrees", lines) end
  return sections
end

local DOT = " \194\183 "
local STATUS =
  { turnin = "Turn in on the way", elsewhere = "Ready to turn in", abandon = "Not worth finishing", keep = "Keep" }

local function distance(yards)
  if not yards then return nil end
  return yards < 1000 and (yards .. " yd") or string.format("%.1fk yd", yards / 1000)
end

local function questRow(q, showZone)
  local status = {}
  if not q.complete and q.of then status[1] = string.format("%d/%d done", q.done or 0, q.of) end
  status[#status + 1] = (q.bucket == "keep" and q.kept) and "Kept" or STATUS[q.bucket]
  local right = {}
  if showZone and q.zone then right[1] = q.zone end
  right[#right + 1] = distance(q.yards)
  local row = {
    id = q.id,
    difficulty = q.difficulty,
    uiMapId = q.uiMapId,
    text = (q.level and ("[" .. q.level .. "] ") or "") .. q.name,
    status = table.concat(status, DOT),
    right = table.concat(right, DOT),
    tooltip = { q.reason },
  }
  if q.keep then
    row.keep = {
      on = q.keep.on,
      run = q.keep.run,
      tooltip = q.keep.on and "Stop keeping: Tauracle judges this quest again"
        or "Keep: never offer to abandon this quest",
    }
  end
  if q.abandon then row.abandon = { run = q.abandon.run, tooltip = "Abandon this quest (asks first)" } end
  return row
end

Models.ABANDON_OFF =
  'To abandon quests from this list, turn on "Offer to abandon quests not worth finishing" in Settings, Questing.'

function Models.Quests(report, log, abandon, on)
  local sections = withReport(report)
  local count = 0
  for _, g in ipairs(log.groups) do
    count = count + #g.quests
  end
  local actions = {}
  if abandon then actions[1] = abandon end
  if log.changed then actions[#actions + 1] = { label = "Reset view", run = function() on.reset() end } end
  local lines = {}
  if count == 0 then lines[1] = "No open quests in your log." end
  if count > 0 and not log.abandonOn then lines[#lines + 1] = Models.ABANDON_OFF end
  add(sections, string.format("Quest log (%d)", count), lines, {
    choice = {
      label = "View",
      value = log.view,
      choices = ns.QuestLogView.VIEWS,
      action = { run = function(v) on.pick(v) end },
    },
    actions = #actions > 0 and actions or nil,
  })
  for _, g in ipairs(log.groups) do
    local rows = {}
    if g.open then
      for i, q in ipairs(g.quests) do
        rows[i] = questRow(q, log.view ~= "zone")
      end
    end
    add(
      sections,
      string.format("%s (%d)", g.title, #g.quests),
      {},
      { toggle = { open = g.open, run = function() on.toggle(log.view, g.key) end }, quests = rows }
    )
  end
  add(
    sections,
    "Why is a quest not shown?",
    {},
    { actions = { { label = "Why", command = "why", input = { label = "Quest id", value = "" } } } }
  )
  return sections
end

local PROFESSIONS =
  { { "mining", "Mining", "ore" }, { "herbalism", "Herbalism", "herb" }, { "fishing", "Fishing", "fishing" } }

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
    if (skills[p[1]] or 0) > 0 then
      nodes[#nodes + 1] = string.format("%s nodes you can use: %d", p[2], counts[p[3]] or 0)
    end
  end
  nodes[#nodes + 1] = string.format("Chests: %d", counts.container or 0)
  add(sections, "On " .. (mapName or "this map"), nodes)
  return sections
end

local MAX_LOG, MAX_VALUE = 60, 40

local function value(v)
  if type(v) == "table" then
    local n = 0
    for _ in pairs(v) do
      n = n + 1
    end
    return "{" .. n .. "}"
  end
  local text = tostring(v)
  return #text > MAX_VALUE and (text:sub(1, MAX_VALUE - 3) .. "...") or text
end

function Models.LogLine(entry, clock)
  local keys = {}
  for k in pairs(entry.data or {}) do
    keys[#keys + 1] = k
  end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local parts = {}
  for i, k in ipairs(keys) do
    parts[i] = tostring(k) .. "=" .. value(entry.data[k])
  end
  return string.format(
    "%s %s %s%s",
    clock(entry.time),
    entry.kind,
    tostring(entry.subject or ""),
    #parts > 0 and ("  " .. table.concat(parts, ", ")) or ""
  )
end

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
  for _, name in ipairs(names) do
    kinds[#kinds + 1] = { value = name, label = name }
  end
  for i = #entries, 1, -1 do
    if #lines >= MAX_LOG then break end
    local e = entries[i]
    if not kind or kind == "all" or e.kind == kind then lines[#lines + 1] = Models.LogLine(e, clock) end
  end
  if #lines == 0 then lines[1] = "No entries." end
  return {
    {
      title = "Journal, newest first (saved to disk on /reload)",
      lines = lines,
      choice = { label = "Show", value = kind or "all", choices = kinds, command = "log" },
    },
  }
end

-- What Tauracle is and whose work it builds on, as the licenses ask (GPL notices, ForeverDB's visible link). Text only.
Models.ABOUT = {
  "Tauracle advises your leveling (the route, quests, gear, training and talents) and acts for you only through the automations in its settings, each with its own switch. "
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
  add(sections, "Commands", {}, {
    actions = {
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
    },
  })
  local lines = {}
  for i, s in ipairs(sources) do
    lines[i] = s.id .. ": " .. tostring(s.status)
  end
  add(sections, "Sources", lines)
  add(sections, "Game API", {
    "Dump API lists which quest map and objective functions this game client has, here and in the Log tab (kind api).",
  }, { actions = { { label = "Dump API", command = "dump", args = { "api" } } } })
  if spots then
    add(sections, "Learned spots", {
      string.format("Yours: %d objective spots, %d cave entrances.", spots.own, spots.caves),
      string.format(
        "Shared by your group and guild: %d, %d objectives with a verified one (kept 30 days).",
        spots.shared,
        spots.agreed
      ),
    }, { actions = { { label = "Clear shared spots", command = "share", args = { "clear" } } } })
  end
  local about = {}
  for i, line in ipairs(Models.ABOUT) do
    about[i] = line
  end
  add(sections, "About Tauracle and credits", about)
  return sections
end

ns.WindowModels = Models
ns.Boot:Step("Features\\Window\\Models.lua")
