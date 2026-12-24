-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Bars.lua
-- loads: tests/lua/support/Globals.lua

local ns = __addon_ns
local api = ns.ClientApi

describe("ClientApi side-bar item reads", function()
  it(
    "lists each bag item once with its name, level and use spell, leaving out one whose name has not loaded",
    function()
      local saved = { C_Container, C_Item }
      local bag = { 6948, 4541, 4541, 777 }
      local info = { [6948] = { "Hearthstone", 0 }, [4541] = { "Freshly Baked Bread", 15 } }
      ns.TestGlobals.C_Container = {
        GetContainerNumSlots = function(b) return b == 0 and #bag or 0 end,
        GetContainerItemID = function(_, slot) return bag[slot] end,
      }
      ns.TestGlobals.C_Item = {
        GetItemSpell = function(id) return id == 4541 and "Food" or nil end,
        GetItemInfo = function(id)
          local i = info[id]
          if i then return i[1], nil, nil, nil, i[2] end
        end,
      }
      local list = api.BagUsables()
      ns.TestGlobals.C_Container, ns.TestGlobals.C_Item = saved[1], saved[2]
      expect(list).to_equal({
        { id = 6948, name = "Hearthstone", minLevel = 0 },
        { id = 4541, name = "Freshly Baked Bread", minLevel = 15, spell = "Food" },
      })
    end
  )

  it(
    "lists the journal's collected mounts not hidden, a faction mount's faction named (0 Horde, 1 Alliance)",
    function()
      local saved = C_MountJournal
      local rows = {
        [71] = { "Gray Kodo", 18990, nil, false, true, 0, false, true, 0, false, true },
        [6] = { "Brown Horse", 458, nil, false, false, 0, false, true, 1, false, true },
        [9] = { "Uncollected", 1, nil, false, true, 0, false, false, nil, false, false },
        [10] = { "Hidden", 2, nil, false, true, 0, false, false, nil, true, true },
        [11] = { "Any Faction", 3, nil, false, true, 0, false, false, nil, false, true },
      }
      ns.TestGlobals.C_MountJournal = {
        GetMountIDs = function() return { 71, 6, 9, 10, 11 } end,
        GetMountInfoByID = function(id) return (table.unpack or unpack)(rows[id], 1, 11) end,
        GetMountInfoExtraByID = function(id) return 1, "", "", false, id == 71 and 463 or nil end,
      }
      local list = api.KnownMounts()
      ns.TestGlobals.C_MountJournal = nil
      local none = api.KnownMounts()
      ns.TestGlobals.C_MountJournal = saved
      expect(list).to_equal({
        { id = 71, name = "Gray Kodo", spell = 18990, usable = true, faction = "Horde", type = 463 },
        { id = 6, name = "Brown Horse", spell = 458, usable = false, faction = "Alliance" },
        { id = 11, name = "Any Faction", spell = 3, usable = true },
      })
      expect(none).to_equal({})
    end
  )
end)
