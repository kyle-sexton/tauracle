local _, ns = ...

local CombatSetup = {}

CombatSetup.SLOTS, CombatSetup.SPARE = {}, {}
for _, range in ipairs({ { 61, 72 }, { 49, 60 }, { 25, 36 }, { 37, 48 }, { 1, 12 } }) do
  for slot = range[1], range[2] do
    CombatSetup.SLOTS[#CombatSetup.SLOTS + 1] = slot
    if slot > 12 then CombatSetup.SPARE[#CombatSetup.SPARE + 1] = slot end
  end
end

-- The action pages every class shares, as the player sees them (installed EllesmereUIActionBars.lua's bar list: page
-- 6 is Action Bar 2, 5 Bar 3, 3 Bar 4, 4 Bar 5). Pages 7 to 10 are the main bar's form, stance and stealth pages
-- (EUI_ActionBars_Paging.lua: page 6 plus the bonus bar offset), which differ by class: their labels come from the
-- class's pages in the plan's bar roles (data/research/bar-roles.json).
CombatSetup.PAGE_NAMES = { [1] = "Main bar", [3] = "Bar 4", [4] = "Bar 5", [5] = "Bar 3", [6] = "Bar 2" }
--- A class's pages ({ key, page, spells, label }) from the plan's bar roles; none for a class they do not list.
function CombatSetup.ClassPages(roles, class)
  local c = roles and roles.classes and roles.classes[class]
  return c and c.pages or {}
end

function CombatSetup.MacroPages(roles, class, known, pages, dropped)
  if not pages then return { 1 } end
  local c, wanted, out = roles and roles.classes and roles.classes[class], {}, {}
  dropped = dropped or {}
  for _, key in ipairs(pages) do wanted[key] = true end
  for _, p in ipairs(c and c.pages or {}) do
    local has = wanted[p.key] and p.spells == nil
    for _, id in ipairs(wanted[p.key] and p.spells or {}) do
      if known(id) and not dropped[id] then has = true end
    end
    if has then out[#out + 1] = p.page end
  end
  return out
end

--- "Main bar 2", "Bar 2 button 3", a page of `pages` (the class's, ClassPages) "Cat Form bar 1", and a page the class
--- does not list "Bar page 7 button 1".
function CombatSetup.SlotLabel(slot, pages)
  local page, index = math.floor((slot - 1) / 12) + 1, (slot - 1) % 12 + 1
  if page == 1 then return CombatSetup.PAGE_NAMES[1] .. " " .. index end
  if CombatSetup.PAGE_NAMES[page] then return CombatSetup.PAGE_NAMES[page] .. " button " .. index end
  for _, p in ipairs(pages or {}) do
    if p.page == page and p.label then return p.label .. " " .. index end
  end
  return "Bar page " .. page .. " button " .. index
end

CombatSetup.INTERACT = { key = "BUTTON3", command = "INTERACTTARGET", label = "Interact" }
CombatSetup.KEY_NAMES = { BUTTON3 = "Middle mouse button", BUTTON4 = "Side mouse button 4", BUTTON5 = "Side mouse button 5" }
function CombatSetup.KeyLabel(key) return CombatSetup.KEY_NAMES[key] or key end

--- A macro's mouse button: its "macroKey" .. name setting (Options.lua, "none" for none), the plan's key while it has
--- no setting. `settings` is the Settings port.
function CombatSetup.KeyOf(m, settings)
  local setting = "macroKey" .. m.name
  if not settings:Option(setting) then return m.key end
  local key = settings:Get(setting)
  return key ~= "none" and key or nil
end

-- Macros another slice writes (Features/Automation/Helpers.lua): placed on a free main-bar slot, never deleted.
CombatSetup.KEPT = { TAUR_Target = true }

CombatSetup.LOOT = { { name = "autoLootDefault", value = "1" }, { name = "SoftTargetInteract", value = "3" } }

local MAX_BODY = 255

local function number(text)
  return text and tonumber((string.gsub(text, ",", "")))
end

--- What an item's tooltip text says it does: { health, mana } restored (nil when it names none), and whether it is
--- eaten or drunk ("seated while eating", "while drinking").
function CombatSetup.Restores(text)
  text = text or ""
  return { health = number(string.match(text, "Restores ([%d%.,]+) health")),
    mana = number(string.match(text, "([%d%.,]+) mana")), eat = string.find(text, "eating", 1, true) ~= nil,
    drink = string.find(text, "drinking", 1, true) ~= nil }
end

local RESTORES = { food = "health", drink = "mana" }

-- Whether a bag item ({ id, spell, text }) is food (kind "food") or drink: its use spell ("Food", "Drink";
-- "Refreshment" is both), else its tooltip (eaten or drunk), else the ids (`ids`, a set: the plan's and the vendored
-- lists').
local function fits(kind, item, ids, said)
  local spell = item.spell or ""
  if spell == "Refreshment" or spell == "Food & Drink" then return true end
  if spell == "Food" or spell == "Drink" then return (spell == "Food") == (kind == "food") end
  if said.eat or said.drink then return (kind == "food" and said.eat) or (kind == "drink" and said.drink) end
  return ids[item.id] == true
end

--- The food or drink to use, and how much it restores (nil when its tooltip does not say): of the bags' items
--- ({ id, name, minLevel, spell, text }) that are food (or drink) and that the character can use at `level`. With the
--- health (mana) missing known, the one restoring the least that still covers it, else the one restoring the most; with
--- it unknown (the game hides it), the lowest-level one, the least restoring among equals; ties go to the lower level.
function CombatSetup.Choose(kind, ids, items, level, missing)
  local list = {}
  for _, item in ipairs(items or {}) do
    local said = CombatSetup.Restores(item.text)
    if (item.minLevel or 0) <= (level or 1) and fits(kind, item, ids, said) then
      list[#list + 1] = { item = item, restore = said[RESTORES[kind]], level = item.minLevel or 0 }
    end
  end
  local best
  local function better(c)
    if not best then return true end
    if missing and c.restore and best.restore and c.restore ~= best.restore then
      local covers, bestCovers = c.restore >= missing, best.restore >= missing
      if covers ~= bestCovers then return covers end
      if covers then return c.restore < best.restore end
      return c.restore > best.restore
    end
    if missing and (c.restore ~= nil) ~= (best.restore ~= nil) then return c.restore ~= nil end
    if c.level ~= best.level then return c.level < best.level end
    return (c.restore or 0) < (best.restore or 0)
  end
  for _, c in ipairs(list) do if better(c) then best = c end end
  if not best then return nil end
  return best.item, best.restore
end

--- What a potion's tooltip text says it restores: { health, mana }, the top of a range ("Restores 140 to 180 health"),
--- each nil when it names none; {} for food and drink (eaten or drunk over time).
function CombatSetup.PotionRestores(text)
  text = text or ""
  if string.find(text, "eating", 1, true) or string.find(text, "drinking", 1, true) then return {} end
  local out = {}
  for _, what in ipairs({ "health", "mana" }) do
    local _, high = string.match(text, "[Rr]estores ([%d,]+) to ([%d,]+) " .. what)
    out[what] = number(high) or number(string.match(text, "[Rr]estores ([%d,]+) " .. what))
  end
  return out
end

local POTIONS = { hpotion = "health", mpotion = "mana" }
local MEALS = { Food = true, Drink = true, Refreshment = true, ["Food & Drink"] = true }

--- The strongest healing (kind "hpotion") or mana ("mpotion") potion of the bags' items ({ id, name, minLevel, spell,
--- text }) the character can use at `level`, and what it restores: any item whose tooltip says it restores health
--- (mana), food and drink aside, or one of `listed` ("a|b", strongest first). Most restored wins, the higher level on a
--- tie; the listed order where a tooltip is not read yet.
function CombatSetup.Strongest(kind, listed, items, level)
  local order, n = {}, 0
  for id in string.gmatch(listed or "", "%d+") do
    n = n + 1
    order[tonumber(id)] = n
  end
  local best
  local function better(c)
    if not best then return true end
    if c.restore and best.restore and c.restore ~= best.restore then return c.restore > best.restore end
    if (c.restore == nil or best.restore == nil) and c.index and best.index and c.index ~= best.index then return c.index < best.index end
    if (c.restore ~= nil) ~= (best.restore ~= nil) then return c.restore ~= nil end
    return c.level > best.level
  end
  for _, item in ipairs(items or {}) do
    local restore = CombatSetup.PotionRestores(item.text)[POTIONS[kind]]
    if (item.minLevel or 0) <= (level or 1) and not MEALS[item.spell or ""] and (restore or order[item.id]) then
      local c = { item = item, restore = restore, index = order[item.id], level = item.minLevel or 0 }
      if better(c) then best = c end
    end
  end
  if not best then return nil end
  return best.item, best.restore
end

local LETTER = { Horde = "H", Alliance = "A" }

--- The Now tab's line while the bags hold no potion: the strongest of `listed` (healing potions, strongest first) the
--- character can use at env.level that a vendor friendly to env.faction sells, and the nearest such vendor on the
--- player's map (env.here = { uiMapId, x, y }); else the strongest it can use, sold by none. env.vendors(id) ->
--- { name, requiredLevel, vendors = { npcId } } and env.npc(id) -> { name, friendly, points } read the vendor data;
--- without env.vendors (QuestieDB not loaded) no potion or vendor is named.
function CombatSetup.BuyLine(listed, env)
  local head = "No healing potion in your bags: buy "
  if not env.vendors then return head .. "one; QuestieDB is not loaded, so no vendor is named." end
  local function friendly(npc) return npc.friendly == nil or npc.friendly == "AH" or npc.friendly == LETTER[env.faction] end
  local usable
  for id in string.gmatch(listed or "", "%d+") do
    local item = env.vendors(tonumber(id))
    if item and (item.requiredLevel or 0) <= (env.level or 1) then
      usable = usable or item
      local sellers = {}
      for _, npcId in ipairs(item.vendors or {}) do
        local npc = env.npc(npcId)
        if npc and friendly(npc) then sellers[#sellers + 1] = npc end
      end
      if #sellers > 0 then
        local near, at, far
        for _, npc in ipairs(sellers) do
          for _, p in ipairs(npc.points or {}) do
            if env.here and p.uiMapId == env.here.uiMapId then
              local d = (p.x - env.here.x) ^ 2 + (p.y - env.here.y) ^ 2
              if not far or d < far then near, at, far = npc, p, d end
            end
          end
        end
        local name = item.name or ("item " .. id)
        if not near then return head .. name .. "; no vendor on this map sells it." end
        return string.format("%s%s from %s (%.1f, %.1f).", head, name, near.name, at.x * 100, at.y * 100)
      end
    end
  end
  if not usable then return head .. "one; the vendor data has none for your level." end
  return head .. (usable.name or "one") .. "; no vendor in the data sells it (alchemists make it)."
end

-- The ids of `listed` ("a|b") and of the vendored list for `kind`, as a set.
local function idSet(listed, extra)
  local ids = {}
  for id in string.gmatch(listed or "", "%d+") do ids[tonumber(id)] = true end
  for _, id in ipairs(extra or {}) do ids[id] = true end
  return ids
end
CombatSetup.IdSet = idSet

--- The spell ids a template requires, by {spellId} or {form:spellId} (a choice {a|b}, an item or an optional {?...}
--- token is checked when the body resolves).
function CombatSetup.Tokens(template)
  local ids = {}
  for id in string.gmatch(template, "{(%d+)}") do ids[#ids + 1] = tonumber(id) end
  for id in string.gmatch(template, "{form:(%d+)}") do ids[#ids + 1] = tonumber(id) end
  return ids
end

CombatSetup.NOTHING_TO_EAT = "# Tauracle: nothing to eat or drink now"
-- What the potion macro holds while the bags hold no potion.
CombatSetup.NO_POTION = "# Tauracle: no potion in the bags"
-- The whole body of the buff macro ({buff}) while nobody near lacks a buff, or while the game hides who has which.
CombatSetup.NOTHING_TO_BUFF = "# Tauracle: every buff is up"
CombatSetup.BUFFS_HIDDEN = "# Tauracle: the game hides the buffs now"

--- The next buff to cast: "[@unit] Spell" for the first unit (env.units(), in order: you, your party in range, your
--- friendly target) lacking the first of `buffs` it lacks, and that rank's spell id. Each buff ({ spells = ranks
--- lowest first, names = the spells whose names count as having it, the group version included, self = true for one
--- cast on yourself only }) is cast by the name of its highest known rank. nil and "buffed" when nobody lacks one,
--- "hidden" when that holds only because some auras cannot be read, "none" when no buff is known.
--- env: known(id), spellName(id), units(), hasAura(unit, names) -> true | false | nil.
function CombatSetup.NextBuff(buffs, env)
  local list = {}
  for _, b in ipairs(buffs or {}) do
    local cast, id
    for i = #(b.spells or {}), 1, -1 do
      if env.known(b.spells[i]) then
        id = b.spells[i]
        cast = env.spellName(id)
        break
      end
    end
    if cast then
      local names = {}
      for _, n in ipairs(b.names or {}) do names[#names + 1] = env.spellName(n) end
      if #names == 0 then names[1] = cast end
      list[#list + 1] = { cast = cast, id = id, names = names, self = b.self }
    end
  end
  if #list == 0 then return nil, "none" end
  local hidden = false
  for _, unit in ipairs(env.units() or {}) do
    for _, b in ipairs(list) do
      if not b.self or unit == "player" then
        local has = env.hasAura(unit, b.names)
        if has == false then return "[@" .. unit .. "] " .. b.cast, nil, b.id end
        if has == nil then hidden = true end
      end
    end
  end
  return nil, hidden and "hidden" or "buffed"
end

-- One token's text: {form:id} the form's stance-bar index; {item:a|b} the name of the first item the bags hold;
-- {food:a|b} and {drink:a|b} the food or drink the bags hold that fits (Choose; the ids and env.supplies tell food from
-- drink as a last resort; env.chosen, when given, records the pick),
-- or nil and "sated" while env.sated says health (food) or mana (drink) is high; {hpotion:a|b} and {mpotion:a|b} the
-- strongest healing or mana potion the bags hold (Strongest), or nil and "nopotion";
-- {a|b} the name of the first spell known; {id} the spell's name (Wanted checks it is known; {?id} checks it here). nil
-- when none applies.
local function token(inner, env, optional)
  if inner == "buff" then
    if not env.buff then return nil, "none" end
    return env.buff.line, env.buff.why
  end
  local forms = string.match(inner, "^form:([%d|]+)$")
  if forms then
    local indexes = {}
    for id in string.gmatch(forms, "%d+") do
      local index = env.formIndex(tonumber(id))
      if index then indexes[#indexes + 1] = tostring(index) end
    end
    return #indexes > 0 and table.concat(indexes, "/") or nil
  end
  local kind, listed = string.match(inner, "^(%a+):([%d|]+)$")
  if POTIONS[kind] then
    if not env.consumables then return nil end
    local item, restore = CombatSetup.Strongest(kind, listed, env.consumables(), env.level)
    if env.chosen then env.chosen[kind] = item and { id = item.id, name = item.name, restore = restore } end
    if not item then return nil, "nopotion" end
    return item.name
  end
  if kind == "food" or kind == "drink" then
    if env.sated and env.sated[kind] then return nil, "sated" end
    if not env.consumables then return nil end
    local item, restore = CombatSetup.Choose(kind, idSet(listed, env.supplies and env.supplies[kind]), env.consumables(),
      env.level, env.missing and env.missing[kind])
    if env.chosen then env.chosen[kind] = item and { id = item.id, name = item.name, restore = restore } end
    return item and item.name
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

--- The body with each token resolved (`token` above); a token written {?...} that resolves to nothing drops its clause
--- of a multi-clause line (clauses split at `;`), else its line (an optional racial, potion or food). nil and the token when a required one is not known yet; nil and
--- "nothing" when no line but #showtooltip is left, except NOTHING_TO_EAT when a food or drink line dropped because
--- health or mana is high (env.sated), and NO_POTION when a potion line dropped for want of one, so the macro stays
--- and does nothing. env: spellName(id), formIndex(id), known(id), itemCount(id)?, itemName(id)?, sated?.
-- A {buff} outcome that replaces the whole body (its other lines, a /cancelform, must not run either).
local WHOLE = { buffed = CombatSetup.NOTHING_TO_BUFF, hidden = CombatSetup.BUFFS_HIDDEN }

function CombatSetup.Resolve(template, env)
  local missing, sated, nopotion, whole, none, unloaded
  local function fill(text)
    local drop = false
    local out = string.gsub(text, "{(%??)([%w:|]+)}", function(optional, inner)
      local value, why, id = token(inner, env, optional == "?")
      if value == nil then
        if why == "sated" then sated = true end
        if why == "nopotion" then nopotion = true end
        if WHOLE[why] then whole = WHOLE[why] elseif why == "none" then none = true end
        if why == "unloaded" and optional == "?" then unloaded = unloaded or id end
        if optional == "?" then drop = true else missing = missing or tonumber(string.match(inner, "%d+")) end
      end
      return value or ""
    end)
    return out, drop
  end
  local lines = {}
  for line in string.gmatch(template .. "\n", "([^\n]*)\n") do
    local text, drop = fill(line)
    local command, rest = string.match(line, "^(/%a+%s+)(.*)$")
    if drop and command and string.find(rest, ";", 1, true) then
      local kept = {}
      for clause in string.gmatch(rest .. ";", "([^;]*);") do
        local part, gone = fill(clause)
        if not gone then kept[#kept + 1] = string.match(part, "^%s*(.-)%s*$") end
      end
      if #kept > 0 then text, drop = command .. table.concat(kept, "; "), false end
    end
    if not drop then lines[#lines + 1] = text end
  end
  if missing then return nil, missing end
  if unloaded then return nil, "not loaded " .. unloaded end
  if none then return nil, "nothing" end
  if whole then return whole end
  local commands = 0
  for _, line in ipairs(lines) do if not string.match(line, "^#showtooltip") then commands = commands + 1 end end
  if commands == 0 then
    if sated then return CombatSetup.NOTHING_TO_EAT end
    if nopotion then return CombatSetup.NO_POTION end
    return nil, "nothing"
  end
  return table.concat(lines, "\n")
end

function CombatSetup.FormBranches(template, env)
  local listed, kept, why = {}, {}, {}
  local quiet = setmetatable({ chosen = false }, { __index = env })
  for line in string.gmatch(template .. "\n", "([^\n]*)\n") do
    local rest = string.match(line, "^/%a+%s+(.*)$")
    for clause in string.gmatch((rest or "") .. ";", "([^;]*);") do
      local guards = {}
      for at, forms in string.gmatch(clause, "()form:{%??form:([%d|]+)}") do
        if string.sub(clause, at - 2, at - 1) ~= "no" then guards[#guards + 1] = forms end
      end
      if #guards > 0 then
        local gone = false
        for optional, inner in string.gmatch(clause, "{(%??)([%w:|]+)}") do
          if token(inner, quiet, optional == "?") == nil then gone = true end
        end
        local modified = string.find(string.match(clause, "^(.*%])") or "", "mod", 1, true) ~= nil
        for _, forms in ipairs(guards) do
          local ids, found = {}, false
          for id in string.gmatch(forms, "%d+") do
            ids[#ids + 1] = tonumber(id)
            if env.formIndex(tonumber(id)) then found = true end
          end
          for _, id in ipairs(ids) do
            listed[id] = true
            if found and not gone and not modified then kept[id] = true end
            if not found then why[id] = "no stance index" elseif gone and not why[id] then why[id] = "no spell" end
          end
        end
      end
    end
  end
  local out = { dropped = {}, warnings = {} }
  local ids = {}
  for id in pairs(listed) do ids[#ids + 1] = id end
  table.sort(ids)
  for _, id in ipairs(ids) do
    if not kept[id] then
      out.dropped[id] = true
      if env.known(id) then out.warnings[#out.warnings + 1] = { form = id, why = why[id] or "no branch without a modifier" } end
    end
  end
  return out
end

function CombatSetup.DroppedForms(macros, env)
  local out = {}
  for _, m in ipairs(macros or {}) do out[m.name] = CombatSetup.FormBranches(m.body or "", env).dropped end
  return out
end

-- The icon file id the game gives an item it has not loaded: the question mark.
local QUESTION_MARK = 134400

-- The bodies that do nothing, which show a macro's doneIcon.
local DONE = { [CombatSetup.NOTHING_TO_BUFF] = true, [CombatSetup.NOTHING_TO_EAT] = true, [CombatSetup.NO_POTION] = true }

-- A macro's icon: its doneIcon while it has nothing to do, else the icon of the food it eats or, eating none, of the
-- drink it drinks, the healing potion, else the mana potion (env.itemIcon), or of the buff it casts (env.spellIcon),
-- else its own icon, never the question mark.
local function iconOf(m, body, chosen, env)
  if DONE[body] and m.doneIcon then return m.doneIcon end
  local pick = chosen.food or chosen.drink or chosen.hpotion or chosen.mpotion
  local icon = pick and env.itemIcon and env.itemIcon(pick.id)
  if not pick and env.buff and env.buff.id and env.spellIcon and string.find(m.body, "{buff}", 1, true) then
    icon = env.spellIcon(env.buff.id)
  end
  if icon and icon ~= QUESTION_MARK then return icon end
  return m.icon
end

--- The macros the character can use now, resolved: { name, role, body, icon }, and the rest with a reason.
--- env: level, known(id), spellName(id), formIndex(id), itemIcon(id)?.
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
    local chosen, prior = {}, env.chosen
    if not reason then
      env.chosen = chosen
      body, missing = CombatSetup.Resolve(m.body, env)
      env.chosen = prior
      if not body then
        reason = missing == "nothing" and "nothing to use" or type(missing) == "string" and missing or ("no name " .. tostring(missing))
      end
    end
    if body and #body > MAX_BODY then reason = "too long" end
    if reason then
      skipped[#skipped + 1] = { name = m.name, reason = reason }
    else
      local branches = CombatSetup.FormBranches(m.body, env)
      wanted[#wanted + 1] = { name = m.name, role = m.role, body = body, bar = m.bar, pages = m.pages, key = m.key,
        icon = iconOf(m, body, chosen, env), dropped = branches.dropped, warnings = branches.warnings }
    end
  end
  return wanted, skipped
end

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

CombatSetup.ATTACK = 6603

function CombatSetup.Covered(macros, nameOf)
  local covered, by = {}, {}
  for _, m in ipairs(macros or {}) do
    local own = by[m.name] or {}
    by[m.name] = own
    local function add(name)
      if name then covered[name], own[name] = true, true end
    end
    for inner in string.gmatch(m.body, "{%??([%w:|]+)}") do
      if not string.match(inner, "^%a+:") or string.match(inner, "^form:") then
        for id in string.gmatch(inner, "%d+") do add(nameOf(tonumber(id))) end
      end
    end
    if string.find(m.body, "/startattack", 1, true) then add(nameOf(CombatSetup.ATTACK) or "Attack") end
  end
  return covered, by
end

-- The side bars (Bar 2 to Bar 5) show whatever the main bar pages to.
local function always(slot) return slot >= 25 and slot <= 72 end
local function pageOf(slot) return math.floor((slot - 1) / 12) + 1 end

--- Where the macros go. One with a `bar` button takes that button on each page env.pagesOf(m) gives (the main bar
--- alone without it, or for a macro with no page list); bar = "free" takes the first empty main-bar slot while the macro is on no bar; bar = false
--- (a mouse-button macro) takes none; any other takes the first empty SLOTS slot while it is on no bar. A slot a
--- macro takes that holds a Tauracle macro is replaced; anything else, a spell the macro casts too (the player
--- keeps a button for each), moves to the first empty SPARE slot, and with none keeps its slot. A bar macro leaves
--- every other slot it holds. An action never moves twice: a second copy, or one with a copy the player still sees
--- on a slot the layout keeps (a side bar, or the same page), is dropped (`kept` names that slot). A slot the bar
--- layout gives the macro (env.allowed, BarLayout.MacroSlots) is not cleared either.
--- env: actionAt(slot) -> { name, kind } | nil, slotsOf(name) -> { slot }, pagesOf(m) -> { page }?, allowed (name -> { slot })?.
--- { places = { { name, slot, was, move, drop, kept } }, clears = { { name, slot } }, unplaced = { { name, slot, was } } }.
function CombatSetup.Layout(macros, env)
  local out, taken = { places = {}, clears = {}, unplaced = {} }, {}
  local function first(list)
    for _, slot in ipairs(list) do
      if not taken[slot] and env.actionAt(slot) == nil then return slot end
    end
  end
  -- The slots macros take by button, and where each action sits now (kind:name -> slots).
  local function buttons(m)
    local list = {}
    for _, page in ipairs(m.pages and env.pagesOf and env.pagesOf(m) or { 1 }) do list[#list + 1] = (page - 1) * 12 + m.bar end
    return list
  end
  local fixed, at = {}, {}
  for _, m in ipairs(macros) do
    if type(m.bar) == "number" then
      for _, slot in ipairs(buttons(m)) do fixed[slot] = true end
    end
  end
  for slot = 1, 120 do
    local a = env.actionAt(slot)
    if a then
      local k = a.kind .. ":" .. tostring(a.name)
      at[k] = at[k] or {}
      table.insert(at[k], slot)
    end
  end
  local movedTo = {}
  -- A copy of `a` the player still sees once `slot` changes: on a side bar or on slot's page, kept by the layout.
  local function copyOf(a, slot)
    for _, s in ipairs(at[a.kind .. ":" .. tostring(a.name)] or {}) do
      if s ~= slot and not fixed[s] and not taken[s] and (always(s) or pageOf(s) == pageOf(slot)) then return s end
    end
  end
  local main = {}
  for slot = 1, 12 do main[slot] = slot end
  for _, m in ipairs(macros) do
    local targets, onBars = {}, #env.slotsOf(m.name) > 0
    if m.bar == "free" then
      if not onBars then targets[1] = first(main) end
    elseif type(m.bar) == "number" then
      targets = buttons(m)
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
        place.drop = ours or nil
        if a and not place.drop then
          local k = a.kind .. ":" .. tostring(a.name)
          place.kept = movedTo[k] or copyOf(a, slot)
          if place.kept then
            place.drop = true
          else
            place.move = first(CombatSetup.SPARE)
            if place.move then taken[place.move], movedTo[k] = true, place.move end
          end
        end
        if a and not place.move and not place.drop then
          out.unplaced[#out.unplaced + 1] = { name = m.name, slot = slot, was = a.name }
        else
          out.places[#out.places + 1] = place
        end
      end
    end
    for _, slot in ipairs((env.allowed or {})[m.name] or {}) do isTarget[slot] = true end
    for _, slot in ipairs(env.slotsOf(m.name)) do
      if type(m.bar) == "number" and not isTarget[slot] then out.clears[#out.clears + 1] = { name = m.name, slot = slot } end
    end
  end
  return out
end

local function same(x, y)
  if x == nil or y == nil then return x == y end
  if x.kind ~= y.kind then return false end
  if x.id ~= nil and y.id ~= nil then return x.id == y.id end
  return x.name == y.name
end

CombatSetup.PLACEABLE = { spell = true, macro = true, item = true }

function CombatSetup.Restore(before, after, actionAt)
  local out = { clears = {}, places = {}, changed = {}, skipped = {} }
  for slot = 1, 120 do
    local b, a = before[slot], after[slot]
    if not same(b, a) then
      local now = actionAt(slot)
      if not same(now, a) then
        out.changed[#out.changed + 1] = slot
      elseif b and not CombatSetup.PLACEABLE[b.kind] then
        out.skipped[#out.skipped + 1] = { slot = slot, name = b.name }
      else
        if now then out.clears[#out.clears + 1] = slot end
        if b then out.places[#out.places + 1] = { slot = slot, action = b } end
      end
    end
  end
  return out
end

--- Undoing the last setup's key bindings, from each key's command before and after it (key -> command, "" for none)
--- and bindingOf(key) now: each key the setup changed and nobody changed since goes back, unbound when it was free
--- before; a key bound to something else since is left (`changed`). { sets = { { key, command } }, clears = { key },
--- changed = { key } }, keys in order.
function CombatSetup.RestoreBindings(before, after, bindingOf)
  local out, keys = { sets = {}, clears = {}, changed = {} }, {}
  for key in pairs(after) do keys[#keys + 1] = key end
  table.sort(keys)
  for _, key in ipairs(keys) do
    local was = before[key] or ""
    if was ~= after[key] then
      if (bindingOf(key) or "") ~= after[key] then
        out.changed[#out.changed + 1] = key
      elseif was == "" then
        out.clears[#out.clears + 1] = key
      else
        out.sets[#out.sets + 1] = { key = key, command = was }
      end
    end
  end
  return out
end

--- The keys to bind for the wanted macros (only those in `names`, a set) and, with `interact`, the Interact key:
--- { key, command, label, was, macro } for each key whose binding differs, and { key, unbind = true, ... } for the key
--- Tauracle bound a macro to before (opts.bound: name -> key) that still holds it while its key is now another or
--- none. A macro's key is opts.keyOf(m) (its setting; the plan's `key` without opts). A macro the player bound to some
--- other key (opts.keysOf(command) -> { key }) is left there; two macros on one key: the first keeps it; a macro on
--- the Interact key keeps Interact off it.
function CombatSetup.Bindings(wanted, names, interact, bindingOf, opts)
  opts = opts or {}
  local bound, keysOf = opts.bound or {}, opts.keysOf or function() return {} end
  local list, taken = {}, {}
  local function add(key, command, label, macro)
    local was = bindingOf(key) or ""
    if was ~= command then list[#list + 1] = { key = key, command = command, label = label, was = was, macro = macro } end
  end
  for _, m in ipairs(wanted) do
    if names[m.name] then
      local command = "MACRO " .. m.name
      local key, old = m.key, bound[m.name]
      if opts.keyOf then key = opts.keyOf(m) end
      if key and taken[key] then key = nil end
      if old and old ~= key and bindingOf(old) == command then
        list[#list + 1] = { key = old, command = "", label = m.name, was = command, macro = m.name, unbind = true }
      end
      if key then
        taken[key] = true
        local moved = false
        for _, k in ipairs(keysOf(command)) do if k ~= key and k ~= old then moved = true end end
        if not moved then add(key, command, m.name, m.name) end
      end
    end
  end
  if interact and not taken[CombatSetup.INTERACT.key] then
    add(CombatSetup.INTERACT.key, CombatSetup.INTERACT.command, CombatSetup.INTERACT.label)
  end
  return list
end

function CombatSetup.LootChanges(cvarOf)
  local list = {}
  for _, s in ipairs(CombatSetup.LOOT) do
    local was = cvarOf(s.name)
    if was ~= s.value then list[#list + 1] = { name = s.name, value = s.value, was = was } end
  end
  return list
end

--- Undoing the last setup's loot settings, from each CVar's value before and after it (name -> value, only the CVars
--- it changed) and cvarOf(name) now: each one still holding the setup's value goes back; one changed since is left
--- (`changed`). { sets = { { name, value } }, changed = { name } }, in LOOT order.
function CombatSetup.RestoreLoot(before, after, cvarOf)
  local out = { sets = {}, changed = {} }
  for _, s in ipairs(CombatSetup.LOOT) do
    local was, set = before[s.name], after[s.name]
    if was ~= nil and set ~= nil and was ~= set then
      if cvarOf(s.name) ~= set then
        out.changed[#out.changed + 1] = s.name
      else
        out.sets[#out.sets + 1] = { name = s.name, value = was }
      end
    end
  end
  return out
end

ns.Facade:Register("CombatSetup", CombatSetup)
ns.Boot:Step("Features\\CombatSetup\\Service.lua")
