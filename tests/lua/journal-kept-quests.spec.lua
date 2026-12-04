-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Kernel/Journal.lua

-- Audit finding 11: the quest log changes, automations, skipped steps and turn-in XP outlive the shared cap with the
-- route kinds, so a level's progression can be replayed from the Journal.
local ns = __addon_ns
ns.ClientApi.Now = function() return 1 end

local function count(kind)
  local n = 0
  for _, e in ipairs(TauracleJournal.entries) do if e.kind == kind then n = n + 1 end end
  return n
end

describe("Journal kept quest kinds", function()
  it("keeps quest-log, quest-xp, auto and route-skip entries while other kinds fill the cap", function()
    TauracleJournal = nil
    ns.Journal:Init()
    for _, kind in ipairs({ "quest-log", "quest-xp", "auto", "route-skip" }) do ns.Journal:Append(kind, "first", {}) end
    for i = 1, ns.Journal.cap + 10 do ns.Journal:Append("quest-observed", tostring(i), {}) end
    expect({ count("quest-log"), count("quest-xp"), count("auto"), count("route-skip"), count("quest-observed") })
      .to_equal({ 1, 1, 1, 1, ns.Journal.cap })
  end)
end)
