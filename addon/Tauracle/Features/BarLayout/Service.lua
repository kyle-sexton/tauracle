-- Bar layout slice, the pure part: from the bars, the spellbook and the plan's macros, where each role spell belongs
-- (data/research/bar-roles.json, through Generated/Plan.lua barRoles). It only proposes: Features/BarLayout/Preview.lua
-- shows the proposal and writes nothing to the bars.
--
-- It places and moves role spells only. On the main bar and each form or stance page, keys 1 to 5 hold their role
-- (KEYS; a plan macro on its key holds it, a shared spell such as Attack only on a page with no spell of its own of that
-- role), and on a form or stance page whose TAUR macros cast spells, keys 6 to 10 hold the spells those macros cast.
-- Every other action stays where it is. One leaves its slot only when a role spell needs that exact slot: it moves to
-- the nearest empty slot of the same bar, and the preview says so; with none, the role spell is not placed. No action
-- leaves its bar: a role spell wanted on another page is placed there by id, its button here kept. An entry's
-- specPages (spec tab -> page keys) replace its pages for that spec only (Protection's Charge on the Defensive Stance
-- page). A known
-- role spell of a key a plan macro holds, which no macro of the page casts and no button the page shows has, is not
-- placed either, and the preview names it. Pages not laid out (13-24, a form the character lacks) are untouched.
local _, ns = ...

local Layout = {}

Layout.KEYS = { attack = 1, finisher = 2, opener = 3, area = 4, control = 5 }
Layout.MAIN = { "attack", "finisher", "opener", "area", "control" }
Layout.ROLES = { "attack", "finisher", "opener", "area", "control", "situational", "cooldown", "buff", "utility", "travel",
  "profession", "shared", "skip" }
local IS_MAIN = {}
for _, r in ipairs(Layout.MAIN) do IS_MAIN[r] = true end
local ATTACK = 6603
local CAST_KEYS = { 6, 7, 8, 9, 10 }
-- The side bars by the label the player sees (CombatSetup.PAGE_NAMES) in the order the preview lists them.
Layout.SIDE = { { first = 61, name = "Bar 2 (bottom left)" }, { first = 49, name = "Bar 3 (bottom right)" },
  { first = 25, name = "Bar 4 (right)" }, { first = 37, name = "Bar 5 (right 2)" } }
local BUTTONS_PER_BAR = 12
local SIDE_FIRST_SLOT, SIDE_LAST_SLOT = 25, 72

local function isSideSlot(slot) return slot >= SIDE_FIRST_SLOT and slot <= SIDE_LAST_SLOT end

local function nameOf(e) return type(e) == "string" and e or e.name end

local function classOf(roles, class)
  return roles.classes and roles.classes[class] or { pages = { { key = "none", page = 1, label = "Main bar" } },
    defaultPages = { "none" }, roles = {} }
end

-- The pages an entry belongs on for a spec tab: its specPages for that tab, else its pages, else the default.
local function pagesOf(e, spec, default)
  if type(e) ~= "table" then return default end
  return (e.specPages and spec and e.specPages[spec]) or e.pages or default
end

function Layout.Index(roles, class, spec, mode)
  local cls = classOf(roles, class)
  local index = { byName = {}, order = {}, prefixes = {}, class = cls }
  local function add(role, e, default, shared)
    local name = nameOf(e)
    if index.byName[name] then return end
    local over = type(e) == "table" and ((e.modes and mode and e.modes[mode]) or (e.spec and spec and e.spec[spec]))
    local item = { name = name, role = over or role, pages = pagesOf(e, spec, default), rank = #index.order + 1,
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
--- Also, by macro name, the same spells in the order the body casts them (Attack aside), each once; and every known
--- spell the body names, of a choice each one (Rip beside Ferocious Bite), in body order, each once.
--- env: known(id), spellName(id).
function Layout.Casts(macros, env)
  local out, order, named = {}, {}, {}
  for _, m in ipairs(macros or {}) do
    local set, list, all = out[m.name] or {}, order[m.name] or {}, named[m.name] or {}
    out[m.name], order[m.name], named[m.name] = set, list, all
    local seen = {}
    for _, name in ipairs(all) do seen[name] = true end
    local function add(id)
      local name = id and env.spellName(id)
      if name and not set[name] then set[name], list[#list + 1] = true, name end
    end
    local function name(id)
      local n = env.known(id) and env.spellName(id)
      if n and not seen[n] then seen[n], all[#all + 1] = true, n end
    end
    for optional, inner in string.gmatch(m.body or "", "{(%??)([%w:|]+)}") do
      local forms = string.match(inner, "^form:([%d|]+)$")
      if forms then
        for id in string.gmatch(forms, "%d+") do
          if env.known(tonumber(id)) or not string.find(forms, "|", 1, true) then add(tonumber(id)) end
          name(tonumber(id))
        end
      elseif not string.find(inner, ":", 1, true) and string.find(inner, "%d") then
        local ids = {}
        for id in string.gmatch(inner, "%d+") do ids[#ids + 1] = tonumber(id) end
        local pick
        for _, id in ipairs(ids) do
          if env.known(id) then pick = id break end
        end
        if not pick and #ids == 1 and optional == "" then pick = ids[1] end
        add(pick)
        for _, id in ipairs(ids) do name(id) end
      end
    end
    if string.find(m.body or "", "/startattack", 1, true) then set[env.spellName(ATTACK) or "Attack"] = true end
  end
  return out, order, named
end

-- An action's identity: a spell or macro by name, an item or mount by id (by name without one).
local function identity(a)
  if not a then return nil end
  if (a.kind == "item" or a.kind == "summonmount") and a.id then return a.kind .. ":" .. tostring(a.id) end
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

-- The pages a plan macro with a key takes: the laid-out pages its page list names; without one (TAUR_Buff,
-- TAUR_EatDrink) every page laid out.
local function macroPages(pages, m, knownId, dropped)
  if not m.pages then return pages end
  local wanted, targets = {}, {}
  for _, key in ipairs(m.pages) do wanted[key] = true end
  for _, p in ipairs(pages) do
    local branch = p.spells == nil or not dropped
    for _, id in ipairs(dropped and p.spells or {}) do
      if knownId(id) and not dropped[id] then branch = true end
    end
    if wanted[p.key] and branch then targets[#targets + 1] = p end
  end
  return targets
end

--- The slots each plan macro with a key takes in the layout (name -> { slot }), the ones combat setup keeps it on.
--- knownId(id) tells the forms and stances the character has.
function Layout.MacroSlots(roles, class, plan, knownId, dropped)
  local cls, out = classOf(roles, class), {}
  local pages = laidOut(cls, knownId)
  for _, m in ipairs(plan or {}) do
    if type(m.bar) == "number" then
      out[m.name] = {}
      for _, p in ipairs(macroPages(pages, m, knownId, dropped and dropped[m.name])) do table.insert(out[m.name], (p.page - 1) * BUTTONS_PER_BAR + m.bar) end
    end
  end
  return out
end

--- The label of a slot: a laid-out page's own ("Cat Form bar 3", "Battle Stance bar 1"), else CombatSetup's with the
--- class's pages.
function Layout.Label(s, slot)
  local p = s and s.laid and type(s.laid[slot]) == "table" and s.laid[slot]
  if p then return p.label .. " " .. ((slot - 1) % BUTTONS_PER_BAR + 1) end
  local cs = ns.Facade.CombatSetup
  return cs and cs.SlotLabel(slot, s and s.index and s.index.class.pages) or ("Slot " .. slot)
end

local function newState(input)
  local index = Layout.Index(input.roles, input.class, input.spec, input.mode)
  local s = { input = input, index = index, out = {}, want = {}, wantOrder = {}, notPlaced = {}, left = {}, moved = {},
    keyCover = {}, knownId = {}, known = {}, laid = {}, bagById = {}, covered = {}, added = {} }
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
    for i = 1, BUTTONS_PER_BAR do s.laid[(p.page - 1) * BUTTONS_PER_BAR + i] = p end
  end
  for slot = SIDE_FIRST_SLOT, SIDE_LAST_SLOT do s.laid[slot] = s.laid[slot] or true end
  for slot = 1, 120 do
    local a = input.actions[slot]
    if s.laid[slot] then
      local top = a and a.kind == "spell" and a.id and s.knownId[a.name]
      s.out[slot] = (top and top ~= a.id) and { kind = "spell", name = a.name, id = top } or a
    elseif a then
      s.left[#s.left + 1] = { slot = slot, name = a.name, untouched = true }
    end
  end
  return s
end

local function spellAction(s, item, role)
  return { kind = "spell", name = item.name, id = s.knownId[item.name], role = role or item.role }
end

-- The role entry of a spell action whose role holds a key, else nil.
local function keyRole(s, a)
  if not (a and a.kind == "spell") then return nil end
  local item = lookup(s.index, a.name)
  return item and IS_MAIN[item.role] and item or nil
end

local function want(s, slot, action)
  s.want[slot] = action
  s.wantOrder[#s.wantOrder + 1] = slot
end

-- The plan macros with a key of 1 to 5 that exist in the game and take this page (name -> key).
local function keyMacros(s, page)
  local out = {}
  for _, m in ipairs(s.input.plan or {}) do
    if type(m.bar) == "number" and m.bar <= 5 and s.input.macros[m.name] then
      local dropped = s.input.dropped and s.input.dropped[m.name]
      for _, p in ipairs(macroPages(s.pages, m, s.input.knownId or function() return false end, dropped)) do
        if p == page then out[m.bar] = m.name end
      end
    end
  end
  return out
end

-- The role spells the TAUR macros of a form or stance page cast that belong on that page, each once, in key order of
-- the macros and the order their bodies cast them (input.castOrder); after each macro's, the other spells of its
-- choices (input.castNames: Rip once Ferocious Bite is learned) that have a button on the page, so none keeps a key
-- of 1 to 5 there.
local function castHere(s, page, macros)
  local list, seen = {}, {}
  if not page.spells then return list end
  local base, names, onPage = (page.page - 1) * BUTTONS_PER_BAR, {}, {}
  for k = 1, BUTTONS_PER_BAR do
    local a = s.input.actions[base + k]
    names[k] = macros[k] or (a and a.kind == "macro" and a.name)
    if a and a.kind == "spell" then onPage[a.name] = true end
  end
  local function add(name)
    local item = lookup(s.index, name)
    if item and not seen[item] and IS_MAIN[item.role] and s.known[name] and eligible(item, page) then
      seen[item], list[#list + 1] = true, item
    end
  end
  for k = 1, BUTTONS_PER_BAR do
    local cast = names[k] and (s.input.casts or {})[names[k]] or {}
    for _, name in ipairs(names[k] and (s.input.castOrder or {})[names[k]] or {}) do
      if cast[name] then add(name) end
    end
    for _, name in ipairs(names[k] and (s.input.castNames or {})[names[k]] or {}) do
      if onPage[name] then add(name) end
    end
  end
  return list
end

local function holds(s, slot, a)
  local c = s.input.actions[slot]
  return c ~= nil and identity(c) == identity(a)
end

-- The known spells of a key's role for this page, in rank order, but those in `skip`; a shared one (Attack) only when
-- the page has none of its own.
local function candidates(s, page, role, skip)
  local own, shared = {}, {}
  for _, item in ipairs(s.index.order) do
    if item.role == role and not skip[item] and s.known[item.name] and eligible(item, page) then
      table.insert(item.shared and shared or own, item)
    end
  end
  return #own > 0 and own or shared
end

-- Whether a spell has a button the page shows: on one of its 12 slots or on a side bar, which every form shows.
local function shownOn(s, base, name)
  for slot = 1, 120 do
    local a = s.input.actions[slot]
    if a and a.kind == "spell" and a.name == name and ((slot > base and slot <= base + BUTTONS_PER_BAR) or isSideSlot(slot)) then
      return true
    end
  end
  return false
end

-- The known role spells of the key a plan macro holds that no macro of the page casts and no button of the page shows:
-- left off the bars, so the preview names each and the spell the macro casts in its place.
local function unplacedBehind(s, at, role, macro)
  local base, k = at.base, Layout.KEYS[role]
  local instead = {}
  for _, name in ipairs((s.input.castOrder or {})[macro] or {}) do
    local item = lookup(s.index, name)
    if item and item.role == role then instead[#instead + 1] = name end
  end
  local why = "the " .. role .. " key, " .. Layout.Label(s, base + k) .. ", holds " .. macro
    .. (#instead > 0 and (", which casts " .. table.concat(instead, ", ")) or "")
  for _, item in ipairs(candidates(s, at.page, role, {})) do
    if not at.skip[item] and not at.castByKeys[item.name] and not shownOn(s, base, item.name) then
      s.notPlaced[#s.notPlaced + 1] = { name = item.name, why = why }
    end
  end
end

-- What each page wants: its plan macros and role spells on keys 1 to 5, the spells its macros cast on keys 6 to 10
-- (one already on one of those keys keeps it, the rest the first empty key, else the first key).
local function wants(s)
  for _, page in ipairs(s.pages) do
    local base = (page.page - 1) * BUTTONS_PER_BAR
    local macros = keyMacros(s, page)
    local cast = castHere(s, page, macros)
    local skip, avoid, castByKeys = {}, {}, {}
    for _, item in ipairs(cast) do skip[item], avoid[item] = true, true end
    for _, name in pairs(macros) do
      for n in pairs((s.input.casts or {})[name] or {}) do castByKeys[n] = true end
      for _, n in ipairs((s.input.castNames or {})[name] or {}) do
        local item = lookup(s.index, n)
        if item then avoid[item] = true end
      end
    end
    local at = { page = page, base = base, skip = skip, castByKeys = castByKeys }
    for _, role in ipairs(Layout.MAIN) do
      local k = Layout.KEYS[role]
      if macros[k] then
        want(s, base + k, { kind = "macro", name = macros[k] })
        unplacedBehind(s, at, role, macros[k])
      else
        local list = candidates(s, page, role, avoid)
        local pick = list[1]
        for _, item in ipairs(list) do
          if holds(s, base + k, spellAction(s, item)) then pick = item break end
        end
        if pick then want(s, base + k, spellAction(s, pick)) end
      end
    end
    local free, rest = {}, {}
    for _, k in ipairs(CAST_KEYS) do free[k] = true end
    for _, item in ipairs(cast) do
      local at
      for _, k in ipairs(CAST_KEYS) do
        if free[k] and holds(s, base + k, spellAction(s, item)) then at = k break end
      end
      if at then
        free[at] = false
        want(s, base + at, spellAction(s, item))
      else
        rest[#rest + 1] = item
      end
    end
    for _, item in ipairs(rest) do
      local at
      for _, k in ipairs(CAST_KEYS) do
        if free[k] and s.input.actions[base + k] == nil then at = k break end
      end
      for _, k in ipairs(CAST_KEYS) do
        if not at and free[k] then at = k end
      end
      if at then
        free[at] = false
        want(s, base + at, spellAction(s, item))
      else
        s.notPlaced[#s.notPlaced + 1] = { name = item.name, why = "keys 6 to 10 of the " .. page.label .. " are full" }
      end
    end
  end
end

-- The nearest empty slot of the bar holding `slot` that no role spell wants, keys 1 to 5 of a laid-out page aside,
-- nor a slot a moving role spell left before it found its new one; nil when there is none.
local function nearestEmpty(s, slot, pending)
  local base, key = math.floor((slot - 1) / BUTTONS_PER_BAR) * BUTTONS_PER_BAR, (slot - 1) % BUTTONS_PER_BAR + 1
  local best, bestDist
  for k = 1, BUTTONS_PER_BAR do
    local at = base + k
    local roleKey = k <= 5 and type(s.laid[at]) == "table"
    if s.laid[at] and s.out[at] == nil and not s.want[at] and not roleKey and not pending[at] then
      local d = math.abs(k - key)
      if not bestDist or d < bestDist then best, bestDist = at, d end
    end
  end
  return best
end

local function onBar(s, base, name)
  for slot = base + 1, base + BUTTONS_PER_BAR do
    local a = s.input.actions[slot]
    if a and a.kind == "spell" and a.name == name then return true end
  end
  return false
end

-- One try at the wants of the bar from base + 1 to base + BUTTONS_PER_BAR (`slots`, in want order), the role spells in `stay` keeping
-- their slots: a role spell wanted elsewhere on the bar leaves its slot, then each want takes its slot, what holds it
-- moving to the nearest empty slot of the bar; a role spell none of whose wants found room goes back. Returns the
-- "not placed" lines, and a role spell that left its slot when its slot is taken and the bar shows it nowhere.
local function tryBar(s, base, slots, stay)
  local wantedAt, notPlaced = {}, {}
  for _, slot in ipairs(slots) do
    local id = identity(s.want[slot])
    wantedAt[id] = wantedAt[id] or {}
    wantedAt[id][slot] = true
  end
  local vacated, placed = {}, {}
  for slot = base + 1, base + BUTTONS_PER_BAR do
    local a = s.out[slot]
    local id = identity(a)
    if keyRole(s, a) and not stay[id] and wantedAt[id] and not wantedAt[id][slot] then
      vacated[slot], s.out[slot] = a, nil
    end
  end
  local function pending()
    local list = {}
    for slot, a in pairs(vacated) do if not placed[identity(a)] then list[slot] = true end end
    return list
  end
  -- First the wants whose slot is empty or holds them, so the slots their spells leave are free for what moves.
  local later = {}
  for _, slot in ipairs(slots) do
    local w, occ = s.want[slot], s.out[slot]
    local id = identity(w)
    if occ and identity(occ) == id then
      if w.kind == "spell" then s.out[slot] = w end
      placed[id] = true
    elseif stay[id] then
      s.want[slot] = nil
    elseif occ == nil then
      s.out[slot], placed[id] = w, true
    else
      later[#later + 1] = slot
    end
  end
  for _, slot in ipairs(later) do
    local w, occ = s.want[slot], s.out[slot]
    local to = nearestEmpty(s, slot, pending())
    if to then
      s.out[to], s.moved[slot], s.out[slot] = occ, to, w
      placed[identity(w)] = true
    else
      s.want[slot] = nil
      if not onBar(s, base, w.name) then
        notPlaced[#notPlaced + 1] = { name = w.name, why = Layout.Label(s, slot) .. " holds " .. tostring(occ.name)
          .. " and its bar has no empty slot to move it to" }
      end
    end
  end
  for slot = base + 1, base + BUTTONS_PER_BAR do
    local a = vacated[slot]
    local id = identity(a)
    if a and not placed[id] then
      if s.out[slot] ~= nil then return notPlaced, a end
      s.out[slot] = a
    elseif a then
      for to in pairs(wantedAt[id]) do
        local d = identity(s.out[to]) == id and math.abs(to - slot)
        if d and (not s.moved[slot] or d < math.abs(s.moved[slot] - slot)) then s.moved[slot] = to end
      end
    end
  end
  return notPlaced
end

-- The proposal from the wants, bar by bar (tryBar). No action leaves the bar it is on, since a page shows its buttons
-- in its form only: a role spell that would lose its slot with no other on its bar keeps it instead, and its wants on
-- that bar are dropped, the try that found it named in the preview.
local function placeAll(s)
  local byBar = {}
  for _, slot in ipairs(s.wantOrder) do
    local b = math.floor((slot - 1) / BUTTONS_PER_BAR)
    byBar[b] = byBar[b] or {}
    table.insert(byBar[b], slot)
  end
  for b = 0, 9 do
    local slots, base = byBar[b], b * BUTTONS_PER_BAR
    if slots then
      local saved = { out = {}, want = {}, moved = {} }
      for slot = base + 1, base + BUTTONS_PER_BAR do
        saved.out[slot], saved.want[slot], saved.moved[slot] = s.out[slot], s.want[slot], s.moved[slot]
      end
      local stay, said = {}, {}
      while true do
        local notPlaced, lost = tryBar(s, base, slots, stay)
        if not lost then
          for _, n in ipairs(said) do s.notPlaced[#s.notPlaced + 1] = n end
          for _, n in ipairs(notPlaced) do s.notPlaced[#s.notPlaced + 1] = n end
          break
        end
        stay[identity(lost)] = true
        for _, n in ipairs(notPlaced) do
          if n.name == lost.name then said[#said + 1] = n end
        end
        for slot = base + 1, base + BUTTONS_PER_BAR do
          s.out[slot], s.want[slot], s.moved[slot] = saved.out[slot], saved.want[slot], saved.moved[slot]
        end
      end
    end
  end
end

local NOT_NEW = { profession = true, shared = true, skip = true }
local NEW_KEYS = { 6, 7, 8, 9, 10, 11, 12 }

local function shownAfter(s, base, name)
  for _, n in ipairs(s.input.stance or {}) do if n == name then return true end end
  for slot = 1, 120 do
    local a = s.out[slot]
    if a and a.kind == "spell" and a.name == name and ((slot > base and slot <= base + BUTTONS_PER_BAR) or isSideSlot(slot)) then
      return true
    end
  end
  return false
end

local function placeNew(s)
  local placed = s.input.placed or {}
  for _, k in ipairs(s.input.known or {}) do
    local name = nameOf(k)
    local item = not placed[name] and lookup(s.index, name)
    if item and not IS_MAIN[item.role] and not NOT_NEW[item.role] and not item.shared then
      for _, page in ipairs(s.pages) do
        local base = (page.page - 1) * BUTTONS_PER_BAR
        if eligible(item, page) and not shownAfter(s, base, name) then
          local at
          for _, key in ipairs(NEW_KEYS) do
            if not at and s.out[base + key] == nil and not s.want[base + key] then at = base + key end
          end
          if at then
            s.out[at] = spellAction(s, item)
          else
            s.notPlaced[#s.notPlaced + 1] = { name = name, why = "no free key 6-12 on the " .. page.label }
          end
        end
      end
    end
  end
end

local function listOf(roles, path)
  local key, sub = string.match(path, "^(%w+)%.?(%w*)$")
  local g = key and roles.items and roles.items[key]
  return g and g[sub ~= "" and sub or "ids"] or {}
end

local function member(s, g, a)
  if not a then return false end
  if g.mount then return a.kind == "summonmount" end
  if a.kind ~= "item" then return false end
  if g.list then
    for _, id in ipairs(listOf(s.input.roles, g.list)) do if id == a.id then return true end end
    return false
  end
  local bag = s.bagById[a.id]
  local spell = a.spell or (bag and bag.spell)
  for _, name in ipairs(g.useSpells or {}) do if name == spell then return true end end
  return false
end

local function usable(s, b) return s.input.level == nil or (b.minLevel or 0) <= s.input.level end

local function picks(s, g)
  local out = {}
  if g.mount then
    for _, m in ipairs(s.input.mounts or {}) do
      if m.usable ~= false and (m.faction == nil or m.faction == s.input.faction) then
        return { { kind = "summonmount", id = m.id, name = m.name } }
      end
    end
  elseif g.list then
    for _, id in ipairs(listOf(s.input.roles, g.list)) do
      local b = s.bagById[id]
      if b and usable(s, b) then
        out[#out + 1] = { kind = "item", id = id, name = b.name }
        if not g.each then break end
      end
    end
  else
    local best
    for _, b in ipairs(s.input.bags or {}) do
      if usable(s, b) and member(s, g, { kind = "item", id = b.id, spell = b.spell })
        and (not best or (b.minLevel or 0) > (best.minLevel or 0)) then best = b end
    end
    if best then out[1] = { kind = "item", id = best.id, name = best.name } end
  end
  return out
end

local function after(s, slot)
  if s.laid[slot] then return s.out[slot] end
  return s.input.actions[slot]
end

local function emptySide(s, g)
  local bars = s.input.roles.sideItems.bars or {}
  for _, key in ipairs(g.bars or {}) do
    local b = bars[key]
    if b then
      local from, to, step = b.first, b.last, 1
      if b.fromEnd then from, to, step = b.last, b.first, -1 end
      for slot = from, to, step do
        if isSideSlot(slot) and s.input.actions[slot] == nil and s.out[slot] == nil then return slot end
      end
    end
  end
end

local function barNames(s, g)
  local bars, names = s.input.roles.sideItems.bars or {}, {}
  for _, key in ipairs(g.bars or {}) do
    for _, side in ipairs(Layout.SIDE) do
      if bars[key] and side.first == bars[key].first then names[#names + 1] = side.name end
    end
  end
  return table.concat(names, " or ")
end

local function fillItems(s)
  local side = s.input.fillItems and s.input.roles.sideItems
  if not side then return end
  for _, b in ipairs(s.input.bags or {}) do s.bagById[b.id] = b end
  for _, g in ipairs(side.groups or {}) do
    local present, covered = false, g.coveredBy and s.input.macros[g.coveredBy]
    if not g.each then
      for slot = 1, 120 do if member(s, g, after(s, slot)) then present = true end end
    end
    for _, a in ipairs(present and {} or picks(s, g)) do
      local here = false
      for slot = 1, 120 do if identity(after(s, slot)) == identity(a) then here = true end end
      if not here and covered then
        s.covered[#s.covered + 1] = { name = a.name, by = g.coveredBy }
      elseif not here then
        local slot = emptySide(s, g)
        if slot then
          s.out[slot], s.added[slot] = a, true
        else
          s.notPlaced[#s.notPlaced + 1] = { name = a.name, why = "no empty slot on " .. barNames(s, g) }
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

local function same(a, b)
  if a == nil or b == nil then return a == b end
  if identity(a) ~= identity(b) then return false end
  return a.kind ~= "spell" or a.id == nil or b.id == nil or a.id == b.id
end

-- Where each action is once the proposal is made (name -> { slot }), the pages not laid out included.
local function buttons(s)
  local at = {}
  for slot = 1, 120 do
    local a = s.laid[slot] and s.out[slot] or (not s.laid[slot] and s.input.actions[slot])
    if a then
      at[a.name] = at[a.name] or {}
      table.insert(at[a.name], slot)
    end
  end
  return at
end

-- Each existing TAUR macro with the spells it casts and where each one's own button is (none: an empty list).
local function castList(s, at)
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
      if s.known[n] and not (item and item.role == "skip") then spells[#spells + 1] = { name = n, slots = at[n] or {} } end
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
    local from, to = s.input.actions[slot], s.out[slot]
    if same(from, to) then
      if from then keeps = keeps + 1 end
    else
      changes[#changes + 1] = { slot = slot, from = from, to = to }
    end
  end
  local at = buttons(s)
  local placedAt = {}
  for name, list in pairs(at) do placedAt[name] = list[1] end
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
    notPlaced = s.notPlaced, left = s.left, placedAt = placedAt, moved = s.moved, onKey = onKey, new = new,
    casts = castList(s, at), pages = s.pages, covered = s.covered, state = s }
end

--- The proposal: { slots (laid out), proposed (slot -> action), current, changes ({ slot, from, to }), keeps,
--- notPlaced ({ name, why }), left ({ slot, name, untouched }: on a page not laid out), placedAt (name -> its first
--- slot), moved (slot -> the slot what held it moves to), onKey ({ name, by, key }: a spell a key-bound macro casts),
--- casts ({ macro, key, spells = { { name, slots } } }), new ({ name, rank }: known since input.seen), pages }.
--- input: roles, class, spec (talent tab name), mode (play profile, Index), actions (slot -> { kind, id, name }),
--- known ({ name | { name, id } }), knownId(id), macros (name -> true), plan (the plan's macros), casts, castOrder and
--- castNames (Casts), bound (macro name -> key label), seen (name -> id | true, the spellbook at the last preview).
function Layout.Propose(input)
  local s = newState(input)
  coverage(s)
  wants(s)
  placeAll(s)
  placeNew(s)
  fillItems(s)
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

function Layout.Profiles(roles, class)
  local list, labels = {}, {}
  for _, m in ipairs(roles and roles.modes and roles.modes.list or {}) do labels[m.key] = m.label end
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

-- The bars in preview order: each laid-out page, then the side bars.
local function bars(result)
  local list = {}
  for _, p in ipairs(result.pages) do list[#list + 1] = { first = (p.page - 1) * BUTTONS_PER_BAR + 1, name = p.label } end
  for _, b in ipairs(Layout.SIDE) do list[#list + 1] = b end
  return list
end

local ADDED = { item = " (item)", summonmount = " (mount)" }

--- The preview: the spec, what is new, then per bar and slot current -> proposed ("keeps" when equal, and where what
--- leaves a slot moves to), what was not placed, what a macro casts, and the pages left untouched. rankOf(id), when
--- given, names a spell's rank.
function Layout.PreviewText(result, specLabel, rankOf)
  local s = result.state
  local lines = { "Proposed bar layout for " .. tostring(specLabel) .. ". A preview: nothing on your bars changes." }
  if #result.new > 0 then
    local names = {}
    for i, n in ipairs(result.new) do names[i] = n.name .. (n.rank and " (new rank)" or "") end
    lines[#lines + 1] = "New since last layout: " .. table.concat(names, ", ")
  end
  local input = s.input
  local profiles = Layout.Profiles(input.roles, input.class)
  if #profiles > 0 then
    local label = "Auto (solo or group)"
    for _, p in ipairs(profiles) do if p.key == input.mode then label = p.label end end
    lines[#lines + 1] = "Play profile: " .. label .. ". Change it with the Profile button or in Settings, Combat."
  end
  local leave = Layout.LeaveFormLine(input.plan, input.macros, input.bound)
  if leave then lines[#lines + 1] = leave end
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
          local dest = result.moved[slot]
          local copy = dest and from and identity(result.current[dest]) == identity(from)
          local note = from and dest and (" (" .. from.name .. (copy and " stays on " or " moves to ") .. Layout.Label(s, dest)
            .. (copy and ", its other button)" or ")")) or ""
          local added = s.added[slot] and ADDED[to.kind] or ""
          rows[#rows + 1] = label .. text(from) .. " -> " .. text(to) .. added .. note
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
  local covered = {}
  for i, c in ipairs(result.covered or {}) do covered[i] = c.name .. " (" .. c.by .. ")" end
  if #covered > 0 then lines[#lines + 1] = "Left to the TAUR macro that uses it: " .. table.concat(covered, ", ") end
  local left = {}
  for _, l in ipairs(result.left) do left[#left + 1] = Layout.Label(s, l.slot) .. " " .. tostring(l.name) end
  if #left > 0 then lines[#lines + 1] = "Left where it is (bar not laid out): " .. table.concat(left, ", ") end
  return table.concat(lines, "\n")
end

-- Two slot actions are the same action: the same identity, and the same id when both have one.
local function exact(a, b)
  if a == nil or b == nil then return a == b end
  return identity(a) == identity(b) and (a.id == nil or b.id == nil or a.id == b.id)
end
Layout.Same = exact

--- The writes that turn each listed slot's `from` into its `to` (changes: { slot, from, to }, a proposal's changes),
--- touching no other slot, in order: { op = "move", from, to }, { op = "clear", slot }, { op = "place", slot, action }.
--- What one listed slot leaves and another wants moves there; a spell is cleared and placed again by id only to break
--- a swap or change its rank; a macro or item is cleared only when nothing else frees a slot, a mount only from a slot
--- that is to end empty; nothing else is ever cleared. Also the listed slots it cannot reach (`stuck`): those stay as
--- they are. idOf(name): a spell's id when the wanted action has none.
function Layout.Steps(changes, idOf)
  local bars, want, order, ops = {}, {}, {}, {}
  for i, c in ipairs(changes) do order[i], bars[c.slot], want[c.slot] = c.slot, c.from, c.to end
  local function done(slot) return exact(bars[slot], want[slot]) end
  local function source(slot)
    for _, d in ipairs(order) do
      if d ~= slot and not done(d) and exact(bars[d], want[slot]) then return d end
    end
  end
  local function placeable(a)
    if a.kind ~= "spell" then return a.kind == "macro" or a.kind == "item" or a.kind == "summonmount", a end
    if a.id ~= nil then return true, a end
    local id = idOf and idOf(a.name)
    return id ~= nil, { kind = a.kind, name = a.name, id = id, role = a.role }
  end
  local function fill()
    local any = false
    for _, slot in ipairs(order) do
      if not done(slot) and bars[slot] == nil and want[slot] then
        local from = source(slot)
        local ok, a = placeable(want[slot])
        if from then
          ops[#ops + 1] = { op = "move", from = from, to = slot }
          bars[slot], bars[from], any = bars[from], nil, true
        elseif ok then
          ops[#ops + 1] = { op = "place", slot = slot, action = a }
          bars[slot], any = a, true
        end
      end
    end
    return any
  end
  -- With no empty slot left to fill: clears one listed slot, a spell's first; a mount only from a slot to end empty.
  local function clearOne()
    for _, kinds in ipairs({ { spell = true }, { macro = true, item = true }, { summonmount = true } }) do
      for _, slot in ipairs(order) do
        if not done(slot) and bars[slot] and kinds[bars[slot].kind] and (not kinds.summonmount or want[slot] == nil) then
          ops[#ops + 1] = { op = "clear", slot = slot }
          bars[slot] = nil
          return true
        end
      end
    end
    return false
  end
  while fill() or clearOne() do end
  local stuck = {}
  for _, slot in ipairs(order) do if not done(slot) then stuck[#stuck + 1] = slot end end
  return ops, stuck
end

--- Undoing an apply from its record ({ slots, before, after }: slot -> action) and actionAt(slot) now: the changes
--- that put back each slot nobody changed since; the slots changed since (`changed`, left as they are); and the slots
--- left holding what the apply moved there from a slot changed since (`kept`), so Undo never takes it off the bars.
function Layout.UndoChanges(record, actionAt)
  local changes, changed, kept, since = {}, {}, {}, {}
  for _, slot in ipairs(record.slots) do
    if not exact(actionAt(slot), record.after[slot]) then
      since[slot] = true
      changed[#changed + 1] = slot
    end
  end
  for _, slot in ipairs(record.slots) do
    local now, before = actionAt(slot), record.before[slot]
    if not since[slot] and not exact(before, now) then
      local wanted, lost = false, false
      for _, x in ipairs(record.slots) do
        if x ~= slot and exact(record.before[x], now) then
          if since[x] then lost = true else wanted = true end
        end
      end
      if before == nil and lost and not wanted then
        kept[#kept + 1] = slot
      else
        changes[#changes + 1] = { slot = slot, from = now, to = before }
      end
    end
  end
  return changes, changed, kept
end

--- The proposal's changes as one string, slot by slot, so an apply can tell they are the ones the preview showed.
function Layout.ChangeKey(result)
  local parts = {}
  local function key(a) return a and (identity(a) .. ":" .. tostring(a.id)) or "-" end
  for i, c in ipairs(result.changes) do parts[i] = c.slot .. "=" .. key(c.from) .. ">" .. key(c.to) end
  return table.concat(parts, ",")
end

ns.Facade:Register("BarLayout", Layout)
ns.Boot:Step("Features\\BarLayout\\Service.lua")
