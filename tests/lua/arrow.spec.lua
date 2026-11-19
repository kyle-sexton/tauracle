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
-- loads: addon/Tauracle/Display/Arrow.lua

local ns = __addon_ns
local api = ns.ClientApi

local frames = {}
local function fake(kind)
  local object = { kind = kind, shown = false, alpha = 1 }
  object.SetText = function(self, text) self.text = text end
  object.Show = function(self) self.shown = true end
  object.Hide = function(self) self.shown = false end
  object.SetAlpha = function(self, a) self.alpha = a end
  object.SetRotation = function(self, r) self.rotation = r end
  object.SetTexture = function(self, t) self.texture = t end
  object.SetScript = function(self, name, fn) self[name] = fn end
  object.CreateFontString = function() return fake("FontString") end
  object.CreateTexture = function() return fake("Texture") end
  return setmetatable(object, { __index = function() return function() end end })
end
api.CreateFrame = function(_, name)
  local frame = fake("Frame")
  frame.name = name
  frames[#frames + 1] = frame
  return frame
end
api.Global = function() return fake("UIParent") end

local vector
api.WorldVector = function(uiMapId, x, y)
  if not vector then return nil end
  return vector.rotation, vector.yards, uiMapId, x, y
end

local Arrow = ns.Arrow

describe("Route arrow", function()
  it("points at the target, turned by the player's facing, with the distance in yards", function()
    vector = { rotation = 1.5, yards = 120.7 }
    Arrow:SetTarget({ uiMapId = 1413, x = 0.45, y = 0.69 })
    expect(#frames).to_equal(1)
    expect(frames[1].name).to_equal("TauracleArrow")
    expect(Arrow.frame.shown).to_equal(true)
    expect(Arrow.frame.arrow.rotation).to_equal(1.5)
    expect(Arrow.frame.text.text).to_equal("120 yd")
  end)

  it("redraws on its timer, not every frame", function()
    vector = { rotation = 0.5, yards = 80 }
    Arrow.frame.OnUpdate(Arrow.frame, 0.05)
    expect(Arrow.frame.arrow.rotation).to_equal(1.5)
    Arrow.frame.OnUpdate(Arrow.frame, 0.06)
    expect(Arrow.frame.arrow.rotation).to_equal(0.5)
    expect(Arrow.frame.text.text).to_equal("80 yd")
  end)

  it("fades out when the game gives no direction (another continent, an instance)", function()
    vector = nil
    Arrow.frame.OnUpdate(Arrow.frame, 0.2)
    expect(Arrow.frame.alpha).to_equal(0)
    vector = { rotation = 0, yards = 5 }
    Arrow.frame.OnUpdate(Arrow.frame, 0.2)
    expect(Arrow.frame.alpha).to_equal(1)
  end)

  it("hides with no target", function()
    Arrow:SetTarget(nil)
    expect(Arrow.frame.shown).to_equal(false)
  end)
end)
