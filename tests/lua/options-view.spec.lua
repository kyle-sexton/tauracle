-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Display/Options.lua
-- loads: addon/Tauracle/Display/OptionsPanel.lua
-- loads: addon/Tauracle/Adapters/OptionsView/AceConfig.lua
-- loads: addon/Tauracle/Features/Quests/Options.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Automation/Options.lua
-- loads: addon/Tauracle/Features/Options/Service.lua

local ns = __addon_ns
local api = ns.ClientApi
api.Now = function() return 1 end
api.InCombat = function() return false end
TauracleJournal, TauracleCharacter = nil, nil
ns.Journal:Init()
local S = ns.Settings
S:Use(ns.SettingsAdapters.Memory.New(), S.CombatDeferred, S.Journaled)
local function last() return TauracleJournal.entries[#TauracleJournal.entries] end

-- AceConfig-3.0 as its documentation describes it: RegisterOptionsTable(appName, options) where options may be a
-- function returning the table (AceConfigRegistry-3.0), AddToBlizOptions(appName, name) returning the panel's frame
-- and category id (AceConfigDialog-3.0), and NotifyChange(appName) asking open dialogs to redraw.
local ace = { tables = {}, panels = {}, notified = 0 }
local libraries = {
  ["AceConfig-3.0"] = { RegisterOptionsTable = function(_, app, options) ace.tables[app] = options end },
  ["AceConfigDialog-3.0"] = { AddToBlizOptions = function(_, app, name)
    ace.panels[#ace.panels + 1] = { app = app, name = name }
    return {}, "category-7"
  end },
  ["AceConfigRegistry-3.0"] = { NotifyChange = function() ace.notified = ace.notified + 1 end },
}
local withAce = true
api.Library = function(name) return withAce and libraries[name] or nil end
local canvas = {}
-- A frame stand-in: every method returns another stand-in.
local function fake() return setmetatable({}, { __index = function() return function() return fake() end end }) end
api.CreateFrame = fake
api.RadioDropdown = fake
api.Global = function() return {} end
api.RegisterOptionsPanel = function(_, name) canvas[#canvas + 1] = name return true end
local opened = {}
api.UseOptionsCategory = function(id) opened[#opened + 1] = id end

local function optionsTable()
  local options = ace.tables.Tauracle
  return type(options) == "function" and options() or options
end
local function button(label)
  for _, a in pairs(optionsTable().args) do if a.type == "execute" and a.name == label then return a end end
end
local function groupNamed(name)
  for _, g in pairs(optionsTable().args) do if g.type == "group" and g.name == name then return g end end
end

describe("The options view model", function()
  it("lists the groups with options in menu order, each option with its label, description and value", function()
    local model = ns.OptionsView.Model(S)
    local names = {}
    for _, g in ipairs(model.groups) do names[#names + 1] = g.name end
    expect(names).to_equal({ "Questing", "Route", "Automation" })
    local pins = model.groups[1].options[1]
    expect(pins.key).to_equal("questPins")
    expect(pins.label).to_equal("Quest pins on the map")
    expect(pins.description).to_equal(S:Option("questPins").description)
    expect(pins.value).to_equal(true)
    expect(pins.status).to_be_nil()
  end)

  it("carries a status line an option was given, such as another addon doing its job", function()
    S:SetStatus("sellJunk", "EnhanceQoL already sells junk")
    local automation = ns.OptionsView.Model(S).groups[3]
    expect(automation.options[2].key).to_equal("sellJunk")
    expect(automation.options[2].status).to_equal("EnhanceQoL already sells junk")
    S:SetStatus("sellJunk", nil)
  end)

  it("offers Reset this group on each group, and Rerun setup, Set up combat again and Reset everything for the whole menu", function()
    local model = ns.OptionsView.Model(S)
    expect(model.groups[2].reset).to_equal({ label = "Reset this group", method = "Reset", arg = "Route" })
    expect(model.actions).to_equal({
      { label = "Rerun setup", method = "RunSetupAgain" },
      { label = "Set up combat again", method = "CombatSetupAgain" },
      { label = "Reset everything", method = "Reset", arg = "all" },
    })
  end)
end)

describe("The AceConfig view", function()
  it("is the one Tauracle entry in the game's AddOns settings when AceConfig loaded, and the canvas stays out", function()
    Tauracle.Options:Register()
    Tauracle.Options:Register()
    expect(#ace.panels).to_equal(1)
    expect(ace.panels[1].name).to_equal("Tauracle")
    expect(#canvas).to_equal(0)
    expect(opened).to_equal({ "category-7" })
  end)

  it("shows a group per menu group, each option as a switch with its description and status line", function()
    local route = groupNamed("Route")
    expect(route.args.routeLine.type).to_equal("toggle")
    expect(route.args.routeLine.name).to_equal("Route line")
    expect(route.args.routeLine.desc).to_equal(S:Option("routeLine").description)
    S:SetStatus("sellJunk", "EnhanceQoL already sells junk")
    local status = groupNamed("Automation").args.sellJunkStatus
    expect(status.type).to_equal("description")
    expect(status.name).to_equal("EnhanceQoL already sells junk")
    S:SetStatus("sellJunk", nil)
    expect(groupNamed("Automation").args.sellJunkStatus).to_be_nil()
  end)

  it("reads and writes each switch through the settings port, journalled, and redraws when a value changes", function()
    local line = groupNamed("Route").args.routeLine
    expect(line.get()).to_equal(true)
    local before = ace.notified
    line.set(nil, false)
    expect(S:Get("routeLine")).to_equal(false)
    expect(last().kind).to_equal("setting")
    expect(last().data).to_equal({ routeLine = false })
    expect(ace.notified > before).to_equal(true)
    expect(groupNamed("Route").args.routeLine.get()).to_equal(false)
  end)

  it("resets one group with Reset this group, and everything with Reset everything (journalled scope=all)", function()
    S:Set("routeArrow", false)
    S:Set("questPins", false)
    groupNamed("Route").args.reset.func()
    expect(S:Get("routeArrow")).to_equal(true)
    expect(S:Get("questPins")).to_equal(false)
    expect(last().data).to_equal({ scope = "Route" })
    button("Reset everything").func()
    expect(S:Get("questPins")).to_equal(true)
    expect(last().data).to_equal({ scope = "all" })
  end)

  it("reruns the setup wizard with Rerun setup", function()
    local reruns = 0
    Tauracle.Options.RunSetupAgain = function() reruns = reruns + 1 end
    button("Rerun setup").func()
    expect(reruns).to_equal(1)
  end)
end)

describe("Without AceConfig", function()
  it("the canvas panel is the one Tauracle entry instead", function()
    withAce = false
    Tauracle.Options.registered = nil
    Tauracle.Onboarding = { modes = { "fast", "safe", "complete" } }
    local panelsBefore = #ace.panels
    Tauracle.Options:Register()
    expect(canvas).to_equal({ "Tauracle" })
    expect(#ace.panels).to_equal(panelsBefore)
  end)
end)
