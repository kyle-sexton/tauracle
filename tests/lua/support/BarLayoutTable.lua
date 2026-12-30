local _, ns = ...
local Layout, TestBarLayout = ns.Facade.BarLayout, ns.TestBarLayout
local entryName, copyOf, specMacros = TestBarLayout.entryName, TestBarLayout.copyOf, TestBarLayout.specMacros
local spellEnv, applied, has = TestBarLayout.spellEnv, TestBarLayout.applied, TestBarLayout.has
local contains, shown, run, idOf = TestBarLayout.contains, TestBarLayout.shown, TestBarLayout.run, TestBarLayout.idOf
local check, record = TestBarLayout.check, TestBarLayout.record

local function allSpecs()
  local keys, specs = {}, {}
  for key in pairs(ns.TestGlobals) do
    if string.sub(key, 1, 8) == "__class_" then keys[#keys + 1] = key end
  end
  table.sort(keys)
  for i, key in ipairs(keys) do
    specs[i] = ns.TestGlobals[key]
  end
  return specs
end

local function profiles()
  local keys = {}
  for _, m in ipairs(__roles.modes.list) do
    if m.select == "profile" then keys[#keys + 1] = m.key end
  end
  return keys
end

local function specFor(class, name)
  for _, s in ipairs(allSpecs()) do
    if s.class == class and s.spec == name then return s end
  end
end

local function findMacro(list, name)
  for _, m in ipairs(list or {}) do
    if m.name == name then return m end
  end
end

local SPELL = {
  [768] = "Cat Form",
  [5221] = "Shred",
  [1082] = "Claw",
  [1328618] = "Ferocious Bite",
  [1079] = "Rip",
  [75] = "Auto Shot",
  [1130] = "Hunter's Mark",
  [982] = "Revive Pet",
  [136] = "Mend Pet",
  [5384] = "Feign Death",
  [8936] = "Regrowth",
  [774] = "Rejuvenation",
  [5185] = "Healing Touch",
  [17] = "Power Word: Shield",
  [2050] = "Lesser Heal",
  [2054] = "Heal",
  [19750] = "Flash of Light",
  [635] = "Holy Light",
  [8004] = "Lesser Healing Wave",
  [331] = "Healing Wave",
  [12294] = "Mortal Strike",
  [78] = "Heroic Strike",
  [100] = "Charge",
  [772] = "Rend",
  [1833] = "Cheap Shot",
  [8676] = "Ambush",
  [1752] = "Sinister Strike",
  [5487] = "Bear Form",
  [9634] = "Dire Bear Form",
  [779] = "Swipe",
  [1328617] = "Lacerate",
  [6807] = "Maul",
  [6785] = "Ravage",
  [407995] = "Primal Bite",
  [99] = "Demoralizing Roar",
  [5211] = "Bash",
  [14251] = "Riposte",
  [2565] = "Shield Block",
  [6572] = "Revenge",
  [72] = "Shield Bash",
  [2458] = "Berserker Stance",
  [6552] = "Pummel",
  [18499] = "Berserker Rage",
  [3045] = "Rapid Fire",
  [20572] = "Blood Fury",
  [1259799] = "Racial 1259799",
  [20554] = "Berserking",
  [1286304] = "Berserking",
}

local EXTRA = {
  WARRIOR = {
    { name = "TAUR_Strike", bar = 1, body = "#showtooltip\n/startattack\n/cast {12294|78}" },
    { name = "TAUR_Open", bar = 3, body = "#showtooltip\n/cast [stance:1] {100}; {772}" },
  },
  ROGUE = { { name = "TAUR_Open", bar = 3, body = "#showtooltip\n/cast [stealth] {1833|8676}; {1752}" } },
}

local KEY_ROLE = { attack = true, finisher = true, opener = true, area = true, control = true }

local function namedIds(body)
  local ids = {}
  for inner in string.gmatch(body or "", "{%??([%w:|]+)}") do
    local forms = string.match(inner, "^form:([%d|]+)$")
    if forms then
      for id in string.gmatch(forms, "%d+") do
        ids[#ids + 1] = tonumber(id)
      end
    elseif not string.find(inner, ":", 1, true) then
      for id in string.gmatch(inner, "%d+") do
        ids[#ids + 1] = tonumber(id)
      end
    end
  end
  return ids
end

local function roleOf(class, spec, name)
  local cls = __roles.classes[class]
  local function find(groups, default)
    for role, g in pairs(groups or {}) do
      for _, e in ipairs(g.spells or {}) do
        if entryName(e) == name then
          local over = type(e) == "table" and e.spec and e.spec[spec]
          return over or role, type(e) == "table" and (e.specPages and e.specPages[spec] or e.pages) or default
        end
      end
    end
  end
  local role, pages = find(cls.roles, cls.defaultPages)
  if role then return role, pages end
  return find(__roles.shared.roles, { "all" })
end

local function onPage(pages, key)
  for _, k in ipairs(pages or {}) do
    if k == "all" or k == key then return true end
  end
  return false
end

local function roleSpellNames(class, withSkip)
  local names = {}
  for role, g in pairs(__roles.classes[class].roles) do
    if withSkip or role ~= "skip" then
      for _, e in ipairs(g.spells or {}) do
        names[#names + 1] = entryName(e)
      end
    end
  end
  return names
end

local function planOf(spec)
  return ns.Plan.ForMode({ macros = specMacros(spec, false, EXTRA[spec.class]) }, spec.mode).macros
end

local function tableInput(spec, full)
  local class, plan = spec.class, planOf(spec)
  local knownIds, names = {}, {}
  for _, p in ipairs(__roles.classes[class].pages) do
    for _, id in ipairs(p.spells or {}) do
      knownIds[id] = true
    end
  end
  for _, m in ipairs(plan) do
    for _, id in ipairs(namedIds(m.body)) do
      knownIds[id] = true
    end
  end
  for id in pairs(knownIds) do
    if SPELL[id] then names[SPELL[id]] = true end
  end
  if full then
    for _, name in ipairs(roleSpellNames(class)) do
      names[name] = true
    end
  end
  local known = {}
  for name in pairs(names) do
    known[#known + 1] = name
  end
  table.sort(known)
  local env = spellEnv(knownIds, SPELL)
  local actions, macros = {}, {}
  for name, slots in pairs(Layout.MacroSlots(__roles, class, plan, env.known)) do
    for _, slot in ipairs(slots) do
      actions[slot] = { kind = "macro", name = name }
    end
  end
  for _, m in ipairs(plan) do
    macros[m.name] = true
  end
  local casts, order, castNames = Layout.Casts(plan, env)
  return {
    roles = __roles,
    class = class,
    spec = spec.spec,
    mode = spec.mode,
    actions = actions,
    known = known,
    knownId = env.known,
    macros = macros,
    plan = plan,
    casts = casts,
    castOrder = order,
    castNames = castNames,
    bound = {},
  }
end

local function seededInput(plain, seed)
  local input = copyOf(plain)
  input.actions, input.macros = copyOf(plain.actions), copyOf(plain.macros)
  for slot, name in pairs(seed or {}) do
    input.actions[slot] = { kind = "spell", name = name }
  end
  return input
end

local function namedOn(input, page)
  local base, out = (page.page - 1) * 12, {}
  for _, m in ipairs(input.plan) do
    local here = false
    for k = 1, 12 do
      local a = input.actions[base + k]
      if a and a.kind == "macro" and a.name == m.name then here = true end
    end
    if here then
      for _, id in ipairs(namedIds(m.body)) do
        local name = SPELL[id]
        expect(name and "named" or ("no name for spell " .. id .. " in " .. m.name)).to_equal("named")
        local role, pages = roleOf(input.class, input.spec, name)
        if input.knownId(id) and KEY_ROLE[role] and onPage(pages, page.key) then out[name] = true end
      end
    end
  end
  return out
end

local function formPages(class)
  local list = {}
  for _, p in ipairs(__roles.classes[class].pages) do
    if p.spells then list[#list + 1] = p end
  end
  return list
end

local function tableVerdict(input, result)
  for _, page in ipairs(formPages(input.class)) do
    local base = (page.page - 1) * 12
    for name in pairs(namedOn(input, page)) do
      local had, on = false, false
      for k = 1, 12 do
        local a = input.actions[base + k]
        if a and a.kind == "spell" and a.name == name then had = true end
        local b = result.proposed[base + k]
        if b and b.kind == "spell" and b.name == name then
          if k <= 5 then return name .. " on " .. page.label .. " " .. k end
          if k <= 10 then on = true end
        end
      end
      if had and not on then return name .. " has no key of 6 to 10 on the " .. page.label end
    end
  end
  local text = Layout.PreviewText(result, input.spec)
  if shown(result, text) ~= "shown" then return shown(result, text) end
  local status, after = check(input, result)
  if status ~= "ok" then return "apply: " .. status end
  local changes = Layout.UndoChanges(record(result, input.actions, after), function(slot) return after[slot] end)
  local ops, stuck = Layout.Steps(changes, idOf)
  local bars, _, broken = run(after, ops)
  if #stuck + #broken > 0 then return "undo stuck or broken" end
  for slot = 1, 120 do
    if not Layout.Same(bars[slot], input.actions[slot]) then return "undo leaves slot " .. slot end
  end
  if #Layout.Propose(applied(input, result)).changes > 0 then return "changes on its own proposal" end
  return "ok"
end

local function listed(result)
  local out = {}
  for _, n in ipairs(result.notPlaced) do
    out[#out + 1] = n.name .. ": " .. n.why
  end
  table.sort(out)
  return out
end

local function unsaid(input, result)
  for _, page in ipairs(result.pages) do
    local base, castByKeys, held = (page.page - 1) * 12, {}, {}
    for _, m in ipairs(input.plan) do
      local a = type(m.bar) == "number" and m.bar <= 5 and input.actions[base + m.bar]
      if a and a.kind == "macro" and a.name == m.name then
        held[m.bar] = m.name
        for n in pairs(input.casts[m.name] or {}) do
          castByKeys[n] = true
        end
      end
    end
    local function shows(name)
      for slot = 1, 120 do
        local a = result.state.laid[slot] and result.proposed[slot] or input.actions[slot]
        if
          a
          and a.kind == "spell"
          and a.name == name
          and ((slot > base and slot <= base + 12) or (slot >= 25 and slot <= 72))
        then
          return true
        end
      end
      return false
    end
    for _, name in ipairs(input.known) do
      local role, pages = roleOf(input.class, input.spec, name)
      local k = KEY_ROLE[role] and Layout.KEYS[role]
      if k and held[k] and onPage(pages, page.key) and not castByKeys[name] and not shows(name) then
        local label = Layout.Label(result.state, base + k)
        if not has(result.notPlaced, function(n) return n.name == name and contains(n.why, label) end) then
          return name .. " behind " .. held[k] .. " on the " .. page.label
        end
      end
    end
  end
  return "ok"
end

local function isRole(class, spec, name) return KEY_ROLE[(roleOf(class, spec, name))] == true end

local function dropItemMacros(input)
  for _, name in ipairs({ "TAUR_Panic", "TAUR_Bandage", "TAUR_EatDrink", "TAUR_Camp", "TAUR_Fish" }) do
    input.macros[name] = nil
  end
end

local function barOf(slot) return math.floor((slot - 1) / 12) end

local function checkBarsKept(input, result)
  for _, slot in ipairs(result.slots) do
    local a = input.actions[slot]
    if a then
      local kept = false
      for k = 1, 12 do
        local b = result.proposed[barOf(slot) * 12 + k]
        if b and Layout.Identity(b) == Layout.Identity(a) then kept = true end
      end
      if not kept then return a.name .. " leaves the bar of slot " .. slot end
    end
  end
  return nil
end

local function checkAddedItem(input, result, c)
  local from, to = c.from, c.to
  if not (not from and to and (to.kind == "item" or to.kind == "summonmount") and result.state.added[c.slot]) then
    return nil
  end
  if c.slot < 25 or c.slot > 72 then return to.name .. " placed off the side bars at slot " .. c.slot end
  for slot = 1, 120 do
    local a = input.actions[slot]
    if a and Layout.Identity(a) == Layout.Identity(to) then return to.name .. " placed again beside slot " .. slot end
  end
  return nil
end

local function checkChange(input, result, c)
  local from, to = c.from, c.to
  local role = from and from.kind == "spell" and isRole(input.class, input.spec, from.name)
  local needed = to
    and (
      (to.kind == "spell" and isRole(input.class, input.spec, to.name))
      or (to.kind == "macro" and string.sub(to.name, 1, 5) == "TAUR_")
    )
  if from and not role and not needed then return from.name .. " leaves slot " .. c.slot .. " for no role spell" end
  local addedErr = checkAddedItem(input, result, c)
  if addedErr then return addedErr end
  local dest = result.moved[c.slot]
  if from and dest then
    if barOf(dest) ~= barOf(c.slot) then return from.name .. " said to move to another bar from slot " .. c.slot end
    if Layout.Identity(result.proposed[dest]) ~= Layout.Identity(from) then
      return from.name .. " said to move to " .. dest
    end
  end
  return nil
end

local function promises(input, result)
  local text = Layout.PreviewText(result, input.spec)
  local keptErr = checkBarsKept(input, result)
  if keptErr then return keptErr end
  for _, c in ipairs(result.changes) do
    local err = checkChange(input, result, c)
    if err then return err end
  end
  if shown(result, text) ~= "shown" then return shown(result, text) end
  local status = check(input, result)
  if status ~= "ok" then return "apply: " .. status end
  local again = Layout.Propose(applied(input, result))
  if #again.changes > 0 then return "the second preview changes slot " .. again.changes[1].slot end
  return "ok"
end

local function specPlan(spec, keepAll)
  return { macros = specMacros(spec, keepAll), buffs = spec.buffs or (__shared.classes[spec.class] or {}).buffs }
end

ns.TestBarLayoutTable = {
  allSpecs = allSpecs,
  profiles = profiles,
  specFor = specFor,
  findMacro = findMacro,
  SPELL = SPELL,
  EXTRA = EXTRA,
  roleOf = roleOf,
  onPage = onPage,
  roleSpellNames = roleSpellNames,
  tableInput = tableInput,
  seededInput = seededInput,
  namedOn = namedOn,
  formPages = formPages,
  tableVerdict = tableVerdict,
  listed = listed,
  unsaid = unsaid,
  dropItemMacros = dropItemMacros,
  promises = promises,
  specPlan = specPlan,
}
