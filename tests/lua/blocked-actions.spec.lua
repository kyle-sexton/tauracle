-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Group.lua
-- loads: addon/Tauracle/Core/ClientApi/Automation.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Adapters/Settings/AceDB.lua
-- loads: addon/Tauracle/Features/Quests/Options.lua
-- loads: addon/Tauracle/Features/Window/Models.lua
-- loads: tests/lua/support/Globals.lua
-- defer: addon/Tauracle/Core/Bootstrap.lua

local ns = __addon_ns
local api = ns.ClientApi
api.Now = function() return 5 end
api.PlayerName = function() return "Turok" end
api.PlayerClass = function() return "DRUID" end
api.PlayerLevel = function() return 28 end
api.RegisterSlash = function() end
api.Library = function() return nil end
api.AddOnMemoryKB = function() return nil end
ns.SourceAdapters = {}
TauracleCharacter = {}

local inCombat, dead = false, true
ns.TestGlobals.InCombatLockdown = function() return inCombat end
ns.TestGlobals.UnitIsDeadOrGhost = function(unit) return unit == "player" and dead end
ns.TestGlobals.debugstack = function()
  return "Tauracle/Features/Survival/Recorder.lua:390: in main chunk\n" .. string.rep("x", 5000)
end

local registered = {}
api.CreateFrame = function()
  return { RegisterEvent = function(_, e) registered[e] = true end, SetScript = function() end }
end

local function blockedEntries()
  local out = {}
  for _, e in ipairs(TauracleJournal.entries) do
    if e.kind == "blocked-action" then out[#out + 1] = e end
  end
  return out
end

describe("Blocked actions are journaled", function()
  it("registers the four blocked-action events with the rest", function()
    TauracleJournal = nil
    __deferred["addon/Tauracle/Core/Bootstrap.lua"]("Tauracle", ns)
    for _, event in ipairs({
      "ADDON_ACTION_BLOCKED",
      "ADDON_ACTION_FORBIDDEN",
      "MACRO_ACTION_BLOCKED",
      "MACRO_ACTION_FORBIDDEN",
    }) do
      expect(registered[event]).to_equal(true)
    end
  end)

  it("keeps a block raised before the Journal opens and writes it once Tauracle loads", function()
    ns.Events:Dispatch("ADDON_ACTION_FORBIDDEN", "Tauracle", "Frame:RegisterEvent()")
    ns.Events:Dispatch("ADDON_LOADED", "Tauracle")
    local list = blockedEntries()
    expect(#list).to_equal(1)
    expect(list[1].subject).to_equal("ADDON_ACTION_FORBIDDEN")
    expect(list[1].data.addon).to_equal("Tauracle")
    expect(list[1].data.call).to_equal("Frame:RegisterEvent()")
    expect(list[1].data.dead).to_equal(true)
    expect(list[1].data.combat).to_equal(false)
    expect(string.find(list[1].data.stack, "Recorder.lua:390", 1, true) ~= nil).to_equal(true)
    expect(#list[1].data.stack <= 1200).to_equal(true)
    local steps = table.concat(ns.Boot.steps, ",")
    expect(string.find(steps, "blocked:Tauracle:Frame:RegisterEvent()", 1, true) ~= nil).to_equal(true)
  end)

  it("names the Tauracle handlers running when the block arrives, outermost first", function()
    dead, inCombat = false, true
    local nested = api.Protect("PLAYER_ENTERING_WORLD", function()
      api.Protect("QuestItemBar", function() ns.Events:Dispatch("ADDON_ACTION_BLOCKED", "Tauracle", "EditMacro()") end)()
    end)
    nested()
    local list = blockedEntries()
    local e = list[#list]
    expect(e.subject).to_equal("ADDON_ACTION_BLOCKED")
    expect(e.data.handler).to_equal("PLAYER_ENTERING_WORLD>QuestItemBar")
    expect(e.data.before).to_equal("QuestItemBar")
    expect(e.data.combat).to_equal(true)
    expect(e.data.dead).to_equal(false)
  end)

  it("reads a macro block's one argument as the call, with no addon", function()
    ns.Events:Dispatch("MACRO_ACTION_FORBIDDEN", "CastSpellByName()")
    local list = blockedEntries()
    local e = list[#list]
    expect(e.subject).to_equal("MACRO_ACTION_FORBIDDEN")
    expect(e.data.call).to_equal("CastSpellByName()")
    expect(e.data.addon).to_be_nil()
  end)
end)

local calls
local function stub(name)
  ns.TestGlobals[name] = function()
    calls[#calls + 1] = name
    return 1
  end
end

local GUARDED = {
  { "CreateMacro", function() return api.CreateMacro("TAUR_Buff", "/cast Mark of the Wild") end, "CreateMacro" },
  { "EditMacro", function() return api.EditMacro("TAUR_EatDrink", "/use Melon Juice") end, "EditMacro" },
  { "RenameMacro", function() return api.RenameMacro("TAUR_Old", "TAUR_New") end, "EditMacro" },
  { "DeleteMacro", function() return api.DeleteMacro("TAUR_Old") end, "DeleteMacro" },
  { "MoveAction", function() return api.MoveAction(1, 2) end, "PickupAction" },
  { "ClearAction", function() return api.ClearAction(1) end, "PickupAction" },
  { "PlaceMacro", function() return api.PlaceMacro("TAUR_Buff", 2) end, "PickupMacro" },
  { "PlaceSaved", function() return api.PlaceSaved({ kind = "macro", name = "TAUR_Buff" }, 2) end, "PickupMacro" },
  { "SetBinding", function() return api.SetBinding("F", "MACRO TAUR_Buff") end, "SetBindingMacro" },
  { "ClearBinding", function() return api.ClearBinding("F") end, "SetBinding" },
  { "SaveBindings", function() return api.SaveBindings() end, "SaveBindings" },
  { "SetCVar", function() return api.SetCVar("autoLootDefault", "1") end, "C_CVar.SetCVar" },
  { "CloseOptions", function() return api.CloseOptions() end, "SettingsPanel:Hide" },
  { "InspectStart", function() return api.InspectStart("party1") end, "NotifyInspect" },
}

local function world()
  calls = {}
  for _, name in ipairs({
    "CreateMacro",
    "EditMacro",
    "DeleteMacro",
    "SetBindingMacro",
    "SetBinding",
    "SaveBindings",
    "NotifyInspect",
  }) do
    stub(name)
  end
  local slots = { [1] = true }
  ns.TestGlobals.HasAction = function(slot) return slots[slot] == true end
  ns.TestGlobals.PickupAction = function(slot)
    calls[#calls + 1] = "PickupAction"
    slots[slot] = nil
  end
  ns.TestGlobals.PlaceAction = function(slot)
    calls[#calls + 1] = "PlaceAction"
    slots[slot] = true
  end
  ns.TestGlobals.GetCursorInfo = function() return nil end
  ns.TestGlobals.PickupMacro = function()
    calls[#calls + 1] = "PickupMacro"
    ns.TestGlobals.GetCursorInfo = function() return "macro" end
  end
  ns.TestGlobals.ClearCursor = function()
    ns.TestGlobals.GetCursorInfo = function() return nil end
  end
  ns.TestGlobals.GetMacroIndexByName = function(name) return (name == "TAUR_New") and 0 or 121 end
  ns.TestGlobals.GetMacroInfo = function() return "TAUR_Old", nil, "/say hi" end
  ns.TestGlobals.GetBindingAction = function() return "" end
  ns.TestGlobals.GetCurrentBindingSet = function() return 1 end
  ns.TestGlobals.C_CVar = { SetCVar = function() calls[#calls + 1] = "C_CVar.SetCVar" end }
  ns.TestGlobals.SettingsPanel =
    { IsShown = function() return true end, Hide = function() calls[#calls + 1] = "SettingsPanel:Hide" end }
  ns.TestGlobals.CanInspect = function() return true end
  ns.TestGlobals.InspectFrame = nil
end

local function called(name)
  for _, c in ipairs(calls) do
    if c == name then return true end
  end
  return false
end

describe("Acting ClientApi calls stay out of combat", function()
  for _, row in ipairs(GUARDED) do
    it(row[1] .. " returns false in combat without calling " .. row[3] .. ", and calls it out of combat", function()
      world()
      inCombat = true
      expect(row[2]()).to_equal(false)
      expect(called(row[3])).to_equal(false)
      world()
      inCombat = false
      row[2]()
      expect(called(row[3])).to_equal(true)
    end)
  end
end)
