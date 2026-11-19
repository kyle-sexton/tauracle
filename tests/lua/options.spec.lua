-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Automation.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Quests/Options.lua
-- loads: addon/Tauracle/Features/Gear/Options.lua
-- loads: addon/Tauracle/Features/Training/Options.lua
-- loads: addon/Tauracle/Features/Talents/Options.lua
-- loads: addon/Tauracle/Features/Gathering/Options.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Automation/Options.lua
-- loads: addon/Tauracle/Features/Settings/Options.lua
-- loads: addon/Tauracle/Features/CombatSetup/Options.lua
-- loads: addon/Tauracle/Features/Onboarding/Service.lua
-- loads: addon/Tauracle/Display/Options.lua
-- loads: addon/Tauracle/Display/OptionsPanel.lua
-- loads: addon/Tauracle/Adapters/OptionsView/AceConfig.lua
-- loads: addon/Tauracle/Features/Options/Service.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
api.Now = function() return 1 end
local inCombat = false
api.InCombat = function() return inCombat end
api.After = function(_, fn) fn() end
api.PlayerClassId = function() return 11 end

-- A frame stand-in: any method is a no-op, except text, shown state, check state and scripts.
local function fake()
  local object = { shown = false, scripts = {}, checked = false }
  object.SetText = function(self, text) self.text = text end
  object.Show = function(self) self.shown = true end
  object.Hide = function(self) self.shown = false end
  object.IsShown = function(self) return self.shown end
  object.SetChecked = function(self, on) self.checked = on end
  object.GetChecked = function(self) return self.checked end
  object.SetScript = function(self, name, fn) self.scripts[name] = fn end
  object.CreateFontString = function() return fake() end
  return setmetatable(object, { __index = function() return function() end end })
end
local checks, buttons, dropdowns, registered, opened, closed = {}, {}, {}, {}, 0, 0
api.CreateFrame = function(kind)
  local frame = fake()
  if kind == "CheckButton" then checks[#checks + 1] = frame end
  if kind == "Button" then buttons[#buttons + 1] = frame end
  return frame
end
api.RadioDropdown = function(_, entries, isSelected, onSelect)
  local d = fake()
  d.entries, d.isSelected, d.onSelect = entries, isSelected, onSelect
  dropdowns[#dropdowns + 1] = d
  return d
end
api.RegisterOptionsPanel = function(frame, name) registered[#registered + 1] = { frame = frame, name = name } return true end
api.OpenOptions = function() opened = opened + 1 end
api.CloseOptions = function() closed = closed + 1 end

ns.GeneratedPlan = { plans = {}, defaults = {}, specs = {} }
local wizardOpened = 0
TauracleJournal, TauracleCharacter = nil, nil
ns.Journal:Init()
local Options = Tauracle.Options
local function last() return TauracleJournal.entries[#TauracleJournal.entries] end
-- The option behind each switch, in the order the canvas shows them (menu groups, then definition order).
local keys = {}
for _, g in ipairs(ns.OptionsView.Model(ns.Settings).groups) do
  for _, o in ipairs(g.options) do
    if o.kind == nil then keys[#keys + 1] = o.key end
  end
end
local function buttonNamed(text)
  for _, b in ipairs(buttons) do if b.text == text then return b end end
end

describe("Options panel without AceConfig-3.0", function()
  it("is the canvas, registered in the game's AddOns settings once, under the addon's name", function()
    Options:Register()
    Options:Register()
    expect(#registered).to_equal(1)
    expect(registered[1].name).to_equal("Tauracle")
  end)

  it("shows one switch per option, the goal dropdown with the wizard's three goals, and the data dates", function()
    local panel = registered[1].frame
    panel.scripts.OnShow()
    expect(#checks).to_equal(#keys)
    local switches = 0
    for _, o in ipairs(ns.Settings:Options()) do if o.kind == nil then switches = switches + 1 end end
    expect(#keys).to_equal(switches)
    for i, check in ipairs(checks) do expect(check:GetChecked()).to_equal(ns.Settings:Option(keys[i]).default) end
    expect(#dropdowns).to_equal(2)
    expect(dropdowns[1].entries).to_equal({ { value = "account", label = "All characters" }, { value = "character", label = "This character only" } })
    expect(dropdowns[1].isSelected("account")).to_equal(true)
    for i in ipairs(checks) do expect(ns.OptionsPanel.useAccount[i]:IsShown()).to_equal(false) end
    expect(dropdowns[2].entries).to_equal(Tauracle.Onboarding.modes)
    expect(#dropdowns[2].entries).to_equal(3)
    expect(dropdowns[2].isSelected("fast")).to_equal(true)
    expect(ns.OptionsPanel.dateLine.text).to_equal("Research as of: not in the plan")
    expect(ns.OptionsPanel.refreshLine.text).to_equal("Last refresh: not yet")
  end)

  it("shows the plan's research date and the last refresh when it has them", function()
    ns.Plan:Use({ sourcePriority = {}, researchAsOf = "2026-11-19" })
    ns.GeneratedPlan.refreshedAt = "2026-11-19T04:00:00Z"
    registered[1].frame.scripts.OnShow()
    expect(ns.OptionsPanel.dateLine.text).to_equal("Research as of: 2026-11-19")
    expect(ns.OptionsPanel.refreshLine.text).to_equal("Last refresh: 2026-11-19T04:00:00Z")
  end)
end)

describe("A switch", function()
  it("writes its option through the settings port, which journals setting key=value", function()
    checks[2]:SetChecked(false)
    checks[2].scripts.OnClick(checks[2])
    local name = keys[2]
    expect(ns.Features:IsOn(name)).to_equal(false)
    expect(last().kind).to_equal("setting")
    expect(last().subject).to_equal(name)
    expect(last().data[name]).to_equal(false)
  end)

  it("applies and redraws its slice when combat ends", function()
    local name = keys[1]
    local told = 0
    ns.Features:OnChange(name, function() told = told + 1 end)
    inCombat = true
    checks[1]:SetChecked(false)
    checks[1].scripts.OnClick(checks[1])
    expect(ns.Features:IsOn(name)).to_equal(true)
    expect(told).to_equal(0)
    inCombat = false
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    expect(ns.Features:IsOn(name)).to_equal(false)
    expect(told).to_equal(1)
  end)

  it("shows the saved state when the panel opens again", function()
    registered[1].frame.scripts.OnShow()
    expect(checks[2]:GetChecked()).to_equal(false)
    expect(checks[3]:GetChecked()).to_equal(true)
  end)

  it("at This character only saves an override, marks it (this character) and shows Use account setting, which clears it", function()
    local name, panel = keys[3], ns.OptionsPanel
    dropdowns[1].onSelect("character")
    expect(dropdowns[1].isSelected("character")).to_equal(true)
    checks[3]:SetChecked(false)
    checks[3].scripts.OnClick(checks[3])
    expect(ns.Settings:Overridden(name)).to_equal(true)
    expect(last().data).to_equal({ [name] = false, scope = name, target = "character" })
    expect(panel.labels[3].text).to_equal(ns.Settings:Option(name).label .. " (this character)")
    expect(panel.labels[2].text).to_equal(ns.Settings:Option(keys[2]).label)
    expect(panel.useAccount[3]:IsShown()).to_equal(true)
    expect(panel.useAccount[2]:IsShown()).to_equal(false)
    panel.useAccount[3].scripts.OnClick()
    expect(ns.Settings:Overridden(name)).to_equal(false)
    expect(checks[3]:GetChecked()).to_equal(true)
    expect(panel.useAccount[3]:IsShown()).to_equal(false)
  end)

  it("opens again on All characters", function()
    dropdowns[1].onSelect("character")
    registered[1].frame.scripts.OnShow()
    expect(dropdowns[1].isSelected("account")).to_equal(true)
  end)
end)

describe("The goal dropdown", function()
  it("writes mode and safe, journals it, and leaves the wizard state alone", function()
    dropdowns[2].onSelect("safe")
    expect(TauracleCharacter.mode).to_equal("fast")
    expect(TauracleCharacter.safe).to_equal(true)
    expect(TauracleCharacter.wizardDone).to_be_nil()
    expect(last().kind).to_equal("options")
    expect(last().data.goal).to_equal("safe")
    expect(dropdowns[2].isSelected("safe")).to_equal(true)
    dropdowns[2].onSelect("complete")
    expect(TauracleCharacter.mode).to_equal("complete")
    expect(TauracleCharacter.safe).to_equal(false)
    dropdowns[2].onSelect("fast")
    expect(ns.Plan:Mode()).to_equal("fast")
    expect(ns.Plan:Safe()).to_equal(false)
  end)

  it("tells every slice to redraw", function()
    local name = keys[5]
    local told = 0
    ns.Features:OnChange(name, function() told = told + 1 end)
    dropdowns[2].onSelect("complete")
    expect(told).to_equal(1)
  end)
end)

describe("Rerun setup", function()
  it("clears wizardDone, closes the settings window and opens the wizard", function()
    ns.Plan:SaveChoice(2, "fast", false)
    expect(ns.Plan:WizardDone()).to_equal(true)
    Tauracle.Onboarding.Open = function() wizardOpened = wizardOpened + 1 end
    buttonNamed("Rerun setup").scripts.OnClick()
    expect(TauracleCharacter.wizardDone).to_be_nil()
    expect(closed).to_equal(1)
    expect(wizardOpened).to_equal(1)
    expect(last().data.setup).to_equal("again")
  end)
end)

describe("Reset everything", function()
  it("returns every switch to its default and journals scope=all", function()
    expect(ns.Features:IsOn(keys[2])).to_equal(false)
    buttonNamed("Reset everything").scripts.OnClick()
    expect(ns.Features:IsOn(keys[2])).to_equal(true)
    expect(last().kind).to_equal("setting")
    expect(last().data).to_equal({ scope = "all", target = "account" })
  end)
end)

describe("Opening the panel", function()
  it("opens the game's settings out of combat", function()
    inCombat = true
    Options:Open()
    expect(opened).to_equal(0)
    inCombat = false
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    expect(opened).to_equal(1)
  end)
end)

describe("Set up combat again", function()
  it("closes the settings window, offers the combat setup again and journals it, out of combat", function()
    local offers = {}
    ns.Facade.CombatSetup = { Offer = function(_, reason) offers[#offers + 1] = reason end }
    local closedBefore = closed
    inCombat = true
    buttonNamed("Set up combat again").scripts.OnClick()
    expect(#offers).to_equal(0)
    inCombat = false
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    expect(offers).to_equal({ "again" })
    expect(closed).to_equal(closedBefore + 1)
    expect(last().subject).to_equal("combat-setup")
    expect(last().data.setup).to_equal("again")
  end)
end)
