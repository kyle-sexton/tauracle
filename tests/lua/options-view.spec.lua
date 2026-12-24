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
S:Define({
  key = "boundHint",
  group = "Display",
  label = "Bound hint",
  description = "A hint bound to the character.",
  default = true,
  perCharacter = true,
  recommended = { fast = true, safe = true, complete = true },
})
local memory = ns.SettingsAdapters.Memory.New()
S:Use(memory, S.CombatDeferred, S.Journaled)
local function last() return TauracleJournal.entries[#TauracleJournal.entries] end

local ace = { tables = {}, panels = {}, notified = 0, hooks = {}, tooltipHooks = {} }
local tooltip = {
  HookScript = function(_, script, fn) ace.tooltipHooks[script] = fn end,
  GetOwner = function(self) return self.owner end,
  Hide = function(self) self.hidden = true end,
}
local libraries = {
  ["AceConfig-3.0"] = { RegisterOptionsTable = function(_, app, options) ace.tables[app] = options end },
  ["AceConfigDialog-3.0"] = {
    tooltip = tooltip,
    AddToBlizOptions = function(_, app, name)
      ace.panels[#ace.panels + 1] = { app = app, name = name }
      return { HookScript = function(_, script, fn) ace.hooks[script] = fn end }, "category-7"
    end,
  },
  ["AceConfigRegistry-3.0"] = { NotifyChange = function() ace.notified = ace.notified + 1 end },
}
local withAce = true
api.Library = function(name) return withAce and libraries[name] or nil end
local canvas = {}
local function fake()
  return setmetatable({}, {
    __index = function()
      return function() return fake() end
    end,
  })
end
api.CreateFrame = fake
api.RadioDropdown = fake
api.Global = function() return {} end
api.RegisterOptionsPanel = function(_, name)
  canvas[#canvas + 1] = name
  return true
end
local opened = {}
api.UseOptionsCategory = function(id) opened[#opened + 1] = id end

local function optionsTable()
  local options = ace.tables.Tauracle
  return type(options) == "function" and options() or options
end
local function button(label)
  for _, a in pairs(optionsTable().args) do
    if a.type == "execute" and a.name == label then return a end
  end
end
local function groupNamed(name)
  for _, g in pairs(optionsTable().args) do
    if g.type == "group" and g.name == name then return g end
  end
end
local function changeFor(target) optionsTable().args.target.set(nil, target) end
local function routeArrow() return groupNamed("Route").args.routeArrow end

describe("The options view model", function()
  it("lists the groups with options in menu order, each option with its label, description and value", function()
    local model = ns.OptionsView.Model(S)
    local names = {}
    for _, g in ipairs(model.groups) do
      names[#names + 1] = g.name
    end
    expect(names).to_equal({ "Questing", "Route", "Map: towns and services", "Automation", "Display" })
    local pins = model.groups[1].options[1]
    expect(pins.key).to_equal("questPins")
    expect(pins.label).to_equal("Quest pins on the map")
    expect(pins.description).to_equal(S:Option("questPins").description)
    expect(pins.value).to_equal(true)
    expect(pins.status).to_be_nil()
  end)

  it(
    "lists an option with a shown() test only while it says so (a macro's key for a plan that has the macro)",
    function()
      local show = true
      S:Define({
        key = "shownHint",
        group = "Display",
        label = "Shown hint",
        description = "Listed while shown() is true.",
        default = true,
        shown = function() return show end,
        recommended = { fast = true, safe = true, complete = true },
      })
      local function listed()
        for _, g in ipairs(ns.OptionsView.Model(S).groups) do
          for _, o in ipairs(g.options) do
            if o.key == "shownHint" then return true end
          end
        end
        return false
      end
      expect(listed()).to_equal(true)
      show = false
      expect(listed()).to_equal(false)
    end
  )

  it("opens on Change settings for: All characters, offering This character only", function()
    local target = ns.OptionsView.Model(S).target
    expect(target.label).to_equal("Change settings for")
    expect(target.value).to_equal("account")
    expect(target.choices).to_equal({
      { value = "account", label = "All characters" },
      { value = "character", label = "This character only" },
    })
    expect(ns.OptionsView.Model(S, "character").target.value).to_equal("character")
  end)

  it("at All characters shows the account value of an option this character overrides, unmarked", function()
    S:Set("routeArrow", false, "character")
    local arrow = ns.OptionsView.Model(S, "account").groups[2].options[2]
    expect(arrow.key).to_equal("routeArrow")
    expect(arrow.value).to_equal(true)
    expect(arrow.note).to_be_nil()
    expect(arrow.useAccount).to_be_nil()
    S:ClearOverride("routeArrow")
  end)

  it(
    "at This character only marks only an option this character overrides, with (this character) and Use account setting",
    function()
      S:Set("routeArrow", false, "character")
      local route = ns.OptionsView.Model(S, "character").groups[2]
      local line, arrow = route.options[1], route.options[2]
      expect(arrow.key).to_equal("routeArrow")
      expect(arrow.value).to_equal(false)
      expect(arrow.note).to_equal("(this character)")
      expect(arrow.useAccount).to_equal({ label = "Use account setting", method = "UseAccount", arg = "routeArrow" })
      expect(line.note).to_be_nil()
      expect(line.useAccount).to_be_nil()
      S:ClearOverride("routeArrow")
      expect(ns.OptionsView.Model(S, "character").groups[2].options[2].note).to_be_nil()
    end
  )

  it("carries a status line an option was given, such as another addon doing its job", function()
    S:SetStatus("sellJunk", "EnhanceQoL already sells junk")
    local automation = ns.OptionsView.Model(S).groups[4]
    local junk
    for _, o in ipairs(automation.options) do
      if o.key == "sellJunk" then junk = o end
    end
    expect(junk.status).to_equal("EnhanceQoL already sells junk")
    expect(automation.options[1].status).to_be_nil()
    S:SetStatus("sellJunk", nil)
  end)

  it(
    "offers Reset this group on each group, and Rerun setup, Set up combat again and Reset everything for the whole menu",
    function()
      local model = ns.OptionsView.Model(S)
      expect(model.groups[2].reset).to_equal({ label = "Reset this group", method = "Reset", arg = "Route" })
      expect(model.actions).to_equal({
        { label = "Rerun setup", method = "RunSetupAgain" },
        { label = "Set up combat again", method = "CombatSetupAgain" },
        { label = "Reset everything", method = "Reset", arg = "all" },
      })
    end
  )
end)

describe("The AceConfig view", function()
  it(
    "is the one Tauracle entry in the game's AddOns settings when AceConfig loaded, and the canvas stays out",
    function()
      Tauracle.Options:Register()
      Tauracle.Options:Register()
      expect(#ace.panels).to_equal(1)
      expect(ace.panels[1].name).to_equal("Tauracle")
      expect(#canvas).to_equal(0)
      expect(opened).to_equal({ "category-7" })
    end
  )

  it("shows a group per menu group, each option as a switch with its description and status line", function()
    local route = groupNamed("Route")
    expect(route.args.routeLine.type).to_equal("toggle")
    expect(route.args.routeLine.name).to_equal("Step frame")
    expect(route.args.routeLine.desc).to_equal(S:Option("routeLine").description)
    S:SetStatus("sellJunk", "EnhanceQoL already sells junk")
    local status = groupNamed("Automation").args.sellJunkStatus
    expect(status.type).to_equal("description")
    expect(status.name).to_equal("EnhanceQoL already sells junk")
    S:SetStatus("sellJunk", nil)
    expect(groupNamed("Automation").args.sellJunkStatus).to_be_nil()
  end)

  it("ends the menu's front page with the ForeverDB credit line, below the menu-wide buttons", function()
    local args = optionsTable().args
    local credit = args.credit
    expect(credit.type).to_equal("description")
    expect(credit.name).to_equal("Data from ForeverDB.net (https://foreverdb.net)")
    expect(credit.order > button("Reset everything").order).to_equal(true)
  end)

  it("shows each description in full on its own full-width line under the switch, not cut short beside it", function()
    local pins = groupNamed("Questing").args
    local text = pins.questPinsDescription
    expect(text.type).to_equal("description")
    expect(text.name).to_equal("Marks where to pick up the quests you can take, with the experience each gives.")
    expect(text.width).to_equal("full")
    expect(text.order > pins.questPins.order).to_equal(true)
    expect(text.order < pins.questObjectives.order).to_equal(true)
    expect(pins.questPins.descStyle == "inline").to_equal(false)
  end)

  it("shows no tooltip repeating the description printed under each switch", function()
    local args = groupNamed("Questing").args
    expect(
      args.questPins.descStyle ~= nil and args.questPins.descStyle ~= "tooltip" and args.questPins.descStyle ~= "inline"
    ).to_equal(true)
  end)

  it(
    "hides the group-name tooltip of Tauracle's group list, which lands over the options, and leaves other addons' alone",
    function()
      local function treeButton(app)
        return {
          obj = { type = "TreeGroup", GetUserData = function(_, key) return key == "appName" and app or nil end },
        }
      end
      tooltip.owner, tooltip.hidden = treeButton("Tauracle"), nil
      ace.tooltipHooks.OnShow(tooltip)
      expect(tooltip.hidden).to_equal(true)
      tooltip.owner, tooltip.hidden = treeButton("OtherAddon"), nil
      ace.tooltipHooks.OnShow(tooltip)
      expect(tooltip.hidden).to_be_nil()
      tooltip.owner, tooltip.hidden = {}, nil
      ace.tooltipHooks.OnShow(tooltip)
      expect(tooltip.hidden).to_be_nil()
    end
  )

  it(
    "reads and writes each switch through the settings port, for the account, journalled, and redraws when a value changes",
    function()
      local line = groupNamed("Route").args.routeLine
      expect(line.get()).to_equal(true)
      local before = ace.notified
      line.set(nil, false)
      expect(S:Get("routeLine")).to_equal(false)
      expect(memory:Read("routeLine", "account")).to_equal(false)
      expect(last().kind).to_equal("setting")
      expect(last().data).to_equal({ routeLine = false, scope = "routeLine", target = "account" })
      expect(ace.notified > before).to_equal(true)
      expect(groupNamed("Route").args.routeLine.get()).to_equal(false)
    end
  )

  it("puts Change settings for first, as radio buttons in All characters, This character only order", function()
    local target = optionsTable().args.target
    expect(target.type).to_equal("select")
    expect(target.style).to_equal("radio")
    expect(target.order).to_equal(0)
    expect(target.name).to_equal("Change settings for")
    expect(target.values).to_equal({ account = "All characters", character = "This character only" })
    expect(target.sorting).to_equal({ "account", "character" })
    expect(target.get()).to_equal("account")
  end)

  it(
    "at This character only writes an override, marks the switch and offers Use account setting, which clears it",
    function()
      changeFor("character")
      expect(optionsTable().args.target.get()).to_equal("character")
      expect(groupNamed("Route").args.routeArrowUseAccount).to_be_nil()
      routeArrow().set(nil, false)
      expect(memory:Read("routeArrow", "character")).to_equal(false)
      expect(memory:Read("routeArrow", "account")).to_be_nil()
      expect(last().data).to_equal({ routeArrow = false, scope = "routeArrow", target = "character" })
      local route = groupNamed("Route").args
      expect(route.routeArrow.name).to_equal("Route arrow (this character)")
      expect(route.routeLine.name).to_equal("Step frame")
      expect(route.routeArrowUseAccount.name).to_equal("Use account setting")
      local before = ace.notified
      route.routeArrowUseAccount.func()
      expect(S:Overridden("routeArrow")).to_equal(false)
      expect(S:Get("routeArrow")).to_equal(true)
      expect(last().data).to_equal({ scope = "routeArrow", target = "character" })
      expect(ace.notified > before).to_equal(true)
      expect(groupNamed("Route").args.routeArrowUseAccount).to_be_nil()
    end
  )

  it(
    "after unticking at This character only, shows the switch ticked at All characters and unticked again back at This character only",
    function()
      changeFor("character")
      routeArrow().set(nil, false)
      expect(routeArrow().get()).to_equal(false)
      changeFor("account")
      local arrow = routeArrow()
      expect(arrow.get()).to_equal(true)
      expect(arrow.name).to_equal("Route arrow")
      expect(groupNamed("Route").args.routeArrowUseAccount).to_be_nil()
      changeFor("character")
      expect(routeArrow().get()).to_equal(false)
      expect(routeArrow().name).to_equal("Route arrow (this character)")
      S:ClearOverride("routeArrow")
      ace.hooks.OnHide()
    end
  )

  it("at All characters edits the account value while this character overrides it, and redraws", function()
    S:Set("routeArrow", false, "character")
    changeFor("account")
    local before = ace.notified
    routeArrow().set(nil, false)
    expect(memory:Read("routeArrow", "account")).to_equal(false)
    expect(memory:Read("routeArrow", "character")).to_equal(false)
    expect(ace.notified > before).to_equal(true)
    expect(routeArrow().get()).to_equal(false)
    routeArrow().set(nil, true)
    expect(routeArrow().get()).to_equal(true)
    expect(S:Get("routeArrow")).to_equal(false)
    S:ClearOverride("routeArrow")
    S:Reset("routeArrow")
  end)

  it("at All characters shows and saves a perCharacter option's account value too", function()
    groupNamed("Display").args.boundHint.set(nil, false)
    expect(memory:Read("boundHint", "account")).to_equal(false)
    expect(memory:Read("boundHint", "character")).to_be_nil()
    expect(groupNamed("Display").args.boundHint.get()).to_equal(false)
    expect(groupNamed("Display").args.boundHint.name).to_equal("Bound hint")
    S:Reset("boundHint")
  end)

  it("returns to All characters when the menu closes, so it opens there next time", function()
    changeFor("character")
    ace.hooks.OnHide()
    expect(optionsTable().args.target.get()).to_equal("account")
  end)

  it(
    "resets one group with Reset this group, and everything with Reset everything (journalled scope=all), for the account",
    function()
      S:Set("routeArrow", false)
      S:Set("questPins", false)
      groupNamed("Route").args.reset.func()
      expect(S:Get("routeArrow")).to_equal(true)
      expect(S:Get("questPins")).to_equal(false)
      expect(last().data).to_equal({ scope = "Route", target = "account" })
      button("Reset everything").func()
      expect(S:Get("questPins")).to_equal(true)
      expect(last().data).to_equal({ scope = "all", target = "account" })
    end
  )

  it(
    "at This character only, Reset everything clears this character's overrides and keeps the account values",
    function()
      S:Set("questPins", false)
      S:Set("routeLine", false, "character")
      changeFor("character")
      button("Reset everything").func()
      expect(S:Overridden("routeLine")).to_equal(false)
      expect(S:Get("routeLine")).to_equal(true)
      expect(S:Get("questPins")).to_equal(false)
      expect(last().data).to_equal({ scope = "all", target = "character" })
      ace.hooks.OnHide()
      S:Reset("all")
    end
  )

  it("reruns the setup wizard with Rerun setup", function()
    local reruns = 0
    Tauracle.Options.RunSetupAgain = function() reruns = reruns + 1 end
    button("Rerun setup").func()
    expect(reruns).to_equal(1)
  end)

  it("shows a set option as one tick box per choice, and saves a new set for the menu's target on each tick", function()
    S:Define({
      key = "pickList",
      kind = "set",
      group = "Display",
      label = "Picked spells",
      description = "Spells to leave out.",
      default = {},
      perCharacter = true,
      recommended = { fast = {}, safe = {}, complete = {} },
      choices = function() return { Moonfire = "Moonfire", Wrath = "Wrath" } end,
    })
    changeFor("character")
    local list = groupNamed("Display").args.pickList
    expect(list.type).to_equal("multiselect")
    expect(list.values).to_equal({ Moonfire = "Moonfire", Wrath = "Wrath" })
    expect(list.get(nil, "Moonfire")).to_equal(false)
    list.set(nil, "Moonfire", true)
    local first = S:Get("pickList")
    expect(first).to_equal({ Moonfire = true })
    expect(memory:Read("pickList", "character")).to_equal({ Moonfire = true })
    expect(memory:Read("pickList", "account")).to_be_nil()
    expect(groupNamed("Display").args.pickList.get(nil, "Moonfire")).to_equal(true)
    groupNamed("Display").args.pickList.set(nil, "Wrath", true)
    expect(S:Get("pickList")).to_equal({ Moonfire = true, Wrath = true })
    expect(first).to_equal({ Moonfire = true })
    S:Reset("pickList", "character")
    ace.hooks.OnHide()
  end)
end)

describe("A choice option", function()
  it("shows as one radio button per choice, in its order, and saves the value picked", function()
    S:Define({
      key = "pickOne",
      kind = "choice",
      group = "Display",
      label = "Pick one",
      description = "One of three.",
      default = "b",
      recommended = { fast = "b", safe = "b", complete = "b" },
      choices = function() return { { value = "b", label = "Bee" }, { value = "a", label = "Ay" } } end,
    })
    local pick = groupNamed("Display").args.pickOne
    expect(pick.type).to_equal("select")
    expect(pick.values).to_equal({ b = "Bee", a = "Ay" })
    expect(pick.sorting).to_equal({ "b", "a" })
    expect(pick.get()).to_equal("b")
    pick.set(nil, "a")
    expect(S:Get("pickOne")).to_equal("a")
    S:Reset("pickOne")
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
