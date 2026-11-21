-- Bar layout slice, the pure part: from the bars, the spellbook, the bags and the plan's macros, where each action
-- belongs by its role (data/research/bar-roles.json, through Generated/Plan.lua barRoles). It only proposes:
-- Features/BarLayout/Preview.lua shows the proposal and writes nothing to the bars.
--
-- Main bar and each form or stance page: the same key holds the same role (KEYS), keys 1 to 5 of a form or stance
-- page nothing else; a shared spell (Attack) holds its key only on a page with no spell of its own of that role; on one whose macros cast spells, keys 6 to 10 hold those spells, then the situational ones and
-- cooldowns. The side bars are zones: bottom-left (61-72) heals, crowd control, buffs and TAUR_Target and TAUR_Panic; right (25-36) travel; right 2
-- (37-48) professions, consumables at the bottom; bottom-right (49-60) racials and what found no key of its role.
-- What has no role stays where it is, and pages not laid out (13-24, a form the character lacks) are untouched.
local _, ns = ...

local Layout = {}

Layout.KEYS = { attack = { 1 }, finisher = { 2 }, opener = { 3 }, area = { 4 }, control = { 5 }, situational = { 6, 7, 8 },
  cooldown = { 9, 10 }, buff = { 11 } }
Layout.MAIN = { "attack", "finisher", "opener", "area", "control", "situational", "cooldown", "buff" }
Layout.ROLES = { "attack", "finisher", "opener", "area", "control", "situational", "cooldown", "buff", "utility", "travel",
  "profession", "shared", "skip" }
local IS_MAIN = {}
for _, r in ipairs(Layout.MAIN) do IS_MAIN[r] = true end
local ATTACK = 6603
-- The side bars by the label the player sees (CombatSetup.PAGE_NAMES) in the order the preview lists them.
Layout.SIDE = { { first = 61, name = "Bar 2 (bottom left)" }, { first = 49, name = "Bar 3 (bottom right)" },
  { first = 25, name = "Bar 4 (right)" }, { first = 37, name = "Bar 5 (right 2)" } }

local function nameOf(e) return type(e) == "string" and e or e.name end

--- The role index for a class and spec tab name: byName (name -> { name, role, pages, rank }), order (rank order),
--- items (id -> { role, potion }), and the class block (pages, defaultPages, macroPages).
local function classOf(roles, class)
  return roles.classes and roles.classes[class] or { pages = { { key = "none", page = 1, label = "Main bar" } },
    defaultPages = { "none" }, roles = {} }
end

function Layout.Index(roles, class, spec)
  local cls = classOf(roles, class)
  local index = { byName = {}, order = {}, prefixes = {}, items = {}, class = cls }
  local function add(role, e, default, shared)
    local name = nameOf(e)
    if index.byName[name] then return end
    local over = type(e) == "table" and e.spec and spec and e.spec[spec]
    local item = { name = name, role = over or role, pages = type(e) == "table" and e.pages or default, rank = #index.order + 1,
      shared = shared }
    index.byName[name] = item
    index.order[#index.order + 1] = item
  end
  local shared = roles.shared and roles.shared.roles or {}
  for _, role in ipairs(Layout.ROLES) do
    local g = cls.roles and cls.roles[role]
    for _, e in ipairs(g and g.spells or {}) do add(role, e, cls.defaultPages) end
    for _, p in ipairs(g and g.prefixes or {}) do index.prefixes[#index.prefixes + 1] = { prefix = p, role = role, pages = cls.defaultPages } end
    for _, e in ipairs(shared[role] and shared[role].spells or {}) do add(role, e, { "all" }, true) end
  end
  local items = roles.items or {}
  local potions = {}
  for _, id in ipairs(items.consumable and items.consumable.potions or {}) do potions[id] = true end
  for _, kind in ipairs({ "travel", "consumable" }) do
    for i, id in ipairs(items[kind] and items[kind].ids or {}) do
      index.items[id] = { role = kind == "travel" and "travel" or "consumable", potion = potions[id] == true, rank = i }
    end
  end
  return index
end

-- The role entry of a spell name, a prefix entry made one on first use.
local function lookup(index, name)
  if not name then return nil end
  local item = index.byName[name]
  if item then return item end
  for _, p in ipairs(index.prefixes) do
    if string.sub(name, 1, #p.prefix) == p.prefix then
      item = { name = name, role = p.role, pages = p.pages, rank = #index.order + 1 }
      index.byName[name] = item
      index.order[#index.order + 1] = item
      return item
    end
  end
end

--- What the plan's macros cast, by macro name (name -> true): {id} and {form:id}; of a choice {a|b} the first known;
--- an optional {?id} when known; Attack for /startattack. Items, food and {buff} cast no spell by name.
--- Also, by macro name, every spell its tokens name, each once in the order the body lists them (each choice whole).
--- env: known(id), spellName(id).
function Layout.Casts(macros, env)
  local out, order = {}, {}
  for _, m in ipairs(macros or {}) do
    local set, list, listed = out[m.name] or {}, order[m.name] or {}, {}
    out[m.name], order[m.name] = set, list
    local function add(id)
      local name = id and env.spellName(id)
      if name then set[name] = true end
    end
    local function name(id)
      local n = env.spellName(id)
      if n and not listed[n] then listed[n], list[#list + 1] = true, n end
    end
    for optional, inner in string.gmatch(m.body or "", "{(%??)([%w:|]+)}") do
      local form = string.match(inner, "^form:(%d+)$")
      if form then
        add(tonumber(form))
        name(tonumber(form))
      elseif not string.find(inner, ":", 1, true) and string.find(inner, "%d") then
        local ids = {}
        for id in string.gmatch(inner, "%d+") do
          ids[#ids + 1] = tonumber(id)
          name(ids[#ids])
        end
        local pick
        for _, id in ipairs(ids) do
          if env.known(id) then pick = id break end
        end
        if not pick and #ids == 1 and optional == "" then pick = ids[1] end
        add(pick)
      end
    end
    if string.find(m.body or "", "/startattack", 1, true) then set[env.spellName(ATTACK) or "Attack"] = true end
  end
  return out, order
end


-- An action's identity: a spell or macro by name, an item by id (by name without one).
local function identity(a)
  if not a then return nil end
  if a.kind == "item" and a.id then return "item:" .. tostring(a.id) end
  return a.kind .. ":" .. tostring(a.name)
end
Layout.Identity = identity

local function eligible(item, page)
  for _, key in ipairs(item.pages or {}) do
    if key == "all" or key == page.key then return true end
  end
  return false
end

-- The pages laid out: page 1 when the class has one, and each form or stance page whose form is known.
local function laidOut(cls, knownId)
  local pages = {}
  for _, p in ipairs(cls.pages or {}) do
    local has = p.spells == nil
    for _, id in ipairs(p.spells or {}) do if knownId(id) then has = true end end
    if has then pages[#pages + 1] = p end
  end
  return pages
end

-- The working state of one proposal.
local function newState(input)
  local index = Layout.Index(input.roles, input.class, input.spec)
  local s = { input = input, index = index, out = {}, taken = {}, notPlaced = {}, left = {}, placedAt = {},
    placedAll = {}, spilled = {}, extra = { utility = {}, shared = {} }, keyCover = {},
    knownId = {}, known = {}, laid = {} }
  for _, k in ipairs(input.known or {}) do
    local name, id = nameOf(k), type(k) == "table" and k.id or nil
    s.known[name], s.knownId[name] = true, id
    lookup(index, name)
  end
  for slot = 1, 120 do
    local a = input.actions[slot]
    if a and a.kind == "spell" then
      s.known[a.name] = true
      lookup(index, a.name)
    end
  end
  s.pages = laidOut(index.class, input.knownId or function() return false end)
  for _, p in ipairs(s.pages) do
    for i = 1, 12 do s.laid[(p.page - 1) * 12 + i] = p end
  end
  for slot = 25, 72 do s.laid[slot] = s.laid[slot] or true end
  return s
end

-- The plan macros with a main-bar key, and the zone macros, that exist in the game.
local function fixedMacro(s, name)
  for _, m in ipairs(s.input.plan or {}) do
    if m.name == name and type(m.bar) == "number" and s.input.macros[name] then return m end
  end
end
local function zoneMacro(s, name)
  local zones = s.input.roles.zones or {}
  for _, n in ipairs(zones.utility and zones.utility.macros or {}) do
    if n == name and s.input.macros[name] then return true end
  end
  return false
end

-- An action's role, or nil (stays where it is): a spell by name ("skip" counts as none), an item by id, a plan
-- macro with a key or a zone macro.
local function roleOf(s, a)
  if a.kind == "spell" then
    local item = lookup(s.index, a.name)
    return item and item.role ~= "skip" and item.role or nil
  elseif a.kind == "item" then
    local item = a.id and s.index.items[a.id]
    return item and item.role or nil
  elseif a.kind == "macro" then
    if fixedMacro(s, a.name) then return "fixed" end
    if zoneMacro(s, a.name) then return "utility" end
  end
  return nil
end

local function place(s, slot, action, role)
  s.out[slot], s.taken[slot] = action, true
  s.placedAt[action.name] = s.placedAt[action.name] or slot
  s.placedAll[action.name] = s.placedAll[action.name] or {}
  table.insert(s.placedAll[action.name], slot)
  if role then action.role = role end
end

-- What has no role keeps its slot; what is on a page not laid out is untouched.
local function pin(s)
  for slot = 1, 120 do
    local a = s.input.actions[slot]
    if a then
      if not s.laid[slot] then
        s.left[#s.left + 1] = { slot = slot, name = a.name, untouched = true }
      elseif not roleOf(s, a) then
        s.out[slot], s.taken[slot] = a, true
        s.left[#s.left + 1] = { slot = slot, name = a.name }
      end
    end
  end
end

-- The pages a plan macro with a key takes: marked forms, page 1 and the class's macro pages; else (TAUR_Buff,
-- TAUR_EatDrink) every page laid out.
local function macroPages(cls, pages, m)
  if not m.forms then return pages end
  local targets = {}
  if pages[1] and pages[1].page == 1 then targets[1] = pages[1] end
  for _, key in ipairs(cls.macroPages or {}) do
    for _, p in ipairs(pages) do if p.key == key then targets[#targets + 1] = p end end
  end
  return targets
end

--- The slots each plan macro with a key takes in the layout (name -> { slot }), the ones combat setup keeps it on.
--- knownId(id) tells the forms and stances the character has.
function Layout.MacroSlots(roles, class, plan, knownId)
  local cls, out = classOf(roles, class), {}
  local pages = laidOut(cls, knownId)
  for _, m in ipairs(plan or {}) do
    if type(m.bar) == "number" then
      out[m.name] = {}
      for _, p in ipairs(macroPages(cls, pages, m)) do table.insert(out[m.name], (p.page - 1) * 12 + m.bar) end
    end
  end
  return out
end

-- Each plan macro with a key on the pages it takes.
local function fixedMacros(s)
  for _, m in ipairs(s.input.plan or {}) do
    if fixedMacro(s, m.name) then
      for _, p in ipairs(macroPages(s.index.class, s.pages, m)) do
        local slot = (p.page - 1) * 12 + m.bar
        if s.taken[slot] then
          s.notPlaced[#s.notPlaced + 1] = { name = m.name, why = Layout.Label(s, slot) .. " holds " .. tostring(s.out[slot].name) .. ", which has no role" }
        else
          place(s, slot, { kind = "macro", name = m.name }, "fixed")
        end
      end
    end
  end
end

-- The spells a macro bound to a key (input.bound: name -> key label) casts, for the preview.
local function coverage(s)
  local bound = {}
  for name in pairs(s.input.bound or {}) do bound[#bound + 1] = name end
  table.sort(bound)
  for _, name in ipairs(bound) do
    for n in pairs((s.input.casts or {})[name] or {}) do
      if not s.keyCover[n] then s.keyCover[n] = { by = name, key = s.input.bound[name] } end
    end
  end
end

local function spellAction(s, item)
  return { kind = "spell", name = item.name, id = s.knownId[item.name] }
end

local function current(s, slot) return s.input.actions[slot] end

local function holds(s, slot, a)
  local c = current(s, slot)
  return c ~= nil and identity(c) == identity(a)
end

-- Whether a spell that found no key of its role goes to the bottom-right bar: it is usable outside any form or
-- stance (page 1, or every page laid out).
local function sharedOk(s, item)
  local count = 0
  for _, p in ipairs(s.pages) do
    if eligible(item, p) then
      count = count + 1
      if p.page == 1 then return true end
    end
  end
  return count == #s.pages
end

local function freeKey(s, base, keys, a)
  for _, k in ipairs(keys) do
    if not s.taken[base + k] and holds(s, base + k, a) then return base + k end
  end
  for _, k in ipairs(keys) do
    if not s.taken[base + k] then return base + k end
  end
end

local ALL_KEYS = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12 }
-- On a form or stance page whose macros cast spells: keys 1 to 5 and 11 keep their role, and 6 to 10 take what
-- those macros cast, then the situational spells and cooldowns, then what found no key of its role.
local SPARE_KEYS = { 6, 7, 8, 9, 10 }
local KEYED = { "attack", "finisher", "opener", "area", "control", "buff" }

local function toShared(s, item)
  if not s.spilled[item.name] then
    s.spilled[item.name] = true
    table.insert(s.extra.shared, item)
  end
end

-- Puts each spell of `list` on the first of `keys` (of the page at `base`) that holds it now, then the rest on the
-- first free one, in list order. Returns those left with no key.
local function onKeys(s, base, keys, list)
  local done, over = {}, {}
  for _, item in ipairs(list) do
    for _, k in ipairs(keys) do
      if not done[item] and not s.taken[base + k] and holds(s, base + k, spellAction(s, item)) then
        place(s, base + k, spellAction(s, item), item.role)
        done[item] = true
      end
    end
  end
  for _, item in ipairs(list) do
    if not done[item] then
      local slot = freeKey(s, base, keys, spellAction(s, item))
      if slot then place(s, slot, spellAction(s, item), item.role) else over[#over + 1] = item end
    end
  end
  return over
end

-- The known spells of the page's main roles by role, in rank order, but those in `skip`. A shared spell of a role
-- (Attack) gives way to the page's own spell of that role: it is returned in `spill`, not in its role.
local function candidates(s, page, skip)
  local cands, own, spill = {}, {}, {}
  for _, item in ipairs(s.index.order) do
    if IS_MAIN[item.role] and not skip[item] and s.known[item.name] and eligible(item, page) then
      cands[item.role] = cands[item.role] or {}
      table.insert(cands[item.role], item)
      if not item.shared then own[item.role] = true end
    end
  end
  for role, list in pairs(cands) do
    if own[role] then
      local keep = {}
      for _, item in ipairs(list) do table.insert(item.shared and spill or keep, item) end
      cands[role] = keep
    end
  end
  return cands, spill
end

-- What found no key of its role: a buff goes to the bottom-left bar, a spell usable outside any form or stance
-- (sharedOk) to the bottom-right bar, each once. Returns the rest, which need a key of the page.
local function spillOff(s, spill)
  local here = {}
  for _, item in ipairs(spill) do
    if item.role == "buff" then
      if not s.spilled["buff:" .. item.name] then
        s.spilled["buff:" .. item.name] = true
        table.insert(s.extra.utility, item)
      end
    elseif sharedOk(s, item) then
      toShared(s, item)
    else
      here[#here + 1] = item
    end
  end
  return here
end

-- The spells the plan macros on a form or stance page cast that belong on that page only, each once, in key order
-- of the macros and the order their bodies list them (input.castOrder).
local function castHere(s, page)
  local list, seen = {}, {}
  if not page.spells then return list end
  local base = (page.page - 1) * 12
  for k = 1, 12 do
    local a = s.out[base + k]
    for _, name in ipairs(a and a.kind == "macro" and (s.input.castOrder or {})[a.name] or {}) do
      local item = lookup(s.index, name)
      if item and not seen[item] and IS_MAIN[item.role] and s.known[name] and eligible(item, page) and not sharedOk(s, item) then
        seen[item], list[#list + 1] = true, item
      end
    end
  end
  return list
end

-- A page whose macros cast spells: keys 6 to 10 hold what they cast, a spell already on one of them keeping it, so
-- a spell learned later takes a free key and moves none; past five, the last go to the bottom-right bar.
local function macroPage(s, page, cast)
  local base, skip = (page.page - 1) * 12, {}
  for _, item in ipairs(cast) do skip[item] = true end
  local cands, yielded = candidates(s, page, skip)
  local spill = {}
  for _, role in ipairs(KEYED) do
    for _, item in ipairs(onKeys(s, base, Layout.KEYS[role], cands[role] or {})) do spill[#spill + 1] = item end
  end
  for _, item in ipairs(yielded) do spill[#spill + 1] = item end
  local list = {}
  for _, group in ipairs({ cast, cands.situational or {}, cands.cooldown or {}, spillOff(s, spill) }) do
    for _, item in ipairs(group) do list[#list + 1] = item end
  end
  local keep, over = {}, {}
  for i, item in ipairs(list) do table.insert(i <= #SPARE_KEYS and keep or over, item) end
  for _, item in ipairs(onKeys(s, base, SPARE_KEYS, keep)) do over[#over + 1] = item end
  for _, item in ipairs(over) do toShared(s, item) end
end

local function mainPage(s, page)
  local cast = castHere(s, page)
  if #cast > 0 then return macroPage(s, page, cast) end
  local base = (page.page - 1) * 12
  local cands, yielded = candidates(s, page, {})
  local spill = {}
  for _, role in ipairs(Layout.MAIN) do
    for _, item in ipairs(onKeys(s, base, Layout.KEYS[role], cands[role] or {})) do spill[#spill + 1] = item end
  end
  for _, item in ipairs(yielded) do spill[#spill + 1] = item end
  -- A form or stance page keeps keys 1 to 5 for their role: what is left takes a free key of 6 to 10, else the
  -- bottom-right bar.
  local form = page.spells ~= nil
  for _, item in ipairs(onKeys(s, base, form and SPARE_KEYS or ALL_KEYS, spillOff(s, spill))) do
    if form then
      toShared(s, item)
    else
      s.notPlaced[#s.notPlaced + 1] = { name = item.name, why = "no free key on the " .. page.label }
    end
  end
end

-- The zone members of a role, known spells in rank order (a spell a macro casts gets its own button too).
local function members(s, role, list)
  for _, item in ipairs(s.index.order) do
    if item.role == role and s.known[item.name] then
      list[#list + 1] = spellAction(s, item)
    end
  end
  return list
end

-- The items of a role in the bags or on a bar, in their list order.
local function items(s, role, potion)
  local have = {}
  for _, b in ipairs(s.input.bags or {}) do have[b.id] = b.name end
  for slot = 1, 120 do
    local a = s.input.actions[slot]
    if a and a.kind == "item" and a.id and not have[a.id] then have[a.id] = a.name end
  end
  local list = {}
  for id, name in pairs(have) do
    local item = s.index.items[id]
    if item and item.role == role and (potion == nil or item.potion == potion) then
      list[#list + 1] = { kind = "item", id = id, name = name, rank = item.rank }
    end
  end
  table.sort(list, function(a, b) return a.rank < b.rank end)
  return list
end

-- Fills a zone: what already sits in it keeps its slot, then `up` from the first free slot and `down` from the
-- last. Returns what found no slot.
local function fill(s, first, last, up, down)
  local over = {}
  local all = {}
  for _, a in ipairs(down) do all[#all + 1] = a end
  for _, a in ipairs(up) do all[#all + 1] = a end
  local done = {}
  for _, a in ipairs(all) do
    for slot = first, last do
      if not done[a] and not s.taken[slot] and holds(s, slot, a) then
        place(s, slot, a)
        done[a] = true
      end
    end
  end
  local function put(a, from, to, step)
    if done[a] then return end
    for slot = from, to, step do
      if not s.taken[slot] then
        place(s, slot, a)
        done[a] = true
        return
      end
    end
    over[#over + 1] = a
  end
  for _, a in ipairs(down) do put(a, last, first, -1) end
  for _, a in ipairs(up) do put(a, first, last, 1) end
  return over
end

local function zones(s)
  local z = s.input.roles.zones or {}
  local overflow = {}
  local function more(list) for _, a in ipairs(list) do overflow[#overflow + 1] = a end end
  local macros = {}
  local names = z.utility and z.utility.macros or {}
  for i = #names, 1, -1 do
    if s.input.macros[names[i]] then macros[#macros + 1] = { kind = "macro", name = names[i], role = "utility" } end
  end
  local utility = members(s, "utility", {})
  for _, item in ipairs(s.extra.utility) do utility[#utility + 1] = spellAction(s, item) end
  more(fill(s, 61, 72, utility, macros))
  local travel = items(s, "travel")
  members(s, "travel", travel)
  more(fill(s, 25, 36, travel, {}))
  local down = items(s, "consumable", true)
  for _, a in ipairs(items(s, "consumable", false)) do down[#down + 1] = a end
  more(fill(s, 37, 48, members(s, "profession", {}), down))
  local shared = members(s, "shared", {})
  for _, item in ipairs(s.extra.shared) do shared[#shared + 1] = spellAction(s, item) end
  more(shared)
  for _, a in ipairs(fill(s, 49, 60, overflow, {})) do
    s.notPlaced[#s.notPlaced + 1] = { name = a.name, why = "no free slot" }
  end
end

--- The label of a slot: a laid-out page's own ("Cat Form bar 3", "Battle Stance bar 1"), else CombatSetup's.
function Layout.Label(s, slot)
  local p = s and s.laid and type(s.laid[slot]) == "table" and s.laid[slot]
  if p then return p.label .. " " .. ((slot - 1) % 12 + 1) end
  local cs = ns.Facade.CombatSetup
  return cs and cs.SlotLabel(slot) or ("Slot " .. slot)
end

local function same(a, b)
  if a == nil or b == nil then return a == b end
  if identity(a) ~= identity(b) then return false end
  return a.kind ~= "spell" or a.id == nil or b.id == nil or a.id == b.id
end

-- Each existing TAUR macro with the spells it casts and where each one's own button is (nil: none).
local function castList(s)
  local names = {}
  for name in pairs(s.input.casts or {}) do
    if s.input.macros[name] then names[#names + 1] = name end
  end
  table.sort(names)
  local list = {}
  for _, name in ipairs(names) do
    local spells = {}
    for n in pairs(s.input.casts[name]) do
      local item = lookup(s.index, n)
      if s.known[n] and not (item and item.role == "skip") then spells[#spells + 1] = { name = n, slots = s.placedAll[n] or {} } end
    end
    table.sort(spells, function(a, b) return a.name < b.name end)
    if #spells > 0 then list[#list + 1] = { macro = name, key = s.input.bound and s.input.bound[name], spells = spells } end
  end
  return list
end

-- The changes and the new spells against input.seen.
local function report(s)
  local slots = {}
  for slot = 1, 120 do if s.laid[slot] then slots[#slots + 1] = slot end end
  local changes, keeps = {}, 0
  for _, slot in ipairs(slots) do
    local from, to = current(s, slot), s.out[slot]
    if same(from, to) then
      if from then keeps = keeps + 1 end
    else
      changes[#changes + 1] = { slot = slot, from = from, to = to }
    end
  end
  local onKey = {}
  for name, c in pairs(s.keyCover) do
    if s.known[name] then onKey[#onKey + 1] = { name = name, by = c.by, key = c.key } end
  end
  table.sort(onKey, function(a, b) return a.name < b.name end)
  local new = {}
  if s.input.seen then
    for _, k in ipairs(s.input.known or {}) do
      local name, id = nameOf(k), type(k) == "table" and k.id or nil
      local was = s.input.seen[name]
      if was == nil or (id and was ~= true and was ~= id) then new[#new + 1] = { name = name, rank = was ~= nil } end
    end
  end
  return { slots = slots, proposed = s.out, current = s.input.actions, changes = changes, keeps = keeps,
    notPlaced = s.notPlaced, left = s.left, placedAt = s.placedAt, onKey = onKey, new = new, casts = castList(s),
    pages = s.pages, state = s }
end

--- The proposal: { slots (laid out), proposed (slot -> action), current, changes ({ slot, from, to }), keeps,
--- notPlaced ({ name, why }), left ({ slot, name, untouched }), placedAt (name -> its first slot), onKey ({ name, by,
--- key }: a spell a key-bound macro casts), casts ({ macro, key, spells = { { name, slots } } }), new ({ name, rank }:
--- known since input.seen), pages }.
--- input: roles, class, spec (talent tab name), actions (slot -> { kind, id, name }), known ({ name | { name, id } }),
--- knownId(id), bags ({ id, name }), macros (name -> true), plan (the plan's macros), casts and castOrder (Casts), bound
--- (macro name -> key label), seen (name -> id | true, the spellbook at the last preview).
function Layout.Propose(input)
  local s = newState(input)
  pin(s)
  fixedMacros(s)
  coverage(s)
  for _, page in ipairs(s.pages) do mainPage(s, page) end
  zones(s)
  return report(s)
end

--- Every proposed action of the laid-out slots, "slot=kind:name" (with ":id" for a spell or item that has one).
function Layout.SlotMap(result)
  local parts = {}
  for _, slot in ipairs(result.slots) do
    local a = result.proposed[slot]
    if a then parts[#parts + 1] = slot .. "=" .. a.kind .. ":" .. tostring(a.name) .. (a.id and (":" .. a.id) or "") end
  end
  return table.concat(parts, ",")
end

-- The bars in preview order: each laid-out page, then the side bars.
local function bars(result)
  local list = {}
  for _, p in ipairs(result.pages) do list[#list + 1] = { first = (p.page - 1) * 12 + 1, name = p.label } end
  for _, b in ipairs(Layout.SIDE) do list[#list + 1] = b end
  return list
end

--- The preview: the spec, what is new, then per bar and slot current -> proposed ("keeps" when equal), and what
--- was not placed, what a macro casts, and what is left where it is. rankOf(id), when given, names a spell's rank.
function Layout.PreviewText(result, specLabel, rankOf)
  local s = result.state
  local lines = { "Proposed bar layout for " .. tostring(specLabel) .. ". A preview: nothing on your bars changes." }
  if #result.new > 0 then
    local names = {}
    for i, n in ipairs(result.new) do names[i] = n.name .. (n.rank and " (new rank)" or "") end
    lines[#lines + 1] = "New since last layout: " .. table.concat(names, ", ")
  end
  local function text(a)
    if not a then return "empty" end
    local rank = a.kind == "spell" and a.id and rankOf and rankOf(a.id)
    return tostring(a.name) .. (rank and rank ~= "" and (" (" .. rank .. ")") or "")
  end
  for _, bar in ipairs(bars(result)) do
    local rows = {}
    for slot = bar.first, bar.first + 11 do
      local from, to = result.current[slot], result.proposed[slot]
      if s.laid[slot] and (from or to) then
        local label = "  " .. Layout.Label(s, slot) .. ": "
        if same(from, to) then
          rows[#rows + 1] = label .. text(from) .. " (keeps)"
        elseif from and to and identity(from) == identity(to) then
          rows[#rows + 1] = label .. text(from) .. " -> " .. text(to) .. " (highest rank)"
        else
          local note = ""
          if from and to == nil and result.placedAt[from.name] then note = " (" .. from.name .. " moves to " .. Layout.Label(s, result.placedAt[from.name]) .. ")" end
          rows[#rows + 1] = label .. text(from) .. " -> " .. text(to) .. note
        end
      end
    end
    if #rows > 0 then
      lines[#lines + 1] = bar.name .. ":"
      for _, r in ipairs(rows) do lines[#lines + 1] = r end
    end
  end
  for _, c in ipairs(result.casts) do
    local parts = {}
    for i, sp in ipairs(c.spells) do
      local where = {}
      for j, slot in ipairs(sp.slots) do where[j] = Layout.Label(s, slot) end
      parts[i] = sp.name .. " (" .. (#where > 0 and table.concat(where, ", ") or "no button") .. ")"
    end
    lines[#lines + 1] = c.macro .. (c.key and (" (" .. c.key .. ")") or "") .. " casts: " .. table.concat(parts, ", ")
  end
  for _, k in ipairs(result.onKey) do
    lines[#lines + 1] = string.format("%s: also on %s inside %s.", k.name, k.key, k.by)
  end
  for _, n in ipairs(result.notPlaced) do lines[#lines + 1] = "Not placed: " .. n.name .. " (" .. n.why .. ")" end
  local left = {}
  for _, l in ipairs(result.left) do
    left[#left + 1] = Layout.Label(s, l.slot) .. " " .. tostring(l.name) .. (l.untouched and " (bar not laid out)" or "")
  end
  if #left > 0 then lines[#lines + 1] = "Left where it is: " .. table.concat(left, ", ") end
  return table.concat(lines, "\n")
end

ns.Facade:Register("BarLayout", Layout)
ns.Boot:Step("Features\\BarLayout\\Service.lua")
