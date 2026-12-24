local _, ns = ...

local function P(x, y) return { uiMapId = 9, x = x, y = y } end
local HOSTILE = { Horde = "hostile", Alliance = "hostile" }
local MOBS = {
  [1] = { id = 1, name = "Steelsnap", minLevel = 30, maxLevel = 30, rank = "normal", family = "Hyena", react = HOSTILE },
  [2] = {
    id = 2,
    name = "Pesterhide Snarler",
    minLevel = 28,
    maxLevel = 29,
    rank = "normal",
    family = "Hyena",
    react = HOSTILE,
  },
  [3] = {
    id = 3,
    name = "Galak Mauler",
    minLevel = 27,
    maxLevel = 27,
    rank = "normal",
    family = "Humanoid",
    react = HOSTILE,
  },
  [4] = {
    id = 4,
    name = "Freewind Brave",
    minLevel = 30,
    maxLevel = 30,
    rank = "elite",
    family = "Humanoid",
    react = { Horde = "friendly", Alliance = "hostile" },
  },
  [5] = {
    id = 5,
    name = "Pesterhide Pup",
    minLevel = 10,
    maxLevel = 10,
    rank = "normal",
    family = "Hyena",
    react = HOSTILE,
  },
  [6] = {
    id = 6,
    name = "Galak Scout",
    minLevel = 10,
    maxLevel = 10,
    rank = "normal",
    family = "Humanoid",
    react = HOSTILE,
  },
}

local MAP_YARDS = 1000
local function source(spawns, patrols)
  return {
    Mob = function(_, id) return MOBS[id] end,
    Patrols = function(_, uiMapId)
      if uiMapId ~= 9 or not patrols then return nil end
      local out = {}
      for _, p in ipairs(patrols) do
        local points = {}
        for i = 2, #p, 2 do
          points[#points + 1] = { x = p[i], y = p[i + 1] }
        end
        out[#out + 1] = { npcId = p[1], points = points }
      end
      return out
    end,
    Near = function(_, _, x, y, dx, dy)
      local out = {}
      for _, s in ipairs(spawns) do
        if math.abs(s[2] - x) <= dx and math.abs(s[3] - y) <= dy then
          out[#out + 1] = { npcId = s[1], x = s[2], y = s[3] }
        end
      end
      return out
    end,
  }
end

local function place(x, y, level, faction, src)
  return { spot = P(x, y), width = MAP_YARDS, height = MAP_YARDS, level = level, faction = faction, source = src }
end

local function input(spawns, level, faction, unique, patrols)
  local i = place(0.5, 0.5, level, faction or "Horde", source(spawns, patrols))
  i.target, i.unique = 1, unique ~= false
  return i
end

local function questCtx(level, spawns, patrols)
  return {
    level = level,
    faction = "Horde",
    source = source(spawns, patrols),
    size = function(uiMapId)
      if uiMapId == 9 then return MAP_YARDS, MAP_YARDS end
    end,
  }
end

local function names(pull)
  local out = {}
  for _, a in ipairs(pull.adds) do
    out[#out + 1] = a.mob.name
  end
  table.sort(out)
  return out
end

ns.TestThreat = {
  P = P,
  HOSTILE = HOSTILE,
  MOBS = MOBS,
  source = source,
  place = place,
  input = input,
  questCtx = questCtx,
  names = names,
}
