-- defer: addon/Tauracle/Core/Boot.lua
-- defer: addon/Tauracle/Core/Facade.lua
-- defer: addon/Tauracle/Core/ClientApi/Base.lua
-- defer: addon/Tauracle/Core/Events.lua
-- defer: addon/Tauracle/Core/CombatQueue.lua
-- defer: addon/Tauracle/Kernel/Journal.lua
-- defer: addon/Tauracle/Kernel/Plan.lua
-- defer: addon/Tauracle/Kernel/Settings.lua
-- defer: addon/Tauracle/Kernel/Features.lua
-- defer: addon/Tauracle/Adapters/Settings/Memory.lua
-- defer: addon/Tauracle/Features/Route/Options.lua
-- defer: addon/Tauracle/Features/Route/Fill.lua
-- defer: addon/Tauracle/Features/Route/Pace.lua
-- defer: addon/Tauracle/Features/Survival/Recorder.lua
-- defer: addon/Tauracle/Features/Leveling/Tracker.lua

local FILES = { "Core/Boot", "Core/Facade", "Core/ClientApi/Base", "Core/Events", "Core/CombatQueue", "Kernel/Journal", "Kernel/Plan",
  "Kernel/Settings", "Kernel/Features", "Adapters/Settings/Memory", "Features/Route/Options", "Features/Route/Fill",
  "Features/Route/Pace", "Features/Survival/Recorder", "Features/Leveling/Tracker" }

local now, level, size, target, plates, pool = 100000, 28, 1, nil, {}, nil
function GetXPExhaustion() return pool end
local ns

local function login()
  ns = {}
  for _, file in ipairs(FILES) do __deferred["addon/Tauracle/" .. file .. ".lua"]("Tauracle", ns) end
  local api = ns.ClientApi
  api.Now = function() return now end
  api.InCombat = function() return false end
  api.After = function(_, fn) fn() end
  api.PlayerLevel = function() return level end
  api.PlayerXP = function() return 0, 1000 end
  api.GroupSnapshot = function() return { grouped = size > 1, size = size } end
  api.UnitInfo = function(unit) return unit == "target" and target or plates[unit] end
  api.VisibleUnits = function()
    local out = { target }
    for _, u in pairs(plates) do out[#out + 1] = u end
    return out
  end
  ns.Settings:Use(ns.SettingsAdapters.Memory.New())
  ns.Journal:Init()
  ns.Events:Dispatch("PLAYER_LOGIN")
  ns.Events:Dispatch("PLAYER_ENTERING_WORLD", false, true)
end

local function reset()
  TauracleCharacter, TauracleJournal = {}, nil
  size, target, plates, pool = 1, nil, {}, nil
  login()
end

local guid = 0
local function mob(name, mobLevel, classification)
  guid = guid + 1
  return { guid = "Creature-" .. guid, name = name, level = mobLevel, classification = classification or "normal" }
end

local function aim(u)
  target = u
  ns.Events:Dispatch("PLAYER_TARGET_CHANGED")
end

local function dies(name, xp, tail)
  ns.Events:Dispatch("CHAT_MSG_COMBAT_XP_GAIN", name .. " dies, you gain " .. xp .. " experience." .. (tail or ""))
end

local function kill(name, mobLevel, sinceTheLast, classification)
  aim(mob(name, mobLevel, classification))
  now = now + sinceTheLast - 10
  ns.Events:Dispatch("PLAYER_REGEN_DISABLED")
  now = now + 10
  dies(name, 185)
  ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
end

local function grind(n, seconds) for _ = 1, n do kill("Galak Scout", 28, seconds) end end

local function pace()
  now = now + 60
  return ns.RoutePace:Kill()
end

local function kills()
  local out = {}
  for _, e in ipairs(TauracleJournal.entries) do if e.kind == "kill-xp" then out[#out + 1] = e end end
  return out
end

describe("The seconds a kill takes, from the character's own kills", function()
  it("is not known before enough kills, so the route keeps its default", function()
    reset()
    grind(4, 20)
    expect(pace()).to_be_nil()
    grind(12, 20)
    expect(pace()).to_equal(20)
  end)

  it("keeps the default until ten chained kills tell the pace", function()
    reset()
    grind(10, 20)
    expect(pace()).to_be_nil()
    grind(1, 20)
    expect(pace()).to_equal(20)
  end)

  it("logs each kill with the mob's level, the player's, the fight and the experience", function()
    reset()
    kill("Galak Scout", 26, 30)
    expect(kills()[1]).to_equal({ time = now, kind = "kill-xp", subject = "Galak Scout",
      data = { mob = "Galak Scout", xp = 185, rested = 0, group = 0, level = 28, mobLevel = 26, fight = now - 10 } })
  end)

  it("logs the half a rested kill owes to the pool, which the kill line does not name", function()
    reset()
    pool = 1000
    kill("Galak Scout", 28, 30)
    expect({ kills()[1].data.rested, kills()[1].data.pool }).to_equal({ 92, 1000 })
    pool = 60
    kill("Galak Scout", 28, 30)
    pool = nil
    kill("Galak Scout", 28, 30)
    expect({ kills()[2].data.rested, kills()[3].data.rested, kills()[3].data.pool }).to_equal({ 30, 0, nil })
  end)

  it("says what an even mob would take: a mob four levels down counts for what it saved", function()
    reset()
    for _ = 1, 15 do kill("Galak Scout", 24, 18) end
    local scale = ns.RouteFill.KillSeconds(24, 28, 1)
    expect(math.abs(pace() - 18 / scale) < 0.01).to_equal(true)
    expect(pace() > 18).to_equal(true)
  end)

  it("leaves out each break between chains, however many", function()
    reset()
    for _ = 1, 12 do
      kill("Galak Scout", 28, 900)
      kill("Galak Scout", 28, 900)
      kill("Galak Scout", 28, 20)
    end
    expect(pace()).to_equal(20)
    for _ = 1, 24 do
      now = now + 900
      dies("Galak Scout", 185)
    end
    expect(pace()).to_equal(20)
  end)

  it("follows him as he gets quicker: only the last fifty kills count", function()
    reset()
    grind(80, 60)
    expect(pace()).to_equal(60)
    grind(50, 20)
    expect(pace()).to_equal(20)
  end)

  it("leaves out a kill of an elite or of a mob never seen", function()
    reset()
    grind(12, 20)
    for _ = 1, 12 do kill("Steelsnap", 30, 90, "elite") end
    target = nil
    for _ = 1, 12 do
      now = now + 5
      ns.Events:Dispatch("PLAYER_REGEN_DISABLED")
      dies("Unseen Thing", 100)
    end
    expect(pace()).to_equal(20)
  end)

  it("shares a pull's seconds among the mobs that died in it, at once or one after the other", function()
    reset()
    local function pull(first, gap)
      for i = 1, 3 do
        plates["nameplate" .. i] = mob("Roguefeather", 28)
        ns.Events:Dispatch("NAME_PLATE_UNIT_ADDED", "nameplate" .. i)
      end
      now = now + 20
      ns.Events:Dispatch("PLAYER_REGEN_DISABLED")
      now = now + first
      dies("Roguefeather", 185)
      for _ = 1, 2 do
        now = now + gap
        dies("Roguefeather", 185)
      end
      ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    end
    for _ = 1, 6 do pull(40, 0) end
    expect(#kills()).to_equal(18)
    expect(pace()).to_equal(20)
    reset()
    for _ = 1, 6 do pull(20, 10) end
    expect(pace()).to_equal(20)
  end)

  it("goes on over a /reload, the mob under attack still known", function()
    reset()
    grind(8, 20)
    aim(mob("Galak Scout", 28))
    now = now + 10
    login()
    now = now + 10
    dies("Galak Scout", 185)
    grind(6, 20)
    expect(#kills()).to_equal(15)
    expect(kills()[9].data.mobLevel).to_equal(28)
    expect(pace()).to_equal(20)
  end)

  it("keeps a group's pace apart from his own, and uses his own in a group until the group has one", function()
    reset()
    grind(15, 30)
    size = 3
    expect(pace()).to_equal(30)
    now = now + 600
    for _ = 1, 15 do
      aim(mob("Galak Scout", 28))
      now = now + 10
      ns.Events:Dispatch("PLAYER_REGEN_DISABLED")
      dies("Galak Scout", 72, " (+12 group bonus)")
    end
    expect(kills()[16].data.size).to_equal(3)
    expect(kills()[16].data.group).to_equal(12)
    expect(pace()).to_equal(10)
    size = 1
    expect(pace()).to_equal(30)
  end)
end)
