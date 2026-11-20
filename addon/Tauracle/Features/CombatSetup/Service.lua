-- Combat setup slice, the pure part: from the plan's macro templates and what the game has, which TAUR_ macros
-- to create, edit or delete, which bar slots take them (and where what they cover moves), and which mouse
-- buttons to bind. It reads nothing itself;
-- Features/CombatSetup/Setup.lua hands it the game's state and writes through ClientApi (AC23, D20).
local _, ns = ...

local CombatSetup = {}

-- A macro the plan gives neither a main-bar button (`bar`) nor a mouse button (`key`) takes the first empty slot in
-- this order: the bottom-left and bottom-right bars, the two right bars, then the main bar. An action a macro moves
-- off its slot goes to the first empty slot of the four other bars (SPARE).
CombatSetup.SLOTS, CombatSetup.SPARE = {}, {}
for _, range in ipairs({ { 61, 72 }, { 49, 60 }, { 25, 36 }, { 37, 48 }, { 1, 12 } }) do
  for slot = range[1], range[2] do
    CombatSetup.SLOTS[#CombatSetup.SLOTS + 1] = slot
    if slot > 12 then CombatSetup.SPARE[#CombatSetup.SPARE + 1] = slot end
  end
end

-- Each action page as the player sees it (installed EllesmereUIActionBars.lua's bar list: page 6 is Action Bar 2,
-- 5 Bar 3, 3 Bar 4, 4 Bar 5), and the main bar's form pages on Forever (EUI_ActionBars_Paging.lua: page 6 plus the
-- bonus bar offset; a druid's Cat Form pages to 7, Prowl to 8, Bear Form to 9).
CombatSetup.PAGE_NAMES = { [1] = "Main bar", [3] = "Bar 4", [4] = "Bar 5", [5] = "Bar 3", [6] = "Bar 2", [7] = "Cat Form bar",
  [8] = "Prowl bar", [9] = "Bear Form bar", [10] = "Moonkin bar" }
-- The form pages a macro marked `forms` also takes, at the same button, when the character has the form.
CombatSetup.FORM_PAGES = { { spell = 768, page = 7 }, { spell = 5215, page = 8 } }

--- "Main bar 2", "Cat Form bar 1", "Bar 2 button 3".
function CombatSetup.SlotLabel(slot)
  local page, index = math.floor((slot - 1) / 12) + 1, (slot - 1) % 12 + 1
  local name = CombatSetup.PAGE_NAMES[page] or ("Page " .. page)
  if page == 1 or page >= 7 then return name .. " " .. index end
  return name .. " button " .. index
end

-- The plan names each macro's mouse button (`key`); BUTTON3 is the game's Interact key.
CombatSetup.INTERACT = { key = "BUTTON3", command = "INTERACTTARGET", label = "Interact" }
CombatSetup.KEY_NAMES = { BUTTON3 = "Middle mouse button", BUTTON4 = "Side mouse button 4", BUTTON5 = "Side mouse button 5" }
function CombatSetup.KeyLabel(key) return CombatSetup.KEY_NAMES[key] or key end

-- Macros another slice writes (Features/Automation/Helpers.lua): placed on a free main-bar slot, never deleted.
CombatSetup.KEPT = { TAUR_Target = true }

-- The loot settings, offered on their own confirm: auto loot, and the Interact key on mouse and keyboard.
CombatSetup.LOOT = { { name = "autoLootDefault", value = "1" }, { name = "SoftTargetInteract", value = "3" } }

local MAX_BODY = 255

--- The food or drink to name: of the bags' Food & Drink items ({ id, name, minLevel, spell }) the character can use
--- at `level`, the one needing the highest level. Its use spell ("Food", "Drink"; "Refreshment" is both) tells food
--- from drink; failing that, the plan's ids (`ids`, a set) do.
function CombatSetup.Best(kind, ids, items, level)
  local best
  for _, item in ipairs(items or {}) do
    local spell = item.spell or ""
    local fits
    if spell == "Refreshment" or spell == "Food & Drink" then
      fits = true
    elseif spell == "Food" or spell == "Drink" then
      fits = (spell == "Food") == (kind == "food")
    else
      fits = ids[item.id] == true
    end
    if fits and (item.minLevel or 0) <= (level or 1) and (not best or (item.minLevel or 0) > (best.minLevel or 0)) then best = item end
  end
  return best and best.name
end

--- The spell ids a template requires, by {spellId} or {form:spellId} (a choice {a|b}, an item or an optional {?...}
--- token is checked when the body resolves).
function CombatSetup.Tokens(template)
  local ids = {}
  for id in string.gmatch(template, "{(%d+)}") do ids[#ids + 1] = tonumber(id) end
  for id in string.gmatch(template, "{form:(%d+)}") do ids[#ids + 1] = tonumber(id) end
  return ids
end

-- What a macro that has nothing to eat or drink now holds: a "#" line, which the game neither runs nor says aloud.
CombatSetup.NOTHING_TO_EAT = "# Tauracle: nothing to eat or drink now"
-- The whole body of the buff macro ({buff}) while nobody near lacks a buff, or while the game hides who has which.
CombatSetup.NOTHING_TO_BUFF = "# Tauracle: every buff is up"
CombatSetup.BUFFS_HIDDEN = "# Tauracle: the game hides the buffs now"

--- The next buff to cast: "[@unit] Spell" for the first unit (env.units(), in order: you, your party in range, your
--- friendly target) lacking the first of `buffs` it lacks. Each buff ({ spells = ranks lowest first, names = the
--- spells whose names count as having it, the group version included }) is cast by the name of its highest known
--- rank. nil and "buffed" when nobody lacks one, "hidden" when that holds only because some auras cannot be read,
--- "none" when no buff is known. env: known(id), spellName(id), units(), hasAura(unit, names) -> true | false | nil.
function CombatSetup.NextBuff(buffs, env)
  local list = {}
  for _, b in ipairs(buffs or {}) do
    local cast
    for i = #(b.spells or {}), 1, -1 do
      if env.known(b.spells[i]) then cast = env.spellName(b.spells[i]) break end
    end
    if cast then
      local names = {}
      for _, id in ipairs(b.names or {}) do names[#names + 1] = env.spellName(id) end
      if #names == 0 then names[1] = cast end
      list[#list + 1] = { cast = cast, names = names }
    end
  end
  if #list == 0 then return nil, "none" end
  local hidden = false
  for _, unit in ipairs(env.units() or {}) do
    for _, b in ipairs(list) do
      local has = env.hasAura(unit, b.names)
      if has == false then return "[@" .. unit .. "] " .. b.cast end
      if has == nil then hidden = true end
    end
  end
  return nil, hidden and "hidden" or "buffed"
end

-- One token's text: {form:id} the form's stance-bar index; {item:a|b} the name of the first item the bags hold;
-- {food:a|b} and {drink:a|b} the best food or drink the bags hold (Best; the ids tell food from drink as a fallback),
-- or nil and "sated" while env.sated says health (food) or mana (drink) is high;
-- {a|b} the name of the first spell known; {id} the spell's name (Wanted checks it is known; {?id} checks it here). nil
-- when none applies.
local function token(inner, env, optional)
  if inner == "buff" then
    if not env.buff then return nil, "none" end
    return env.buff.line, env.buff.why
  end
  local form = string.match(inner, "^form:(%d+)$")
  if form then
    local index = env.formIndex(tonumber(form))
    return index and tostring(index)
  end
  local kind, listed = string.match(inner, "^(%a+):([%d|]+)$")
  if kind == "food" or kind == "drink" then
    if env.sated and env.sated[kind] then return nil, "sated" end
    local ids = {}
    for id in string.gmatch(listed, "%d+") do ids[tonumber(id)] = true end
    return env.consumables and CombatSetup.Best(kind, ids, env.consumables(), env.level)
  end
  local items = string.match(inner, "^item:([%d|]+)$")
  if items then
    for id in string.gmatch(items, "%d+") do
      id = tonumber(id)
      if env.itemCount and (env.itemCount(id) or 0) > 0 then
        local name = env.itemName and env.itemName(id)
        if name then return name end
        return nil, "unloaded", id
      end
    end
    return nil
  end
  if string.find(inner, "|", 1, true) then
    for id in string.gmatch(inner, "%d+") do
      if env.known(tonumber(id)) then
        local name = env.spellName(tonumber(id))
        if name then return name end
        return nil, "unloaded", tonumber(id)
      end
    end
    return nil
  end
  local id = tonumber(inner)
  if optional and not env.known(id) then return nil end
  local name = env.spellName(id)
  if name then return name end
  return nil, "unloaded", id
end

--- The body with each token resolved (`token` above); a token written {?...} that resolves to nothing drops its line
--- instead (an optional racial, potion or food). nil and the token when a required one is not known yet; nil and
--- "nothing" when no line but #showtooltip is left, except NOTHING_TO_EAT when a food or drink line dropped because
--- health or mana is high (env.sated), so the macro stays and does nothing. env: spellName(id), formIndex(id),
--- known(id), itemCount(id)?, itemName(id)?, sated?.
-- A {buff} outcome that replaces the whole body (its other lines, a /cancelform, must not run either).
local WHOLE = { buffed = CombatSetup.NOTHING_TO_BUFF, hidden = CombatSetup.BUFFS_HIDDEN }

function CombatSetup.Resolve(template, env)
  local missing, sated, whole, none, unloaded
  local lines = {}
  for line in string.gmatch(template .. "\n", "([^\n]*)\n") do
    local drop = false
    local text = string.gsub(line, "{(%??)([%w:|]+)}", function(optional, inner)
      local value, why, id = token(inner, env, optional == "?")
      if value == nil then
        if why == "sated" then sated = true end
        if WHOLE[why] then whole = WHOLE[why] elseif why == "none" then none = true end
        if why == "unloaded" and optional == "?" then unloaded = unloaded or id end
        if optional == "?" then drop = true else missing = missing or tonumber(string.match(inner, "%d+")) end
      end
      return value or ""
    end)
    if not drop then lines[#lines + 1] = text end
  end
  if missing then return nil, missing end
  -- An optional spell or item the character has whose name has not loaded yet (at login): no body now rather than
  -- one without its line.
  if unloaded then return nil, "not loaded " .. unloaded end
  if none then return nil, "nothing" end
  if whole then return whole end
  local commands = 0
  for _, line in ipairs(lines) do if not string.match(line, "^#showtooltip") then commands = commands + 1 end end
  if commands == 0 then
    if sated then return CombatSetup.NOTHING_TO_EAT end
    return nil, "nothing"
  end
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
      if not body then
        reason = missing == "nothing" and "nothing to use" or type(missing) == "string" and missing or ("no name " .. tostring(missing))
      end
    end
    if body and #body > MAX_BODY then reason = "too long" end
    if reason then
      skipped[#skipped + 1] = { name = m.name, reason = reason }
    else
      local icon = (body == CombatSetup.NOTHING_TO_BUFF and m.doneIcon) or m.icon
      wanted[#wanted + 1] = { name = m.name, role = m.role, body = body, bar = m.bar, forms = m.forms, key = m.key, icon = icon }
    end
  end
  return wanted, skipped
end

--- Against the current macros (name -> body): create the new ones while free slots last, edit a changed body or
--- icon (icons: name -> the icon Tauracle last gave it), leave an equal one. { create, edit, unchanged, full }.
-- A body as the game may hand it back: CRLF line ends and trailing blanks or newlines do not count as a change.
local function normal(body) return (string.gsub(string.gsub(body, "\r\n", "\n"), "%s+$", "")) end

function CombatSetup.Diff(wanted, current, free, icons)
  local diff = { create = {}, edit = {}, unchanged = 0, full = {} }
  icons = icons or {}
  for _, m in ipairs(wanted) do
    local body = current[m.name]
    if body ~= nil and normal(body) == normal(m.body) and (m.icon == nil or icons[m.name] == m.icon) then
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

--- The names of the spells the plan's macros cast ({id}, {a|b} and {form:id} tokens; nameOf(id) gives a name): a
--- slot holding one of these is covered by a macro.
function CombatSetup.Covered(macros, nameOf)
  local covered = {}
  for _, m in ipairs(macros or {}) do
    for inner in string.gmatch(m.body, "{%??([%w:|]+)}") do
      if not string.match(inner, "^%a+:") or string.match(inner, "^form:") then
        for id in string.gmatch(inner, "%d+") do
          local name = nameOf(tonumber(id))
          if name then covered[name] = true end
        end
      end
    end
  end
  return covered
end

--- Where the macros go. One with a `bar` button takes that main-bar slot, and with `forms` the same button on each
--- page in env.formPages; bar = "free" takes the first empty main-bar slot while the macro is on no bar; bar = false
--- (a mouse-button macro) takes none; any other takes the first empty SLOTS slot while it is on no bar. A slot a
--- macro takes that holds a Tauracle macro or a spell a macro casts (env.covered, by name) is replaced; anything
--- else moves to the first empty SPARE slot, and with none keeps its slot. A bar macro leaves every other slot it
--- holds. env: actionAt(slot) -> { name, kind } | nil, slotsOf(name) -> { slot }, covered, formPages.
--- { places = { { name, slot, was, move, drop } }, clears = { { name, slot } }, unplaced = { { name, slot, was } } }.
function CombatSetup.Layout(macros, env)
  local out, taken = { places = {}, clears = {}, unplaced = {} }, {}
  local function first(list)
    for _, slot in ipairs(list) do
      if not taken[slot] and env.actionAt(slot) == nil then return slot end
    end
  end
  local main = {}
  for slot = 1, 12 do main[slot] = slot end
  for _, m in ipairs(macros) do
    local targets, onBars = {}, #env.slotsOf(m.name) > 0
    if m.bar == "free" then
      if not onBars then targets[1] = first(main) end
    elseif type(m.bar) == "number" then
      targets[1] = m.bar
      if m.forms then
        for _, page in ipairs(env.formPages or {}) do targets[#targets + 1] = (page - 1) * 12 + m.bar end
      end
    elseif m.bar ~= false and not onBars then
      targets[1] = first(CombatSetup.SLOTS)
      if not targets[1] then out.unplaced[#out.unplaced + 1] = { name = m.name } end
    end
    local isTarget = {}
    for _, slot in ipairs(targets) do
      isTarget[slot], taken[slot] = true, true
      local a = env.actionAt(slot)
      if not (a and a.kind == "macro" and a.name == m.name) then
        local place = { name = m.name, slot = slot, was = a and a.name }
        local ours = a ~= nil and a.kind == "macro" and string.sub(a.name or "", 1, 5) == "TAUR_"
        place.drop = a ~= nil and (ours or (a.kind == "spell" and env.covered[a.name] == true)) or nil
        if a and not place.drop then
          place.move = first(CombatSetup.SPARE)
          if place.move then taken[place.move] = true end
        end
        if a and not place.move and not place.drop then
          out.unplaced[#out.unplaced + 1] = { name = m.name, slot = slot, was = a.name }
        else
          out.places[#out.places + 1] = place
        end
      end
    end
    if type(m.bar) == "number" then
      for _, slot in ipairs(env.slotsOf(m.name)) do
        if not isTarget[slot] then out.clears[#out.clears + 1] = { name = m.name, slot = slot } end
      end
    end
  end
  return out
end

--- The mouse buttons to bind for the wanted macros (only those in `names`, a set; each on its plan `key`) and, with
--- `interact`, the Interact key: { key, command, label, was } for each key whose binding differs.
function CombatSetup.Bindings(wanted, names, interact, bindingOf)
  local list = {}
  local function add(key, command, label)
    local was = bindingOf(key) or ""
    if was ~= command then list[#list + 1] = { key = key, command = command, label = label, was = was } end
  end
  for _, m in ipairs(wanted) do
    if m.key and names[m.name] then add(m.key, "MACRO " .. m.name, m.name) end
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
