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
local hint = option("hint", "Combat", true)
hint.perCharacter = true
S:Define(hint)

local memory = ns.SettingsAdapters.Memory.New()
S:Use(memory, S.CombatDeferred, S.Journaled)

local function errorOf(fn)
  local ok, err = pcall(fn)
  return (not ok) and tostring(err) or nil
end

-- Two characters on one account: each adapter holds its own overrides over the one shared account table.
local function account()
  local values = {}
  local turok, sarkus = ns.SettingsAdapters.Memory.New(values), ns.SettingsAdapters.Memory.New(values)
  local function as(store) S:Use(store, S.CombatDeferred, S.Journaled) end
  as(turok)
  return turok, sarkus, as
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

  it("saves a set value for the account and tells the key's listeners", function()
    local told = {}
    S:OnChange("line", function() told[#told + 1] = S:Get("line") end)
    S:Set("line", false)
    expect(S:Get("line")).to_equal(false)
    expect(memory:Read("line", "account")).to_equal(false)
    expect(memory:Read("line", "character")).to_be_nil()
    expect(told).to_equal({ false })
  end)

  it("lists the groups that have options, in the menu's order, and each group's options in definition order", function()
    expect(S:Groups()).to_equal({ "Questing", "Route", "Combat", "Automation" })
    local keys = {}
    for _, o in ipairs(S:Options("Route")) do keys[#keys + 1] = o.key end
    expect(keys).to_equal({ "line", "arrow" })
    expect(#S:Options()).to_equal(5)
  end)
end)

describe("Account values and character overrides", function()
  it("resolve to this character's override, else the account value, else the default", function()
    account()
    expect(S:Get("pins")).to_equal(true)
    S:Set("pins", false)
    expect(S:Get("pins")).to_equal(false)
    S:Set("pins", true, "character")
    expect(S:Get("pins")).to_equal(true)
    S:ClearOverride("pins")
    expect(S:Get("pins")).to_equal(false)
  end)

  it("read one layer with Value: the account's value or the default, beside this character's resolved value", function()
    account()
    expect(S:Value("pins", "account")).to_equal(true)
    S:Set("pins", false, "character")
    expect(S:Value("pins", "account")).to_equal(true)
    expect(S:Value("pins", "character")).to_equal(false)
    S:Set("pins", false)
    S:ClearOverride("pins")
    expect(S:Value("pins", "account")).to_equal(false)
    expect(S:Value("pins", "character")).to_equal(false)
  end)

  it("write to the account by default, so a second character on the account reads the change", function()
    local _, sarkus, as = account()
    S:Set("sell", true)
    as(sarkus)
    expect(S:Get("sell")).to_equal(true)
    expect(S:Overridden("sell")).to_equal(false)
  end)

  it("hide the account value only on the character that set the override", function()
    local turok, sarkus, as = account()
    S:Set("line", false)
    S:Set("line", true, "character")
    expect(S:Overridden("line")).to_equal(true)
    as(sarkus)
    expect(S:Get("line")).to_equal(false)
    expect(S:Overridden("line")).to_equal(false)
    as(turok)
    expect(S:Get("line")).to_equal(true)
  end)

  it("write a perCharacter option to this character unless told otherwise, journalled target=character", function()
    local _, sarkus, as = account()
    S:Set("hint", false)
    expect(S:Get("hint")).to_equal(false)
    expect(S:Overridden("hint")).to_equal(true)
    expect(last().data).to_equal({ hint = false, scope = "hint", target = "character" })
    S:Set("hint", false, "account")
    expect(last().data).to_equal({ hint = false, scope = "hint", target = "account" })
    as(sarkus)
    expect(S:Get("hint")).to_equal(false)
  end)

  it("refuse a write to a target that is neither the account nor the character", function()
    account()
    expect(errorOf(function() S:Set("pins", false, "realm") end) ~= nil).to_equal(true)
    expect(S:Get("pins")).to_equal(true)
  end)

  it("clear one override with ClearOverride, journalled scope=<key> target=character, leaving the account value", function()
    account()
    S:Set("pins", false)
    S:Set("pins", true, "character")
    S:ClearOverride("pins")
    expect(S:Overridden("pins")).to_equal(false)
    expect(S:Get("pins")).to_equal(false)
    expect(last().kind).to_equal("setting")
    expect(last().subject).to_equal("pins")
    expect(last().data).to_equal({ scope = "pins", target = "character" })
  end)

  it("tell listeners when the value this character sees changes, from either layer, and only then", function()
    account()
    local told = 0
    S:OnChange("arrow", function() told = told + 1 end)
    S:Set("arrow", false, "character")
    expect(told).to_equal(1)
    S:Set("arrow", false)
    expect(told).to_equal(1)
    S:ClearOverride("arrow")
    expect(told).to_equal(1)
    S:Set("arrow", true)
    expect(told).to_equal(2)
  end)
end)

describe("Journaled", function()
  it("appends one setting entry per change, with the key, its new value and target=account", function()
    S:Use(memory, S.CombatDeferred, S.Journaled)
    local before = count()
    S:Set("sell", true)
    expect(count()).to_equal(before + 1)
    expect(last().kind).to_equal("setting")
    expect(last().subject).to_equal("sell")
    expect(last().data).to_equal({ sell = true, scope = "sell", target = "account" })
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

  it("keeps a held write's target", function()
    inCombat = true
    S:Set("arrow", true, "character")
    inCombat = false
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    expect(memory:Read("arrow", "character")).to_equal(true)
    expect(memory:Read("arrow", "account")).to_equal(false)
    S:ClearOverride("arrow")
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
    expect(last().data).to_equal({ scope = "Route", target = "account" })
    expect(told).to_equal({ "arrow" })
  end)

  it("of one key returns only that key to its default", function()
    S:Set("line", false)
    S:Reset("pins")
    expect(S:Get("pins")).to_equal(true)
    expect(S:Get("line")).to_equal(false)
    expect(last().data).to_equal({ scope = "pins", target = "account" })
  end)

  it("of all returns every option to its default and journals scope=all", function()
    S:Set("sell", true)
    S:Reset("all")
    expect(S:Get("line")).to_equal(true)
    expect(S:Get("sell")).to_equal(false)
    expect(last().kind).to_equal("setting")
    expect(last().data).to_equal({ scope = "all", target = "account" })
  end)

  it("for the account clears account values and leaves this character's overrides", function()
    account()
    S:Set("line", false)
    S:Set("pins", false, "character")
    S:Reset("all")
    expect(S:Get("line")).to_equal(true)
    expect(S:Get("pins")).to_equal(false)
    expect(S:Overridden("pins")).to_equal(true)
  end)

  it("for this character clears only this character's overrides, journalled target=character", function()
    local _, sarkus, as = account()
    S:Set("line", false)
    S:Set("arrow", false, "character")
    S:Set("pins", false, "character")
    S:Reset("Route", "character")
    expect(S:Overridden("arrow")).to_equal(false)
    expect(S:Overridden("pins")).to_equal(true)
    expect(S:Get("line")).to_equal(false)
    expect(last().data).to_equal({ scope = "Route", target = "character" })
    S:Reset("all", "character")
    expect(S:Overridden("pins")).to_equal(false)
    expect(S:Get("pins")).to_equal(true)
    as(sarkus)
    expect(S:Get("line")).to_equal(false)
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
  it("seeds the account from the first character's switches and keeps the old table", function()
    local _, sarkus, as = account()
    local turokSaved = { features = { pins = false, sell = true, retired = false } }
    local before = count()
    expect(S:Migrate(turokSaved)).to_equal(2)
    expect(S:Get("pins")).to_equal(false)
    expect(S:Overridden("pins")).to_equal(false)
    expect(turokSaved.features).to_equal({ pins = false, sell = true, retired = false })
    expect(count()).to_equal(before)
    as(sarkus)
    expect(S:Get("pins")).to_equal(false)
    expect(S:Get("sell")).to_equal(true)
  end)

  it("keeps a later character's one differing switch as its override and reads the rest from the account", function()
    local turok, sarkus, as = account()
    S:Migrate({ features = { pins = false, sell = true } })
    as(sarkus)
    expect(S:Migrate({ features = { pins = false, sell = false, line = true } })).to_equal(1)
    expect(S:Overridden("sell")).to_equal(true)
    expect(S:Get("sell")).to_equal(false)
    expect(S:Overridden("pins")).to_equal(false)
    expect(S:Overridden("line")).to_equal(false)
    as(turok)
    expect(S:Get("sell")).to_equal(true)
  end)

  it("does nothing on a re-run, so a later change or reset is never overwritten by the old table", function()
    local _, sarkus, as = account()
    local turokSaved = { features = { pins = false } }
    S:Migrate(turokSaved)
    S:Set("pins", true)
    expect(S:Migrate(turokSaved)).to_equal(0)
    expect(S:Get("pins")).to_equal(true)
    as(sarkus)
    local sarkusSaved = { features = { line = false } }
    S:Migrate(sarkusSaved)
    S:Reset("all", "character")
    expect(S:Migrate(sarkusSaved)).to_equal(0)
    expect(S:Get("line")).to_equal(true)
  end)

  it("counts a first character with no saved switches as the one that seeded the account", function()
    local _, sarkus, as = account()
    expect(S:Migrate({})).to_equal(0)
    as(sarkus)
    expect(S:Migrate({ features = { pins = false } })).to_equal(1)
    expect(S:Overridden("pins")).to_equal(true)
  end)

  it("moves a character marked by the per-character store again, since that store is gone", function()
    account()
    expect(S:Migrate({ settingsMigrated = 1, features = { pins = false } })).to_equal(1)
    expect(S:Get("pins")).to_equal(false)
  end)
end)
