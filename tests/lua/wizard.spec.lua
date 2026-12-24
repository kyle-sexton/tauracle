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
-- loads: addon/Tauracle/Display/Dialog.lua
-- loads: addon/Tauracle/Features/Onboarding/Service.lua
-- loads: addon/Tauracle/Features/Onboarding/Wizard.lua

local ns = __addon_ns
local api = ns.ClientApi

local function fake()
  local object = { shown = true, scripts = {}, checked = false }
  object.SetText = function(self, text) self.text = text end
  object.Show = function(self) self.shown = true end
  object.Hide = function(self) self.shown = false end
  object.SetShown = function(self, shown) self.shown = shown == true end
  object.IsShown = function(self) return self.shown end
  object.SetChecked = function(self, on) self.checked = on end
  object.GetChecked = function(self) return self.checked end
  object.SetScript = function(self, name, fn) self.scripts[name] = fn end
  object.SetHeight = function(self, h) self.height = h end
  object.SetWordWrap = function(self, on) self.wrap = on end
  object.GetText = function(self) return self.text end
  object.CreateFontString = function() return fake() end
  return setmetatable(object, {
    __index = function()
      return function() end
    end,
  })
end
local buttons, checks, dropdowns = {}, {}, {}
api.CreateFrame = function(kind)
  local frame = fake()
  if kind == "Button" then buttons[#buttons + 1] = frame end
  if kind == "CheckButton" then checks[#checks + 1] = frame end
  return frame
end
api.Global = function() return fake() end
api.RadioDropdown = function(_, entries, isSelected, onSelect)
  local d = fake()
  d.entries, d.isSelected, d.onSelect = entries, isSelected, onSelect
  dropdowns[#dropdowns + 1] = d
  return d
end

local model = {
  classFile = "DRUID",
  className = "Druid",
  tabs = { { name = "Balance", points = 0 }, { name = "Feral Combat", points = 14 } },
  specs = { { label = "Balance", value = 1 }, { label = "Feral (Damage)", value = 2 } },
  spec = 2,
  modes = { { label = "Level fast", value = "fast" }, { label = "Complete everything", value = "complete" } },
  mode = "fast",
}
local groups = {
  {
    name = "Route",
    options = {
      {
        key = "routeLine",
        label = "Route line",
        description = "Shows the next step.",
        recommended = { fast = true, complete = false },
      },
      {
        key = "routeArrow",
        label = "Route arrow",
        description = "Points an arrow.",
        recommended = { fast = true, complete = false },
      },
    },
  },
  {
    name = "Combat",
    always = true,
    options = {
      {
        key = "combatSetup",
        label = "Combat setup",
        description = "Offers macros.",
        recommended = { fast = true, complete = true },
      },
    },
  },
}

local W = ns.Wizard
local goalDropdown, specDropdown = 1, 2
local back, skip, nextButton = 1, 2, 3
local function click(i) buttons[i].scripts.OnClick() end
local function row(i) return checks[i + 1] end

describe("Setup wizard view", function()
  local result
  local function show(keep)
    result = nil
    W:Show(
      model,
      ns.Facade.Onboarding.Flow.New({ goal = "fast", spec = 2, groups = groups, keep = keep }),
      function(r) result = r end
    )
  end

  it("opens on the goal step with the saved goal, no Back, and Next", function()
    show(false)
    expect(W.dialog:IsShown()).to_equal(true)
    expect(W.stepLine.text).to_equal("Step 1 of 4: Your goal")
    expect(dropdowns[goalDropdown].shown).to_equal(true)
    expect(dropdowns[goalDropdown].isSelected("fast")).to_equal(true)
    expect(dropdowns[specDropdown].shown).to_equal(false)
    expect(buttons[back].shown).to_equal(false)
    expect(buttons[nextButton].text).to_equal("Next")
    expect(row(1).shown).to_equal(false)
  end)

  it(
    "shows the class, the talent points and the preselected spec on the spec step, without the keep choice on a new account",
    function()
      dropdowns[goalDropdown].onSelect("complete")
      click(nextButton)
      expect(W.stepLine.text).to_equal("Step 2 of 4: Your spec")
      expect(W.classLine.text).to_equal("Class: Druid")
      expect(W.tabsLine.text).to_equal("Talent points: Balance 0, Feral Combat 14")
      expect(W.classLine.shown).to_equal(true)
      expect(dropdowns[specDropdown].isSelected(2)).to_equal(true)
      expect(checks[1].shown).to_equal(false)
      expect(buttons[back].shown).to_equal(true)
    end
  )

  it(
    "shows a group's switches preset to the chosen goal's values, and names the recommendation once a switch leaves it",
    function()
      click(nextButton)
      expect(W.stepLine.text).to_equal("Step 3 of 4: Route")
      expect(row(1).shown).to_equal(true)
      expect(row(1).checked).to_equal(false)
      expect(row(2).checked).to_equal(false)
      expect(W.rows[1].label.text).to_equal("Route line")
      expect(W.rows[1].description.text).to_equal("Shows the next step.")
      row(1).checked = true
      row(1).scripts.OnClick(row(1))
      expect(row(1).checked).to_equal(true)
      expect(W.rows[1].label.text).to_equal("Route line |cff999999(recommended: off)|r")
    end
  )

  it(
    "wraps each switch's description in full and fits the frame to the step: two switches stand taller than one",
    function()
      expect(W.rows[1].description.wrap).to_equal(true)
      local route = W.dialog.frame.height
      click(nextButton)
      local combat = W.dialog.frame.height
      expect(route > combat).to_equal(true)
      click(back)
      expect(W.dialog.frame.height).to_equal(route)
    end
  )

  it("keeps the edit through Back, and ends on Combat setup with Finish", function()
    click(back)
    click(nextButton)
    expect(row(1).checked).to_equal(true)
    click(nextButton)
    expect(W.stepLine.text).to_equal("Step 4 of 4: Combat setup")
    expect(row(1).shown).to_equal(true)
    expect(row(2).shown).to_equal(false)
    expect(buttons[nextButton].text).to_equal("Finish")
  end)

  it("closes on Finish and hands back the shown values", function()
    click(nextButton)
    expect(W.dialog:IsShown()).to_equal(false)
    expect(result.goal).to_equal("complete")
    expect(result.values).to_equal({
      { key = "routeLine", value = true },
      { key = "routeArrow", value = false },
      { key = "combatSetup", value = true },
    })
  end)

  it(
    "on an account with settings, offers Keep my current settings, ticked, and asks only goal, spec and combat setup",
    function()
      show(true)
      click(nextButton)
      expect(checks[1].shown).to_equal(true)
      expect(checks[1].checked).to_equal(true)
      expect(W.stepLine.text).to_equal("Step 2 of 3: Your spec")
      click(skip)
      expect(W.stepLine.text).to_equal("Step 3 of 3: Combat setup")
      click(skip)
      expect(result.kept).to_equal({ "Route" })
      expect(result.skipped).to_equal({ "spec", "Combat" })
    end
  )
end)
