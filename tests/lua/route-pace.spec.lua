-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Features/Route/Pace.lua

local Pace = __addon_ns.RoutePace
local RUN = 7

local KODO, GREAT_KODO, DREADSTEED, QIRAJI, VETERAN, TRANSLOCATION = 463, 464, 472, 241, 485, 475
local function who(over)
  local w = { riding = 0, spells = {}, mounts = {}, faction = "Horde", swiftness = 0 }
  for k, v in pairs(over or {}) do
    w[k] = v
  end
  w.knows = function(id) return w.spells[id] == true end
  return w
end
local function speed(over) return math.floor(Pace.Speed(who(over), RUN) * 100 + 0.5) / 100 end

describe("The speed of a long outdoor leg", function()
  it(
    "is a run until the character has something faster, then his form's: Cat Form with Feral Swiftness, then Travel Form",
    function()
      expect(speed()).to_equal(7)
      expect(speed({ spells = { [768] = true }, swiftness = 1 })).to_equal(8.05)
      expect(speed({ spells = { [768] = true }, swiftness = 2 })).to_equal(9.1)
      expect(speed({ swiftness = 2 })).to_equal(7)
      expect(speed({ spells = { [768] = true, [783] = true }, swiftness = 2 })).to_equal(9.8)
      expect(speed({ spells = { [2645] = true } })).to_equal(9.8)
      expect(speed({ spells = { [5118] = true } })).to_equal(9.1)
    end
  )

  it("is the mount's once he owns one his riding skill and race riding allow", function()
    local kodo = { type = KODO, faction = "Horde" }
    local ridden = { [783] = true, [18995] = true }
    expect(speed({ spells = ridden, mounts = { kodo }, riding = 0 })).to_equal(9.8)
    expect(speed({ spells = { [783] = true }, mounts = { kodo }, riding = 75 })).to_equal(9.8)
    expect(speed({ spells = ridden, mounts = {}, riding = 75 })).to_equal(9.8)
    expect(speed({ spells = ridden, mounts = { kodo }, riding = 75 })).to_equal(11.2)
    expect(speed({ spells = ridden, mounts = { kodo }, riding = 150 })).to_equal(11.2)
    expect(speed({ spells = ridden, mounts = { kodo, { type = GREAT_KODO } }, riding = 75 })).to_equal(11.2)
    expect(speed({ spells = ridden, mounts = { kodo, { type = GREAT_KODO } }, riding = 150 })).to_equal(14)
  end)

  it(
    "goes faster on a mount that has two speeds once his riding skill allows the second, and needs no skill for one that asks none",
    function()
      expect(speed({ riding = 74, mounts = { { type = VETERAN } } })).to_equal(7)
      expect(speed({ riding = 75, mounts = { { type = VETERAN } } })).to_equal(11.2)
      expect(speed({ riding = 150, mounts = { { type = VETERAN } } })).to_equal(14)
      expect(speed({ mounts = { { type = TRANSLOCATION } } })).to_equal(11.2)
    end
  )

  it(
    "takes a mount the game says he can ride, never one of the other faction or one only Ahn'Qiraj lets him ride",
    function()
      expect(speed({ mounts = { { type = KODO, usable = true } } })).to_equal(11.2)
      expect(speed({ mounts = { { type = DREADSTEED } } })).to_equal(14)
      expect(speed({ spells = { [18995] = true }, riding = 75, mounts = { { type = KODO, faction = "Alliance" } } })).to_equal(
        7
      )
      expect(speed({ riding = 150, mounts = { { type = QIRAJI, usable = true } } })).to_equal(7)
      expect(speed({ riding = 150, mounts = { {} } })).to_equal(7)
    end
  )
end)

describe("The seconds of a leg", function()
  it("walks a short hop and the start of a longer one, and never makes a longer leg quicker", function()
    expect(Pace.Seconds(70, 14, RUN)).to_equal(10)
    expect(Pace.Seconds(Pace.HOP, 14, RUN)).to_equal(Pace.HOP / 7)
    expect(Pace.Seconds(Pace.HOP + 1400, 14, RUN)).to_equal(Pace.HOP / 7 + 100)
    expect(Pace.Seconds(7000, 7, RUN)).to_equal(1000)
    local last = 0
    for yards = 0, 2000, 10 do
      local s = Pace.Seconds(yards, 14, RUN)
      expect(s >= last).to_equal(true)
      last = s
    end
  end)

  it("builds up a Tauren's run by 2 percent every 5 seconds to 60, and takes the faster of it and his form", function()
    local plains = Pace.BUILDS.Tauren
    local function seconds(yards, riding)
      return math.floor(Pace.Seconds(yards, riding, RUN, nil, plains) * 1000 + 0.5) / 1000
    end
    expect(seconds(0, 7)).to_equal(0)
    expect(seconds(35, 7)).to_equal(5)
    expect(seconds(70.7, 7)).to_equal(10)
    expect(seconds(833, 7)).to_equal(100)
    expect(seconds(1354.5, 7)).to_equal(150)
    expect(seconds(1354.5 + 1120, 7)).to_equal(250)
    expect(seconds(100000, 11.2) < Pace.Seconds(100000, 11.2, RUN)).to_equal(true)
    local last = 0
    for yards = 0, 3000, 10 do
      local s, form = seconds(yards, 7), seconds(yards, 9.8)
      expect(s >= last and form <= s).to_equal(true)
      expect(form <= Pace.Seconds(yards, 9.8, RUN) + 0.001).to_equal(true)
      last = s
    end
    expect(Pace.BUILDS.Orc).to_equal(nil)
  end)

  it("walks out from inside a building or cave before it rides", function()
    expect(Pace.Seconds(Pace.INSIDE, 14, RUN, true)).to_equal(Pace.INSIDE / 7)
    expect(Pace.Seconds(Pace.INSIDE + 1400, 14, RUN, true)).to_equal(Pace.INSIDE / 7 + 100)
  end)
end)
