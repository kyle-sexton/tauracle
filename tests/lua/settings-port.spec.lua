-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua

local ns = __addon_ns
local api = ns.ClientApi
api.Now = function() return 1 end
local inCombat = false
api.InCombat = function() return inCombat end

TauracleJournal = nil
ns.Journal:Init()
local function last() return TauracleJournal.entries[#TauracleJournal.entries] end
local function count() return #TauracleJournal.entries end

local S = ns.Settings
local function option(key, group, default)
  return { key = key, group = group, label = key .. " label", description = key .. " does one thing.", default = default,
    recommended = { fast = default, safe = default, complete = not default } }
end
S:Define(option("pins", "Questing", true))
S:Define(option("line", "Route", true))
S:Define(option("arrow", "Route", true))
S:Define(option("sell", "Automation", false))

local memory = ns.SettingsAdapters.Memory.New()
S:Use(memory, S.CombatDeferred, S.Journaled)

local function errorOf(fn)
  local ok, err = pcall(fn)
  return (not ok) and tostring(err) or nil
end

describe("The settings port", function()
  it("answers each option's default until it is set", function()
    expect(S:Get("pins")).to_equal(true)
    expect(S:Get("sell")).to_equal(false)
  end)

  it("refuses an unknown key, a second definition and an option missing a field", function()
    expect(errorOf(function() S:Get("nope") end) ~= nil).to_equal(true)
    expect(errorOf(function() S:Set("nope", true) end) ~= nil).to_equal(true)
    expect(errorOf(function() S:Define(option("pins", "Questing", true)) end) ~= nil).to_equal(true)
    expect(errorOf(function() S:Define({ key = "bare", group = "Questing", label = "Bare", default = true }) end) ~= nil).to_equal(true)
    expect(errorOf(function() S:Define(option("odd", "Nowhere", true)) end) ~= nil).to_equal(true)
  end)

  it("saves a set value in the adapter and tells the key's listeners", function()
    local told = {}
    S:OnChange("line", function() told[#told + 1] = S:Get("line") end)
    S:Set("line", false)
    expect(S:Get("line")).to_equal(false)
    expect(memory:Read("line")).to_equal(false)
    expect(told).to_equal({ false })
  end)

  it("lists the groups that have options, in the menu's order, and each group's options in definition order", function()
    expect(S:Groups()).to_equal({ "Questing", "Route", "Automation" })
    local keys = {}
    for _, o in ipairs(S:Options("Route")) do keys[#keys + 1] = o.key end
    expect(keys).to_equal({ "line", "arrow" })
    expect(#S:Options()).to_equal(4)
  end)
end)

describe("Journaled", function()
  it("appends one setting entry per change, with the key and its new value", function()
    local before = count()
    S:Set("sell", true)
    expect(count()).to_equal(before + 1)
    expect(last().kind).to_equal("setting")
    expect(last().subject).to_equal("sell")
    expect(last().data).to_equal({ sell = true })
  end)
end)

describe("CombatDeferred", function()
  it("holds a write made in combat, unjournalled and unheard, until combat ends", function()
    local told = 0
    S:OnChange("arrow", function() told = told + 1 end)
    local before = count()
    inCombat = true
    S:Set("arrow", false)
    expect(S:Get("arrow")).to_equal(true)
    expect(told).to_equal(0)
    expect(count()).to_equal(before)
    inCombat = false
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    expect(S:Get("arrow")).to_equal(false)
    expect(told).to_equal(1)
    expect(last().subject).to_equal("arrow")
  end)

  it("holds a reset made in combat the same way", function()
    inCombat = true
    S:Reset("arrow")
    expect(S:Get("arrow")).to_equal(false)
    inCombat = false
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    expect(S:Get("arrow")).to_equal(true)
  end)
end)

describe("Reset", function()
  it("of a group returns only that group's options to their defaults, journals scope=<group> once and tells each key", function()
    S:Set("line", false)
    S:Set("arrow", false)
    S:Set("pins", false)
    local told = {}
    S:OnChange("arrow", function() told[#told + 1] = "arrow" end)
    local before = count()
    S:Reset("Route")
    expect(S:Get("line")).to_equal(true)
    expect(S:Get("arrow")).to_equal(true)
    expect(S:Get("pins")).to_equal(false)
    expect(count()).to_equal(before + 1)
    expect(last().subject).to_equal("Route")
    expect(last().data).to_equal({ scope = "Route" })
    expect(told).to_equal({ "arrow" })
  end)

  it("of one key returns only that key to its default", function()
    S:Set("line", false)
    S:Reset("pins")
    expect(S:Get("pins")).to_equal(true)
    expect(S:Get("line")).to_equal(false)
    expect(last().data).to_equal({ scope = "pins" })
  end)

  it("of all returns every option to its default and journals scope=all", function()
    S:Set("sell", true)
    S:Reset("all")
    expect(S:Get("line")).to_equal(true)
    expect(S:Get("sell")).to_equal(false)
    expect(last().kind).to_equal("setting")
    expect(last().data).to_equal({ scope = "all" })
  end)

  it("refuses a scope that is no key, group or all", function()
    expect(errorOf(function() S:Reset("Elsewhere") end) ~= nil).to_equal(true)
  end)
end)

describe("Status", function()
  it("is nil until a slice sets one, and clears with nil", function()
    expect(S:Status("sell")).to_be_nil()
    S:SetStatus("sell", "EnhanceQoL already sells junk")
    expect(S:Status("sell")).to_equal("EnhanceQoL already sells junk")
    S:SetStatus("sell", nil)
    expect(S:Status("sell")).to_be_nil()
  end)
end)

describe("Migration of TauracleCharacter.features", function()
  local function fresh()
    local store = ns.SettingsAdapters.Memory.New()
    S:Use(store, S.CombatDeferred, S.Journaled)
    return store
  end

  it("moves each saved switch into the store on the first run and keeps the old table", function()
    fresh()
    local character = { features = { pins = false, sell = true, retired = false } }
    local before = count()
    expect(S:Migrate(character)).to_equal(2)
    expect(S:Get("pins")).to_equal(false)
    expect(S:Get("sell")).to_equal(true)
    expect(character.features).to_equal({ pins = false, sell = true, retired = false })
    expect(count()).to_equal(before)
  end)

  it("does nothing on a re-run, so a later change is never overwritten by the old table", function()
    fresh()
    local character = { features = { pins = false } }
    S:Migrate(character)
    S:Set("pins", true)
    expect(S:Migrate(character)).to_equal(0)
    expect(S:Get("pins")).to_equal(true)
  end)

  it("does nothing on a re-run after Reset everything, so the reset holds", function()
    fresh()
    local character = { features = { pins = false } }
    S:Migrate(character)
    S:Reset("all")
    S:Migrate(character)
    expect(S:Get("pins")).to_equal(true)
  end)

  it("marks a character with no saved switches as migrated too", function()
    fresh()
    local character = {}
    expect(S:Migrate(character)).to_equal(0)
    character.features = { pins = false }
    expect(S:Migrate(character)).to_equal(0)
    expect(S:Get("pins")).to_equal(true)
  end)
end)
