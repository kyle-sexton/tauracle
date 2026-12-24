-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Group.lua
-- loads: addon/Tauracle/Core/ClientApi/Spellbook.lua
-- loads: tests/lua/support/Globals.lua

local ns = __addon_ns
local api = ns.ClientApi

local reported = {}
api.OnError = function(where, message) reported[#reported + 1] = where .. ": " .. message end
ns.TestGlobals.InCombatLockdown = function() return false end

local function lastReport() return reported[#reported] end

describe("Game calls that throw are reported, not dropped", function()
  it("InspectStart is true when NotifyInspect takes, false and reported when it throws", function()
    ns.TestGlobals.CanInspect = function() return true end
    ns.TestGlobals.NotifyInspect = function() end
    expect(api.InspectStart("party1")).to_equal(true)
    ns.TestGlobals.NotifyInspect = function() error("inspect throttled", 0) end
    expect(api.InspectStart("party1")).to_equal(false)
    expect(lastReport()).to_equal("InspectStart: inspect throttled")
  end)

  it("InspectDone reports a ClearInspectPlayer that throws", function()
    ns.TestGlobals.ClearInspectPlayer = function() error("no inspect", 0) end
    api.InspectDone()
    expect(lastReport()).to_equal("InspectDone: no inspect")
  end)

  it("PlaceSaved places a pickup that takes, and is false and reported when the pickup throws", function()
    local cursor, placed = nil, nil
    ns.TestGlobals.HasAction = function(slot) return slot == placed end
    ns.TestGlobals.GetCursorInfo = function() return cursor end
    ns.TestGlobals.PickupMacro = function(name) cursor = name end
    ns.TestGlobals.PlaceAction = function(slot) placed = slot end
    ns.TestGlobals.ClearCursor = function() cursor = nil end
    expect(api.PlaceSaved({ kind = "macro", name = "TAUR_Attack" }, 13)).to_equal(true)
    ns.TestGlobals.PickupMacro = function() error("no such macro", 0) end
    expect(api.PlaceSaved({ kind = "macro", name = "TAUR_Gone" }, 14)).to_equal(false)
    expect(lastReport()).to_equal("PlaceSaved: no such macro")
  end)

  it("SpellBookItems keeps the entries read before an entry throws, and reports it", function()
    local function text(s)
      return { GetText = function() return s end }
    end
    local good = { HasValidData = function() return true end, Button = {}, Name = text("Moonfire") }
    local bad = { HasValidData = function() error("entry released", 0) end }
    local book = {
      PagedSpellsFrame = {
        EnumerateFrames = function()
          local list, i = { good, bad }, 0
          return function()
            i = i + 1
            if list[i] then return i, list[i] end
          end
        end,
      },
    }
    local items = api.SpellBookItems(book)
    expect(#items).to_equal(1)
    expect(items[1].name).to_equal("Moonfire")
    expect(lastReport()).to_equal("SpellBookItems: entry released")
  end)
end)
