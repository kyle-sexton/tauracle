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
-- loads: addon/Tauracle/Display/ComboHint.lua

local ns = __addon_ns
local api = ns.ClientApi
local points = 0
local reads = 0
api.Now = function() return 1 end
api.InCombat = function() return true end
api.ComboPoints = function()
  reads = reads + 1
  return points
end

local function fake()
  local object = { shown = false, scripts = {} }
  object.SetText = function(self, text) self.text = text end
  object.Show = function(self) self.shown = true end
  object.Hide = function(self) self.shown = false end
  object.IsShown = function(self) return self.shown end
  object.CreateFontString = function() return fake() end
  return setmetatable(object, { __index = function() return function() end end })
end
local hint
api.CreateFrame = function(_, name)
  local frame = fake()
  if name == "TauracleComboHint" then hint = frame end
  return frame
end
api.Global = function() return fake() end

TauracleJournal, TauracleCharacter = nil, {}
ns.Journal:Init()
local Text = ns.ComboHint.Text

describe("The combo hint text", function()
  it("counts the points and says when the plan's finisher is ready", function()
    expect(Text(3, 5)).to_equal("3 combo points (finisher at 5)")
    expect(Text(5, 5)).to_equal("5 combo points: finisher ready")
    expect(Text(1, 5)).to_equal("1 combo point (finisher at 5)")
  end)

  it("shows nothing at 0 points or when the game hides the count", function()
    expect(Text(0, 5)).to_be_nil()
    expect(Text(nil, 5)).to_be_nil()
  end)
end)

describe("The combo hint", function()
  it("stays off for a plan without combo points (a Hunter)", function()
    ns.Plan:Use({ sourcePriority = {} })
    points = 2
    ns.Events:Dispatch("PLAYER_TARGET_CHANGED")
    expect(hint == nil or not hint.shown).to_equal(true)
    expect(reads).to_equal(0)
  end)

  it("shows the count in combat as points change, and the finisher hint at the plan's count", function()
    ns.Plan:Use({ sourcePriority = {}, comboPoints = { finisherAt = 5 } })
    points = 2
    ns.Events:Dispatch("UNIT_POWER_UPDATE", "player", "COMBO_POINTS")
    expect(hint.shown).to_equal(true)
    expect(ns.ComboHint.line.text).to_equal("2 combo points (finisher at 5)")
    points = 5
    ns.Events:Dispatch("UNIT_POWER_UPDATE", "player", "COMBO_POINTS")
    expect(ns.ComboHint.line.text).to_equal("5 combo points: finisher ready")
  end)

  it("ignores other power types and other units, and never reads energy", function()
    local before = reads
    ns.Events:Dispatch("UNIT_POWER_UPDATE", "player", "ENERGY")
    ns.Events:Dispatch("UNIT_POWER_UPDATE", "target", "COMBO_POINTS")
    expect(reads).to_equal(before)
  end)

  it("hides at 0 points and when the count is secret, and journals the secret count once", function()
    points = 0
    ns.Events:Dispatch("PLAYER_TARGET_CHANGED")
    expect(hint.shown).to_equal(false)
    points = nil
    ns.Events:Dispatch("PLAYER_TARGET_CHANGED")
    ns.Events:Dispatch("PLAYER_TARGET_CHANGED")
    expect(hint.shown).to_equal(false)
    local secret = 0
    for _, e in ipairs(TauracleJournal.entries) do
      if e.kind == "combo-hint" and e.subject == "secret" then secret = secret + 1 end
    end
    expect(secret).to_equal(1)
  end)

  it("stays hidden while its switch is off", function()
    ns.Features:Set("comboHint", false)
    points = 4
    ns.Events:Dispatch("PLAYER_TARGET_CHANGED")
    expect(hint.shown).to_equal(false)
  end)
end)
