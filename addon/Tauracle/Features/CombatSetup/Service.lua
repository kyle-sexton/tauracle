-- Combat setup slice, the pure part: from the plan's macro templates and what the game has, which TAUR_ macros
-- to create or edit, which empty bar slots take them, and which mouse buttons to bind. It reads nothing itself;
-- Features/CombatSetup/Setup.lua hands it the game's state and writes through ClientApi (AC23, D20).
local _, ns = ...

local CombatSetup = {}

-- Empty slots are taken in this order: the bottom-left and bottom-right bars, the two right bars, then the main
-- bar, whose page changes with Cat Form, Bear Form and Prowl.
CombatSetup.SLOTS = {}
for _, range in ipairs({ { 61, 72 }, { 49, 60 }, { 25, 36 }, { 37, 48 }, { 1, 12 } }) do
  for slot = range[1], range[2] do CombatSetup.SLOTS[#CombatSetup.SLOTS + 1] = slot end
end

-- BUTTON4 takes the plan's first builder, BUTTON5 its first finisher, BUTTON3 the game's Interact key.
CombatSetup.ROLE_KEYS = { { role = "builder", key = "BUTTON4" }, { role = "finisher", key = "BUTTON5" } }
CombatSetup.INTERACT = { key = "BUTTON3", command = "INTERACTTARGET", label = "Interact" }

-- The loot settings, offered on their own confirm: auto loot, and the Interact key on mouse and keyboard.
CombatSetup.LOOT = { { name = "autoLootDefault", value = "1" }, { name = "SoftTargetInteract", value = "3" } }

local MAX_BODY = 255

--- The spell ids a template requires, by {spellId} or {form:spellId} (a choice {a|b}, an item or an optional {?...}
--- token is checked when the body resolves).
function CombatSetup.Tokens(template)
  local ids = {}
  for id in string.gmatch(template, "{(%d+)}") do ids[#ids + 1] = tonumber(id) end
  for id in string.gmatch(template, "{form:(%d+)}") do ids[#ids + 1] = tonumber(id) end
  return ids
end

-- One token's text: {form:id} the form's stance-bar index; {item:a|b} the name of the first item the bags hold;
-- {a|b} the name of the first spell known; {id} the spell's name (Wanted checks it is known; {?id} checks it here). nil
-- when none applies.
local function token(inner, env, optional)
  local form = string.match(inner, "^form:(%d+)$")
  if form then
    local index = env.formIndex(tonumber(form))
    return index and tostring(index)
  end
  local items = string.match(inner, "^item:([%d|]+)$")
  if items then
    for id in string.gmatch(items, "%d+") do
      id = tonumber(id)
      if env.itemCount and (env.itemCount(id) or 0) > 0 then return env.itemName and env.itemName(id) end
    end
    return nil
  end
  if string.find(inner, "|", 1, true) then
    for id in string.gmatch(inner, "%d+") do
      if env.known(tonumber(id)) then return env.spellName(tonumber(id)) end
    end
    return nil
  end
  local id = tonumber(inner)
  if optional and not env.known(id) then return nil end
  return env.spellName(id)
end

--- The body with each token resolved (`token` above); a token written {?...} that resolves to nothing drops its line
--- instead (an optional racial, potion or food). nil and the token when a required one is not known yet; nil and
--- "nothing" when no line but #showtooltip is left. env: spellName(id), formIndex(id), known(id), itemCount(id)?,
--- itemName(id)?.
function CombatSetup.Resolve(template, env)
  local missing
  local lines = {}
  for line in string.gmatch(template .. "\n", "([^\n]*)\n") do
    local drop = false
    local text = string.gsub(line, "{(%??)([%w:|]+)}", function(optional, inner)
      local value = token(inner, env, optional == "?")
      if value == nil then
        if optional == "?" then drop = true else missing = missing or tonumber(string.match(inner, "%d+")) end
      end
      return value or ""
    end)
    if not drop then lines[#lines + 1] = text end
  end
  if missing then return nil, missing end
  local commands = 0
  for _, line in ipairs(lines) do if not string.match(line, "^#showtooltip") then commands = commands + 1 end end
  if commands == 0 then return nil, "nothing" end
  return table.concat(lines, "\n")
end

--- The macros the character can use now, resolved: { name, role, body }, and the rest with a reason.
--- env: level, known(id), spellName(id), formIndex(id).
function CombatSetup.Wanted(macros, env)
  local wanted, skipped = {}, {}
  for _, m in ipairs(macros or {}) do
    local reason
    if (m.learnedAt or 1) > (env.level or 1) then reason = "level " .. tostring(m.learnedAt) end
    if not reason then
      for _, id in ipairs(CombatSetup.Tokens(m.body)) do
        if not env.known(id) then
          reason = "unknown " .. id
          break
        end
      end
    end
    local body, missing
    if not reason then
      body, missing = CombatSetup.Resolve(m.body, env)
      if not body then reason = missing == "nothing" and "nothing to use" or ("no name " .. tostring(missing)) end
    end
    if body and #body > MAX_BODY then reason = "too long" end
    if reason then
      skipped[#skipped + 1] = { name = m.name, reason = reason }
    else
      wanted[#wanted + 1] = { name = m.name, role = m.role, body = body }
    end
  end
  return wanted, skipped
end

--- Against the current macros (name -> body): create the new ones while free slots last, edit a changed body,
--- leave an equal one. { create, edit, unchanged, full }.
function CombatSetup.Diff(wanted, current, free)
  local diff = { create = {}, edit = {}, unchanged = 0, full = {} }
  for _, m in ipairs(wanted) do
    local body = current[m.name]
    if body == m.body then
      diff.unchanged = diff.unchanged + 1
    elseif body ~= nil then
      diff.edit[#diff.edit + 1] = m
    elseif #diff.create < (free or 0) then
      diff.create[#diff.create + 1] = m
    else
      diff.full[#diff.full + 1] = m.name
    end
  end
  return diff
end

--- An empty slot (isEmpty(slot)) for each name, in SLOTS order: { { name, slot } }, and the names left without one.
function CombatSetup.Slots(names, isEmpty)
  local placements, unplaced, taken, at = {}, {}, {}, 1
  for _, name in ipairs(names) do
    local slot
    while at <= #CombatSetup.SLOTS and not slot do
      local candidate = CombatSetup.SLOTS[at]
      at = at + 1
      if not taken[candidate] and isEmpty(candidate) then slot = candidate end
    end
    if slot then
      taken[slot] = true
      placements[#placements + 1] = { name = name, slot = slot }
    else
      unplaced[#unplaced + 1] = name
    end
  end
  return placements, unplaced
end

--- The mouse buttons to bind for the wanted macros (only those in `names`, a set) and, with `interact`, the
--- Interact key: { key, command, label, was } for each key whose binding differs.
function CombatSetup.Bindings(wanted, names, interact, bindingOf)
  local list = {}
  local function add(key, command, label)
    local was = bindingOf(key) or ""
    if was ~= command then list[#list + 1] = { key = key, command = command, label = label, was = was } end
  end
  for _, rk in ipairs(CombatSetup.ROLE_KEYS) do
    for _, m in ipairs(wanted) do
      if m.role == rk.role then
        if names[m.name] then add(rk.key, "MACRO " .. m.name, m.name) end
        break
      end
    end
  end
  if interact then add(CombatSetup.INTERACT.key, CombatSetup.INTERACT.command, CombatSetup.INTERACT.label) end
  return list
end

--- The loot settings that differ from their wanted value: { name, value, was }.
function CombatSetup.LootChanges(cvarOf)
  local list = {}
  for _, s in ipairs(CombatSetup.LOOT) do
    local was = cvarOf(s.name)
    if was ~= s.value then list[#list + 1] = { name = s.name, value = s.value, was = was } end
  end
  return list
end

ns.Facade:Register("CombatSetup", CombatSetup)
ns.Boot:Step("Features\\CombatSetup\\Service.lua")
