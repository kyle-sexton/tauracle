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
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Features/Onboarding/Service.lua
-- loads: addon/Tauracle/Display/OptionsPanel.lua
-- loads: addon/Tauracle/Features/Options/Service.lua

local ns = __addon_ns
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

describe("Options panel", function()
  it("is registered in the game's AddOns settings once, under the addon's name", function()
    Options:Register()
    Options:Register()
    expect(#registered).to_equal(1)
    expect(registered[1].name).to_equal("Tauracle")
  end)

  it("shows one switch per feature, the goal dropdown with the wizard's three goals, and the data dates", function()
    local panel = registered[1].frame
    panel.scripts.OnShow()
    expect(#checks).to_equal(#ns.Features.list)
    for _, check in ipairs(checks) do expect(check:GetChecked()).to_equal(true) end
    expect(#dropdowns).to_equal(1)
    expect(dropdowns[1].entries).to_equal(Tauracle.Onboarding.modes)
    expect(#dropdowns[1].entries).to_equal(3)
    expect(dropdowns[1].isSelected("fast")).to_equal(true)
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
  it("writes TauracleCharacter.features through Features.Set and journals feature=value", function()
    checks[2]:SetChecked(false)
    checks[2].scripts.OnClick(checks[2])
    local name = ns.Features.list[2].name
    expect(TauracleCharacter.features[name]).to_equal(false)
    expect(ns.Features:IsOn(name)).to_equal(false)
    expect(last().kind).to_equal("options")
    expect(last().subject).to_equal(name)
    expect(last().data[name]).to_equal(false)
  end)

  it("redraws its slice out of combat", function()
    local name = ns.Features.list[1].name
    local told = 0
    ns.Features:OnChange(name, function() told = told + 1 end)
    inCombat = true
    checks[1]:SetChecked(false)
    checks[1].scripts.OnClick(checks[1])
    expect(TauracleCharacter.features[name]).to_equal(false)
    expect(told).to_equal(0)
    inCombat = false
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    expect(told).to_equal(1)
  end)

  it("shows the saved state when the panel opens again", function()
    registered[1].frame.scripts.OnShow()
    expect(checks[2]:GetChecked()).to_equal(false)
    expect(checks[3]:GetChecked()).to_equal(true)
  end)
end)

describe("The goal dropdown", function()
  it("writes mode and safe, journals it, and leaves the wizard state alone", function()
    dropdowns[1].onSelect("safe")
    expect(TauracleCharacter.mode).to_equal("fast")
    expect(TauracleCharacter.safe).to_equal(true)
    expect(TauracleCharacter.wizardDone).to_be_nil()
    expect(last().kind).to_equal("options")
    expect(last().data.goal).to_equal("safe")
    expect(dropdowns[1].isSelected("safe")).to_equal(true)
    dropdowns[1].onSelect("complete")
    expect(TauracleCharacter.mode).to_equal("complete")
    expect(TauracleCharacter.safe).to_equal(false)
    dropdowns[1].onSelect("fast")
    expect(ns.Plan:Mode()).to_equal("fast")
    expect(ns.Plan:Safe()).to_equal(false)
  end)

  it("tells every slice to redraw", function()
    local name = ns.Features.list[5].name
    local told = 0
    ns.Features:OnChange(name, function() told = told + 1 end)
    dropdowns[1].onSelect("complete")
    expect(told).to_equal(1)
  end)
end)

describe("Run setup again", function()
  it("clears wizardDone, closes the settings window and opens the wizard", function()
    ns.Plan:SaveChoice(2, "fast", false)
    expect(ns.Plan:WizardDone()).to_equal(true)
    Tauracle.Onboarding.Open = function() wizardOpened = wizardOpened + 1 end
    buttons[1].scripts.OnClick()
    expect(TauracleCharacter.wizardDone).to_be_nil()
    expect(closed).to_equal(1)
    expect(wizardOpened).to_equal(1)
    expect(last().data.setup).to_equal("again")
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
    buttons[2].scripts.OnClick()
    expect(#offers).to_equal(0)
    inCombat = false
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    expect(offers).to_equal({ "again" })
    expect(closed).to_equal(closedBefore + 1)
    expect(last().subject).to_equal("combat-setup")
    expect(last().data.setup).to_equal("again")
  end)
end)
