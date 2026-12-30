local _, ns = ...

local Layout = ns.Facade.BarLayout
local identity, same, BUTTONS_PER_BAR = Layout.Identity, Layout.Keeps, Layout.BUTTONS_PER_BAR

function Layout.SlotMap(result)
  local parts = {}
  for _, slot in ipairs(result.slots) do
    local a = result.proposed[slot]
    if a then parts[#parts + 1] = slot .. "=" .. a.kind .. ":" .. tostring(a.name) .. (a.id and (":" .. a.id) or "") end
  end
  return table.concat(parts, ",")
end

function Layout.Profiles(roles, class)
  local list, labels = {}, {}
  for _, m in ipairs(roles and roles.modes and roles.modes.list or {}) do
    labels[m.key] = m.label
  end
  local cls = roles and roles.classes and roles.classes[class]
  for _, key in ipairs(cls and cls.profiles or {}) do
    if labels[key] then list[#list + 1] = { key = key, label = labels[key] } end
  end
  return list
end

local MODIFIERS = { ctrl = "Ctrl", alt = "Alt", shift = "Shift" }

function Layout.LeaveFormLine(plan, macros, bound)
  local ways = {}
  for _, m in ipairs(plan or {}) do
    local cond = macros and macros[m.name] and string.match(m.body or "", "/cancelform([^\n]*)")
    if cond then
      local mod = MODIFIERS[string.match(cond, "mod:(%a+)") or ""]
      local key = bound and bound[m.name]
      if mod and type(m.bar) == "number" then
        ways[#ways + 1] = string.format("%s with key %d (%s)", mod, m.bar, m.name)
      elseif not mod and key then
        ways[#ways + 1] = string.format("%s (%s, which then casts)", key, m.name)
      end
    end
  end
  if #ways == 0 then return nil end
  return "Leave a form: " .. table.concat(ways, ", or ") .. ". Clicking the lit form button is not checked in game yet."
end

local function bars(result)
  local list = {}
  for _, p in ipairs(result.pages) do
    list[#list + 1] = { first = (p.page - 1) * BUTTONS_PER_BAR + 1, name = p.label }
  end
  for _, b in ipairs(Layout.SIDE) do
    list[#list + 1] = b
  end
  return list
end

local ADDED = { item = " (item)", summonmount = " (mount)" }

local function slotText(a, rankOf)
  if not a then return "empty" end
  local rank = a.kind == "spell" and a.id and rankOf and rankOf(a.id)
  return tostring(a.name) .. (rank and rank ~= "" and (" (" .. rank .. ")") or "")
end

local function appendHeader(lines, result, specLabel)
  local input = result.state.input
  lines[#lines + 1] = "Proposed bar layout for " .. tostring(specLabel) .. ". A preview: nothing on your bars changes."
  if #result.new > 0 then
    local names = {}
    for i, n in ipairs(result.new) do
      names[i] = n.name .. (n.rank and " (new rank)" or "")
    end
    lines[#lines + 1] = "New since last layout: " .. table.concat(names, ", ")
  end
  local profiles = Layout.Profiles(input.roles, input.class)
  if #profiles > 0 then
    local label = "Auto (solo or group)"
    for _, p in ipairs(profiles) do
      if p.key == input.mode then label = p.label end
    end
    lines[#lines + 1] = "Play profile: " .. label .. ". Change it with the Profile button or in Settings, Combat."
  end
  local leave = Layout.LeaveFormLine(input.plan, input.macros, input.bound)
  if leave then lines[#lines + 1] = leave end
end

local function slotRow(s, result, slot, rankOf)
  local from, to = result.current[slot], result.proposed[slot]
  if not (s.laid[slot] and (from or to)) then return nil end
  local label = "  " .. Layout.Label(s, slot) .. ": "
  if same(from, to) then return label .. slotText(from, rankOf) .. " (keeps)" end
  if from and to and identity(from) == identity(to) then
    return label .. slotText(from, rankOf) .. " -> " .. slotText(to, rankOf) .. " (highest rank)"
  end
  local dest = result.moved[slot]
  local copy = dest and from and identity(result.current[dest]) == identity(from)
  local note = from
      and dest
      and (" (" .. from.name .. (copy and " stays on " or " moves to ") .. Layout.Label(s, dest) .. (copy and ", its other button)" or ")"))
    or ""
  local added = s.added[slot] and ADDED[to.kind] or ""
  return label .. slotText(from, rankOf) .. " -> " .. slotText(to, rankOf) .. added .. note
end

local function appendBars(lines, result, rankOf)
  local s = result.state
  for _, bar in ipairs(bars(result)) do
    local rows = {}
    for slot = bar.first, bar.first + 11 do
      local row = slotRow(s, result, slot, rankOf)
      if row then rows[#rows + 1] = row end
    end
    if #rows > 0 then
      lines[#lines + 1] = bar.name .. ":"
      for _, r in ipairs(rows) do
        lines[#lines + 1] = r
      end
    end
  end
end

local function appendFooter(lines, result)
  local s = result.state
  for _, c in ipairs(result.casts) do
    local parts = {}
    for i, sp in ipairs(c.spells) do
      local where = {}
      for j, slot in ipairs(sp.slots) do
        where[j] = Layout.Label(s, slot)
      end
      parts[i] = sp.name .. " (" .. (#where > 0 and table.concat(where, ", ") or "no button") .. ")"
    end
    lines[#lines + 1] = c.macro .. (c.key and (" (" .. c.key .. ")") or "") .. " casts: " .. table.concat(parts, ", ")
  end
  for _, k in ipairs(result.onKey) do
    lines[#lines + 1] = string.format("%s: also on %s inside %s.", k.name, k.key, k.by)
  end
  for _, n in ipairs(result.notPlaced) do
    lines[#lines + 1] = "Not placed: " .. n.name .. " (" .. n.why .. ")"
  end
  local covered = {}
  for i, c in ipairs(result.covered or {}) do
    covered[i] = c.name .. " (" .. c.by .. ")"
  end
  if #covered > 0 then lines[#lines + 1] = "Left to the TAUR macro that uses it: " .. table.concat(covered, ", ") end
  local left = {}
  for _, l in ipairs(result.left) do
    left[#left + 1] = Layout.Label(s, l.slot) .. " " .. tostring(l.name)
  end
  if #left > 0 then lines[#lines + 1] = "Left where it is (bar not laid out): " .. table.concat(left, ", ") end
end

function Layout.PreviewText(result, specLabel, rankOf)
  local lines = {}
  appendHeader(lines, result, specLabel)
  appendBars(lines, result, rankOf)
  appendFooter(lines, result)
  return table.concat(lines, "\n")
end

function Layout.ChangeKey(result)
  local parts = {}
  local function key(a) return a and (identity(a) .. ":" .. tostring(a.id)) or "-" end
  for i, c in ipairs(result.changes) do
    parts[i] = c.slot .. "=" .. key(c.from) .. ">" .. key(c.to)
  end
  return table.concat(parts, ",")
end

ns.Boot:Step("Features\\BarLayout\\PreviewText.lua")
