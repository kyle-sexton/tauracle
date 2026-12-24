local _, ns = ...
local Layout = ns.Facade.BarLayout

local function setOf(list)
  local set = {}
  for _, x in ipairs(list) do
    set[x] = true
  end
  return set
end

local function forSpec(m, spec) return m.specs == nil or setOf(m.specs)[spec] == true end

local function entryName(e) return type(e) == "string" and e or e.name end

local function copyOf(t)
  local copy = {}
  for k, v in pairs(t) do
    copy[k] = v
  end
  return copy
end

local function specMacros(spec, keepAll, extra)
  local macros = {}
  for _, list in ipairs({
    spec.macros or {},
    __shared.macros,
    (__shared.classes[spec.class] or {}).macros or {},
    extra or {},
  }) do
    for _, m in ipairs(list) do
      if keepAll or forSpec(m, spec.spec) then macros[#macros + 1] = m end
    end
  end
  return macros
end

local function feralMacros() return specMacros(__feral) end

local OWNER =
  "1=macro:TAUR_Attack,2=macro:TAUR_Finisher,3=spell:Moonfire,4=spell:Starfire,5=spell:Faerie Fire,6=spell:Entangling Roots,7=spell:Nature's Grasp,8=spell:Healing Touch,9=spell:Rejuvenation,10=spell:Regrowth,11=macro:TAUR_Buff,12=macro:TAUR_EatDrink,25=spell:First Aid,26=spell:Cooking,27=spell:Fishing,28=spell:Bait and Tackle,37=item:First Aid Kit,45=spell:Find Herbs,46=spell:Cultivation,47=spell:Gardening,48=spell:Alchemy,50=macro:TAUR_Target,51=macro:TAUR_Panic,61=spell:Thorns,62=spell:Mark of the Wild,66=spell:Wrath,67=spell:Hibernate,68=spell:Soothe Animal,70=spell:Revive,71=spell:Rebirth,72=spell:Teleport: Moonglade,73=macro:TAUR_Attack,74=macro:TAUR_Finisher,75=spell:Shred,76=spell:Rip,77=spell:Prowl,85=macro:TAUR_Attack,86=macro:TAUR_Finisher,97=spell:Attack,98=spell:Maul,99=spell:Swipe,100=spell:Bash,101=spell:Demoralizing Roar,102=spell:Enrage,103=spell:Growl,109=spell:Attack"
local WARRIOR_BARS =
  "73=spell:Heroic Strike,74=spell:Charge,75=spell:Rend,76=spell:Thunder Clap,77=spell:Hamstring,78=spell:Bloodrage,85=spell:Heroic Strike,86=spell:Taunt,87=spell:Sunder Armor,61=spell:Battle Shout,62=macro:My Macro"
local MAGE_BARS =
  "1=spell:Frostbolt,2=spell:Fireball,3=spell:Frost Nova,4=spell:Arcane Intellect,5=spell:Frost Armor,6=spell:Polymorph,7=spell:Teleport: Stormwind,8=spell:Fire Blast,9=spell:Arcane Explosion,10=spell:Blink,12=item:Hearthstone"

local function parse(line)
  local actions = {}
  for part in string.gmatch(line, "[^,]+") do
    local slot, kind, name = string.match(part, "^(%d+)=(%a+):(.+)$")
    actions[tonumber(slot)] = { kind = kind, name = name }
  end
  return actions
end

local NAMES = {
  [768] = "Cat Form",
  [5221] = "Shred",
  [1082] = "Claw",
  [1328618] = "Ferocious Bite",
  [1079] = "Rip",
  [6603] = "Attack",
  [8936] = "Regrowth",
  [774] = "Rejuvenation",
  [5185] = "Healing Touch",
  [20549] = "War Stomp",
  [5215] = "Prowl",
  [5487] = "Bear Form",
  [2457] = "Battle Stance",
  [71] = "Defensive Stance",
  [1822] = "Rake",
  [2782] = "Remove Curse",
  [9634] = "Dire Bear Form",
  [779] = "Swipe",
  [1328617] = "Lacerate",
  [6807] = "Maul",
  [6785] = "Ravage",
  [407995] = "Primal Bite",
  [99] = "Demoralizing Roar",
  [5211] = "Bash",
}

local function spellEnv(knownIds, names)
  return { known = function(id) return knownIds[id] == true end, spellName = function(id) return names[id] end }
end

local function druid(actions, learn)
  local known, knownIds =
    {}, {
      [768] = true,
      [1082] = true,
      [5215] = true,
      [5487] = true,
      [5221] = true,
      [1079] = true,
      [6603] = true,
      [8936] = true,
      [774] = true,
      [5185] = true,
    }
  local seen = { ["Cat Form"] = true, Claw = true, ["Bear Form"] = true, ["War Stomp"] = true }
  for id, on in pairs(learn or {}) do
    knownIds[id] = on
    if on then seen[NAMES[id]] = true end
  end
  for slot = 1, 120 do
    local a = actions[slot]
    if a and a.kind == "spell" then seen[a.name] = true end
  end
  for id, name in pairs(NAMES) do
    if seen[name] and (learn or {})[id] == nil then knownIds[id] = true end
  end
  for name in pairs(seen) do
    known[#known + 1] = name
  end
  table.sort(known)
  local macros = {
    TAUR_Attack = true,
    TAUR_Finisher = true,
    TAUR_Buff = true,
    TAUR_EatDrink = true,
    TAUR_Target = true,
    TAUR_Panic = true,
  }
  knownIds[20549] = true
  local env, plan = spellEnv(knownIds, NAMES), feralMacros()
  local casts, order, names = Layout.Casts(plan, env)
  return {
    roles = __roles,
    class = "DRUID",
    spec = "Feral Combat",
    actions = actions,
    known = known,
    knownId = env.known,
    bags = { { id = 6948, name = "Hearthstone" } },
    macros = macros,
    plan = plan,
    casts = casts,
    castOrder = order,
    castNames = names,
    bound = { TAUR_Panic = "Side mouse button 5", TAUR_Heal = "Side mouse button 4" },
  }
end

local function at(result, slot)
  local a = result.proposed[slot]
  return a and a.name
end

local function applied(input, result)
  local actions = {}
  for slot = 1, 120 do
    actions[slot] = input.actions[slot]
  end
  for _, slot in ipairs(result.slots) do
    actions[slot] = result.proposed[slot]
  end
  local again = copyOf(input)
  again.actions = actions
  return again
end

local function has(list, fn)
  for _, x in ipairs(list) do
    if fn(x) then return true end
  end
  return false
end

local function contains(text, s) return string.find(text, s, 1, true) ~= nil end

local function changed(result, slot)
  return has(result.changes, function(c) return c.slot == slot end)
end

local function shown(result, text)
  for _, c in ipairs(result.changes) do
    if not contains(text, "  " .. Layout.Label(result.state, c.slot) .. ": ") then
      return "slot " .. c.slot .. " not shown"
    end
  end
  return "shown"
end

local function bar(result, first)
  local list = {}
  for slot = first, first + 11 do
    list[#list + 1] = at(result, slot) or "-"
  end
  return table.concat(list, ",")
end

local function warriorInput(bars, known)
  return {
    roles = __roles,
    class = "WARRIOR",
    spec = "Arms",
    actions = parse(bars),
    known = known,
    knownId = function(id) return id == 2457 or id == 71 end,
    macros = {},
    plan = {},
    casts = {},
  }
end

local function mageRoles()
  return {
    shared = __roles.shared,
    classes = {
      MAGE = {
        pages = { { key = "none", page = 1, label = "Main bar" } },
        defaultPages = { "none" },
        roles = {
          attack = {
            spells = {
              { name = "Frostbolt", spec = { Fire = "opener" } },
              { name = "Fireball", spec = { Frost = "opener" } },
            },
          },
          finisher = { spells = { "Fire Blast" } },
          area = { spells = { "Arcane Explosion" } },
          control = { spells = { "Frost Nova" } },
          situational = { spells = { "Blink" } },
          buff = { spells = { "Arcane Intellect", "Frost Armor" } },
          utility = { spells = { "Polymorph" } },
          travel = { spells = { "Teleport: Stormwind" } },
        },
      },
    },
  }
end

local function mageInput(actions, spec, known)
  return {
    roles = mageRoles(),
    class = "MAGE",
    spec = spec or "Frost",
    actions = actions,
    known = known or {
      "Arcane Explosion",
      "Arcane Intellect",
      "Blink",
      "Fire Blast",
      "Fireball",
      "Frost Armor",
      "Frost Nova",
      "Frostbolt",
      "Polymorph",
      "Teleport: Stormwind",
    },
    knownId = function() return false end,
    macros = {},
    plan = {},
    casts = {},
  }
end

local CAN_PLACE = { spell = true, macro = true, item = true }
local function run(actions, ops)
  local bars, touched, broken = {}, {}, {}
  for slot = 1, 120 do
    bars[slot] = actions[slot]
  end
  for _, op in ipairs(ops) do
    if op.op == "move" then
      if bars[op.to] or not bars[op.from] then broken[#broken + 1] = "move " .. op.from .. ">" .. op.to end
      bars[op.to], bars[op.from] = bars[op.from], nil
      touched[op.from], touched[op.to] = true, true
    elseif op.op == "clear" then
      if not (bars[op.slot] and CAN_PLACE[bars[op.slot].kind]) then broken[#broken + 1] = "clear " .. op.slot end
      bars[op.slot], touched[op.slot] = nil, true
    else
      if bars[op.slot] or (op.action.kind == "spell" and op.action.id == nil) then
        broken[#broken + 1] = "place " .. op.slot
      end
      bars[op.slot], touched[op.slot] = op.action, true
    end
  end
  return bars, touched, broken
end

local function idOf(name) return "id:" .. name end

local function check(input, result)
  local ops, stuck = Layout.Steps(result.changes, idOf)
  if #stuck > 0 then return "stuck " .. stuck[1] end
  local bars, touched, broken = run(input.actions, ops)
  if #broken > 0 then return broken[1] end
  local listed = {}
  for _, c in ipairs(result.changes) do
    listed[c.slot] = true
    if not touched[c.slot] then return "not written " .. c.slot end
  end
  for slot in pairs(touched) do
    if not listed[slot] then return "unlisted " .. slot end
  end
  for slot = 1, 120 do
    local want = input.actions[slot]
    if result.state.laid[slot] then want = result.proposed[slot] end
    if not Layout.Same(bars[slot], want) then return "slot " .. slot .. " differs" end
  end
  return "ok", bars, ops
end

local function record(result, before, after)
  local r = { slots = {}, before = {}, after = {} }
  for i, c in ipairs(result.changes) do
    r.slots[i], r.before[c.slot], r.after[c.slot] = c.slot, before[c.slot], after[c.slot]
  end
  return r
end

ns.TestBarLayout = {
  setOf = setOf,
  entryName = entryName,
  copyOf = copyOf,
  specMacros = specMacros,
  feralMacros = feralMacros,
  OWNER = OWNER,
  WARRIOR_BARS = WARRIOR_BARS,
  MAGE_BARS = MAGE_BARS,
  parse = parse,
  NAMES = NAMES,
  spellEnv = spellEnv,
  druid = druid,
  at = at,
  applied = applied,
  has = has,
  contains = contains,
  changed = changed,
  shown = shown,
  bar = bar,
  warriorInput = warriorInput,
  mageInput = mageInput,
  run = run,
  idOf = idOf,
  check = check,
  record = record,
}
