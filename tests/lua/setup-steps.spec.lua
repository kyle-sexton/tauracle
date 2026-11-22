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
-- loads: addon/Tauracle/Features/Onboarding/Service.lua
-- loads: addon/Tauracle/Features/Quests/Options.lua
-- loads: addon/Tauracle/Features/Gear/Options.lua
-- loads: addon/Tauracle/Features/Training/Options.lua
-- loads: addon/Tauracle/Features/Talents/Options.lua
-- loads: addon/Tauracle/Features/Gathering/Options.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Automation/Options.lua
-- loads: addon/Tauracle/Features/Settings/Options.lua
-- loads: addon/Tauracle/Features/CombatSetup/Options.lua

-- Service.lua loads before the Options files here, as Onboarding loads before CombatSetup's options in the TOC:
-- the steps must come from the options defined when the wizard opens, not when the file loads.
local ns = __addon_ns
local api = ns.ClientApi
api.Now = function() return 1 end
api.InCombat = function() return false end
api.After = function(_, fn) fn() end
api.PlayerClassId = function() return 11 end
api.PlayerClass = function() return "DRUID" end
api.PlayerClassName = function() return "Druid" end
api.TalentTabs = function() return { { name = "Balance", points = 0, raw = "r1" }, { name = "Feral Combat", points = 3, raw = "r2" } } end

ns.GeneratedPlan = {
  plans = {}, defaults = { [11] = 2 },
  specs = { [11] = { [1] = { name = "Balance", tab = 1, primaryForTab = true }, [2] = { name = "Feral (Damage)", tab = 2, primaryForTab = true } } },
}

local opened
ns.Wizard = { Show = function(_, model, flow, onFinish) opened = { model = model, flow = flow, finish = onFinish } end }

-- Every group in menu order (Kernel/Settings.lua GROUPS), with Combat, the per-character combat setup, last.
local ALL_STEPS = { "goal", "spec", "Questing", "Route", "Gear", "Training and Talents", "Gathering", "Map: towns and services", "Automation", "Display",
  "Combat" }
local ALL_STEPS_TEXT = "goal,spec,Questing,Route,Gear,Training and Talents,Gathering,Map: towns and services,Automation,Display,Combat"

local account
local function character(shared)
  account = shared or {}
  ns.Settings:Use(ns.SettingsAdapters.Memory.New(account), ns.Settings.CombatDeferred, ns.Settings.Journaled)
  TauracleJournal, TauracleCharacter = nil, nil
  ns.Journal:Init()
  ns.Facade.Onboarding:Open()
  return opened.flow
end
local function wizardEntry()
  for i = #TauracleJournal.entries, 1, -1 do
    local e = TauracleJournal.entries[i]
    if e.kind == "wizard" then return e end
  end
end
local function walk(flow)
  local ids = { flow:Current().id }
  while not flow:Next() do ids[#ids + 1] = flow:Current().id end
  return ids
end
local function option(step, key)
  for _, o in ipairs(step.options) do if o.key == key then return o end end
end
local function goTo(flow, id)
  while flow:Current().id ~= id do
    if flow:Next() then error("finished before reaching step " .. id) end
  end
  return flow:Current()
end

describe("Setup steps on a first character", function()
  it("walks goal, spec, one step per option group, then combat setup, and Next on the last step finishes", function()
    local flow = character()
    local first = flow:Current()
    expect(first.id).to_equal("goal")
    expect(first.number).to_equal(1)
    expect(first.count).to_equal(11)
    expect(first.first).to_equal(true)
    expect(walk(flow)).to_equal(ALL_STEPS)
  end)

  it("shows each option's label, description and the value recommended for the chosen goal", function()
    local flow = character()
    flow:SetGoal("complete")
    local route = goTo(flow, "Route")
    expect(route.kind).to_equal("group")
    expect(#route.options).to_equal(10)
    expect(route.options[1]).to_equal({ key = "routeLine", label = "Route line",
      description = "Shows the next step of the leveling route in a line on screen.", value = false, recommended = false })
  end)

  it("lists switches only: the hidden-resource and ignored-spell lists are not steps' to replace", function()
    local flow = character()
    local gathering = goTo(flow, "Gathering")
    expect(option(gathering, "gathering.ignored")).to_be_nil()
    expect(option(gathering, "gatherOre").label).to_equal("Ore")
  end)

  it("keeps an edit through Back and Next, and through a goal change, while unedited values follow the goal", function()
    local flow = character()
    flow:SetGoal("complete")
    expect(option(goTo(flow, "Gathering"), "gatheringPins").value).to_equal(true)
    flow:SetValue("gatherOre", false)
    flow:Back()
    expect(flow:Current().id).to_equal("Training and Talents")
    flow:Next()
    expect(option(flow:Current(), "gatherOre").value).to_equal(false)
    while flow:Current().id ~= "goal" do flow:Back() end
    flow:SetGoal("fast")
    local gathering = goTo(flow, "Gathering")
    expect(option(gathering, "gatherOre").value).to_equal(false)
    expect(option(gathering, "gatheringPins").value).to_equal(false)
    expect(option(gathering, "gatheringPins").recommended).to_equal(false)
  end)

  it("finishing writes the values recommended for the complete goal to the account", function()
    local flow = character()
    flow:SetGoal("complete")
    walk(flow)
    opened.finish(flow:Result())
    expect(account.routeLine).to_equal(false)
    expect(account.routeArrow).to_equal(false)
    expect(account.questTrivial).to_equal(true)
    expect(account.questRepeatable).to_equal(true)
    expect(ns.Settings:Get("routeLine")).to_equal(false)
    expect(ns.Plan:Goal()).to_equal("complete")
    expect(ns.Plan:WizardDone()).to_equal(true)
  end)

  it("writes only the values that change, so a finish journals no setting it leaves as it was", function()
    local flow = character()
    flow:SetGoal("fast")
    walk(flow)
    opened.finish(flow:Result())
    expect(account.routeLine).to_be_nil()
    expect(account.gatheringPins).to_equal(false)
    expect(wizardEntry().data.written).to_equal(5)
  end)

  it("a skipped group keeps its values; a walked group gets the recommended ones", function()
    local flow = character({ questGroup = true })
    flow:SetKeep(false)
    flow:SetGoal("fast")
    goTo(flow, "Questing")
    expect(flow:Skip()).to_equal(false)
    expect(flow:Current().id).to_equal("Route")
    walk(flow)
    opened.finish(flow:Result())
    expect(ns.Settings:Get("questGroup")).to_equal(true)
    expect(ns.Settings:Get("gatheringPins")).to_equal(false)
    expect(wizardEntry().data.skipped).to_equal("Questing")
  end)

  it("a group skipped, then reached again with Back and Next, is no longer skipped", function()
    local flow = character({ questGroup = true })
    flow:SetKeep(false)
    flow:SetGoal("fast")
    goTo(flow, "Questing")
    flow:Skip()
    flow:Back()
    walk(flow)
    opened.finish(flow:Result())
    expect(ns.Settings:Get("questGroup")).to_equal(false)
    expect(wizardEntry().data.skipped).to_equal("")
  end)

  it("Skip on the goal step keeps the saved goal", function()
    local flow = character()
    flow:SetGoal("complete")
    flow:Skip()
    walk(flow)
    opened.finish(flow:Result())
    expect(ns.Plan:Goal()).to_equal("fast")
    expect(account.routeLine).to_be_nil()
    expect(wizardEntry().data.skipped).to_equal("goal")
  end)

  it("writes a per-character option to this character, not the account", function()
    local flow = character()
    goTo(flow, "Combat")
    flow:SetValue("comboHint", false)
    walk(flow)
    opened.finish(flow:Result())
    expect(account.comboHint).to_be_nil()
    expect(ns.Settings:Get("comboHint")).to_equal(false)
    expect(ns.Settings:Overridden("comboHint")).to_equal(true)
  end)

  it("journals a wizard entry with every step, done=true, the skipped and kept groups and the choice", function()
    local flow = character()
    flow:SetSpec(1)
    goTo(flow, "Gear")
    flow:Skip()
    walk(flow)
    opened.finish(flow:Result())
    local e = wizardEntry()
    expect(e.subject).to_equal("DRUID")
    expect(e.data.steps).to_equal(ALL_STEPS_TEXT)
    expect(e.data.done).to_equal(true)
    expect(e.data.skipped).to_equal("Gear")
    expect(e.data.kept).to_equal("")
    expect(e.data.spec).to_equal(1)
    expect(e.data.specName).to_equal("Balance")
    expect(e.data.mode).to_equal("fast")
    expect(e.data.tab2).to_equal("Feral Combat:3")
  end)
end)

describe("Setup steps on a second character of the account", function()
  local shared = {}

  it("a first character's finish marks the account as set up, even when it changed no value", function()
    local flow = character(shared)
    expect(flow:Current().canKeep).to_equal(false)
    expect(ns.Settings:AccountSetUp()).to_equal(false)
    while not flow:Skip() do end
    opened.finish(flow:Result())
    expect(wizardEntry().data.written).to_equal(0)
    expect(ns.Settings:AccountSetUp()).to_equal(true)
  end)

  it("keeps the account's settings by default: only goal, spec and combat setup are asked", function()
    shared.questTrivial = true
    local flow = character(shared)
    flow:Next()
    local spec = flow:Current()
    expect(spec.canKeep).to_equal(true)
    expect(spec.keep).to_equal(true)
    expect(spec.count).to_equal(3)
    flow:Next()
    expect(flow:Current().id).to_equal("Combat")
    expect(flow:Current().last).to_equal(true)
    expect(flow:Next()).to_equal(true)
    opened.finish(flow:Result())
    expect(shared.questTrivial).to_equal(true)
    local e = wizardEntry()
    expect(e.data.steps).to_equal(ALL_STEPS_TEXT)
    expect(e.data.kept).to_equal("Questing,Route,Gear,Training and Talents,Gathering,Map: towns and services,Automation,Display")
    expect(e.data.done).to_equal(true)
    expect(e.data.written).to_equal(0)
  end)

  it("one click opens the groups again, with the values recommended for the goal", function()
    local flow = character(shared)
    flow:Next()
    flow:SetKeep(false)
    expect(flow:Current().count).to_equal(11)
    flow:Next()
    expect(flow:Current().id).to_equal("Questing")
    expect(option(flow:Current(), "questTrivial").value).to_equal(false)
  end)
end)
