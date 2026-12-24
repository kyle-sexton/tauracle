-- loads: addon/Tauracle/Core/Boot.lua

local ns = __addon_ns

describe("Boot trace data line", function()
  it(
    "names Tauracle_Data missing when its global is absent",
    function() expect(ns.Boot.DataLine(nil, 0)).to_equal("missing:Tauracle_Data") end
  )

  it(
    "gives Tauracle_Data's memory in whole KB and its load time in ms",
    function() expect(ns.Boot.DataLine({ loadMs = 12.34 }, 57.4)).to_equal("Tauracle_Data kb=57 ms=12.3") end
  )

  it(
    "marks an unmeasured memory or load time with ?",
    function() expect(ns.Boot.DataLine({}, nil)).to_equal("Tauracle_Data kb=? ms=?") end
  )
end)
