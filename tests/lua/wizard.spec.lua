-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Automation.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Display/Dialog.lua
-- loads: addon/Tauracle/Features/Onboarding/Wizard.lua

local ns = __addon_ns
local api = ns.ClientApi

-- A frame stand-in: any method is a no-op, except text, shown state and the OK button's click script.
local function fake()
  local object = { shown = false, scripts = {} }
  object.SetText = function(self, text) self.text = text end
  object.Show = function(self) self.shown = true end
  object.Hide = function(self) self.shown = false end
  object.IsShown = function(self) return self.shown end
  object.SetScript = function(self, name, fn) self.scripts[name] = fn end
  object.CreateFontString = function() return fake() end
  return setmetatable(object, { __index = function() return function() end end })
end
local buttons, dropdowns = {}, {}
api.CreateFrame = function(kind)
  local frame = fake()
  if kind == "Button" then buttons[#buttons + 1] = frame end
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
  classFile = "DRUID", className = "Druid", tabs = { { name = "Balance", points = 0 }, { name = "Feral Combat", points = 14 } },
  specs = { { label = "Balance", value = 1 }, { label = "Feral (Damage)", value = 2 } }, spec = 2,
  modes = { { label = "Level fast", value = "fast" }, { label = "Complete everything", value = "complete" } }, mode = "fast",
}

describe("Wizard", function()
  local answer
  it("shows the class, the talent points and both dropdowns with the preselected answers", function()
    ns.Wizard:Show(model, function(spec, mode) answer = { spec, mode } end)
    expect(ns.Wizard.dialog:IsShown()).to_equal(true)
    expect(ns.Wizard.classLine.text).to_equal("Class: Druid")
    expect(ns.Wizard.tabsLine.text).to_equal("Talent points: Balance 0, Feral Combat 14")
    expect(#dropdowns).to_equal(2)
    expect(dropdowns[1].isSelected(2)).to_equal(true)
    expect(dropdowns[2].isSelected("fast")).to_equal(true)
  end)

  it("hands back the player's picks on OK and closes", function()
    dropdowns[2].onSelect("complete")
    buttons[1].scripts.OnClick()
    expect(answer).to_equal({ 2, "complete" })
    expect(ns.Wizard.dialog:IsShown()).to_equal(false)
  end)
end)
