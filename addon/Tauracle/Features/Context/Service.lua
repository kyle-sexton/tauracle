local _, ns = ...

local Context = {}

local function contextsOf(roles) return roles and roles.modes and roles.modes.contexts or {} end

local function has(list, value)
  for _, v in ipairs(list or {}) do
    if v == value then return true end
  end
  return false
end

function Context.TankOf(member, contexts, spec)
  local role = member.role or (spec and spec.role)
  if role then return role == "TANK" and "tank" or "not" end
  local specs = contexts.tankSpecs and contexts.tankSpecs[member.class]
  if spec and spec.name then return has(specs, spec.name) and "tank" or "not" end
  return has(contexts.tankClasses, member.class) and "unknown" or "not"
end

function Context.Classify(snap, roles, specs)
  local size = snap.size or 1
  if not snap.grouped or size <= 1 then return { kind = "solo", size = 1 } end
  local contexts, tank, unknown = contextsOf(roles), false, false
  for _, m in ipairs(snap.members or {}) do
    local verdict = Context.TankOf(m, contexts, specs and m.guid and specs[m.guid])
    tank = tank or verdict == "tank"
    unknown = unknown or verdict == "unknown"
  end
  local kind = "group"
  if snap.raid or snap.instance == "raid" then
    kind = "raid"
  elseif snap.instance == "party" then
    kind = "dungeon"
  end
  return { kind = kind, tank = tank and "tank" or (unknown and "unknown" or "no-tank"), size = size }
end

local AUTO = { solo = true, group = true }

local function keysOf(ctx)
  if ctx.kind == "solo" then return { "solo" } end
  local keys = { ctx.kind .. "-" .. ctx.tank, ctx.kind }
  if ctx.kind ~= "group" then
    keys[#keys + 1] = "group-" .. ctx.tank
    keys[#keys + 1] = "group"
  end
  return keys
end

function Context.Resolve(ctx, roles, class, tab)
  local contexts = contextsOf(roles)
  local cls = roles and roles.classes and roles.classes[class] or {}
  local bySpec = tab and cls.specContexts and cls.specContexts[tab]
  for _, key in ipairs(keysOf(ctx)) do
    for _, map in ipairs({ bySpec or {}, cls.contexts or {}, contexts.default or {} }) do
      if AUTO[map[key]] then return map[key], key end
    end
  end
  return nil
end

function Context.Effective(chosen, profile, autoOn, resolved)
  if chosen and chosen ~= "auto" then return { mode = chosen, by = "chosen" } end
  if profile and profile ~= "auto" then return { mode = profile, by = "profile" } end
  if autoOn and resolved then return { mode = resolved, by = "auto" } end
  return { by = "off" }
end

function Context.Label(ctx, roles)
  local contexts = contextsOf(roles)
  local kind = (contexts.kinds or {})[ctx.kind] or ctx.kind
  local tank = ctx.tank and (contexts.tanks or {})[ctx.tank]
  return tank and (kind .. ", " .. tank) or kind
end

local function modeLabel(roles, mode)
  for _, m in ipairs(roles and roles.modes and roles.modes.list or {}) do
    if m.key == mode then return m.label end
  end
  return mode
end

function Context.Line(eff, ctx, roles)
  if eff.by == "off" then return "Mode: auto off" end
  local name = modeLabel(roles, eff.mode)
  if eff.by == "chosen" then return "Mode: " .. name .. " (your choice)" end
  if eff.by == "profile" then return "Mode: " .. name .. " (profile)" end
  local label = Context.Label(ctx, roles)
  if label == name then return "Mode: " .. name end
  return "Mode: " .. name .. " (" .. label .. ")"
end

function Context.Choices(roles, class)
  local list = { { value = "auto", label = "Auto" } }
  local cls = roles and roles.classes and roles.classes[class] or {}
  for _, m in ipairs(roles and roles.modes and roles.modes.list or {}) do
    if m.select == "auto" or has(cls.profiles, m.key) then list[#list + 1] = { value = m.key, label = m.label } end
  end
  return list
end

function Context.Next(now, choices)
  for i, c in ipairs(choices) do
    if c.value == now then return choices[i % #choices + 1].value end
  end
  return choices[1] and choices[1].value
end

function Context.InspectWanted(snap, roles, specs, tried, tries)
  local contexts, out = contextsOf(roles), {}
  for _, m in ipairs(snap.members or {}) do
    if
      m.guid
      and not m.role
      and not specs[m.guid]
      and (tried[m.guid] or 0) < tries
      and has(contexts.tankClasses, m.class)
    then
      out[#out + 1] = m
    end
  end
  return out
end

ns.Facade:Register("Context", Context)
ns.Boot:Step("Features\\Context\\Service.lua")
