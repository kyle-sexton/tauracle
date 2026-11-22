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

  it("fades out while the player is on a taxi, so its label never draws over the flight timer", function()
    local onTaxi = true
    api.OnTaxi = function() return onTaxi end
    vector = { rotation = 0, yards = 190 }
    Arrow.frame.OnUpdate(Arrow.frame, 0.2)
    expect(Arrow.frame.alpha).to_equal(0)
    onTaxi = false
    Arrow.frame.OnUpdate(Arrow.frame, 0.2)
    expect(Arrow.frame.alpha).to_equal(1)
    api.OnTaxi = nil
  end)

  it("is labelled with the step the step frame shows, and shows a check mark and here within 10 yards", function()
    Arrow.stepLabel = "Step 107"
    vector = { rotation = 2, yards = 88.4 }
    Arrow.frame.OnUpdate(Arrow.frame, 0.2)
    expect(Arrow.frame.text.text).to_equal("Step 107 \194\183 88 yd")
    expect(Arrow.frame.arrow.texture).to_equal("Interface\\AddOns\\Tauracle\\Vendor\\Textures\\arrow")
    vector = { rotation = 2, yards = 9.5 }
    Arrow.frame.OnUpdate(Arrow.frame, 0.2)
    expect(Arrow.frame.text.text).to_equal("Step 107 \194\183 here")
    expect({ Arrow.frame.arrow.texture, Arrow.frame.arrow.rotation }).to_equal({ "Interface\\Buttons\\UI-CheckBox-Check", 0 })
    vector = { rotation = 2, yards = 30 }
    Arrow.frame.OnUpdate(Arrow.frame, 0.2)
    expect({ Arrow.frame.arrow.texture, Arrow.frame.arrow.rotation }).to_equal({ "Interface\\AddOns\\Tauracle\\Vendor\\Textures\\arrow", 2 })
  end)

  it("drops the step from the label while the player is a ghost (it points at the corpse or a healer)", function()
    api.PlayerGhost = function() return true end
    Arrow.frame.OnUpdate(Arrow.frame, 0.2)
    expect(Arrow.frame.text.text).to_equal("30 yd")
    api.PlayerGhost = nil
    Arrow.stepLabel = nil
  end)

  it("is smaller than before and hides while held, apart from the window's cover", function()
    expect(Arrow.SIZE).to_equal(28)
    Arrow:Hold(true)
    expect(Arrow.frame.alpha).to_equal(0)
    Arrow:Cover(false)
    expect(Arrow.frame.alpha).to_equal(0)
    Arrow:Hold(false)
    expect(Arrow.frame.alpha).to_equal(1)
  end)

  it("shows again once the window that covered it is closed, even with no OnHide, and covers while it shows", function()
    local window = { shown = true, IsShown = function(self) return self.shown end }
    Arrow:Cover(true, window)
    expect(Arrow.frame.alpha).to_equal(0)
    window.shown = false
    Arrow.frame.OnUpdate(Arrow.frame, 0.2)
    expect(Arrow.frame.alpha).to_equal(1)
    expect(Arrow.covered).to_equal(false)
  end)

  it("says in area in place of the distance for an objective area's target", function()
    Arrow.stepLabel = "Step 112"
    vector = { rotation = 1, yards = 55 }
    Arrow:SetTarget({ uiMapId = 1413, x = 0.43, y = 0.79, area = true })
    expect(Arrow.frame.text.text).to_equal("Step 112 \194\183 in area")
    expect(Arrow.frame.arrow.rotation).to_equal(1)
    expect(Arrow.Label(nil, 5, true)).to_equal("in area")
    Arrow.stepLabel = nil
  end)

  it("keeps the distance on a patrol's point, never here, and says in sight once the NPC is", function()
    Arrow.stepLabel = "Step 9"
    vector = { rotation = 1, yards = 4 }
    Arrow:SetTarget({ uiMapId = 1413, x = 0.459, y = 0.79, trail = true })
    expect({ Arrow.frame.text.text, Arrow.frame.arrow.rotation }).to_equal({ "Step 9 \194\183 4 yd", 1 })
    Arrow:SetTarget({ uiMapId = 1413, x = 0.459, y = 0.79, sight = true })
    expect(Arrow.frame.text.text).to_equal("Step 9 \194\183 in sight")
    expect({ Arrow.Label(nil, 4, nil, "trail"), Arrow.Label(nil, 4) }).to_equal({ "4 yd", "here" })
    Arrow.stepLabel = nil
  end)

  it("keeps a visible arrow and the here label when the check mark texture fails to load", function()
    vector = { rotation = 1, yards = 50 }
    Arrow:SetTarget({ uiMapId = 1413, x = 0.4, y = 0.7 })
    local set = Arrow.frame.arrow.SetTexture
    Arrow.frame.arrow.SetTexture = function(self, t)
      if t == "Interface\\Buttons\\UI-CheckBox-Check" then return false end
      self.texture = t
      return true
    end
    vector = { rotation = 1, yards = 3 }
    Arrow.frame.OnUpdate(Arrow.frame, 0.2)
    expect({ Arrow.frame.arrow.texture, Arrow.frame.alpha, Arrow.frame.text.text }).to_equal({ "Interface\\AddOns\\Tauracle\\Vendor\\Textures\\arrow", 1, "here" })
    Arrow.frame.arrow.SetTexture = set
  end)

  it("asks the route to aim again once a second while it shows, not every redraw", function()
    local asked = 0
    Arrow.follow = function() asked = asked + 1 end
    Arrow.followed = 0
    for _ = 1, 9 do Arrow.frame.OnUpdate(Arrow.frame, 0.105) end
    expect(asked).to_equal(0)
    Arrow.frame.OnUpdate(Arrow.frame, 0.105)
    expect(asked).to_equal(1)
    Arrow.follow = nil
  end)

  -- Only the step itself is ever "here": a travel leg (a crossing, a dock, a flight master, a cave's entrance) or a
  -- ghost's corpse or spirit healer keeps pointing and names the leg, so arriving there never reads as at the step.
  it("shows the check mark and here only for the step within 10 yards, never for a travel leg or a ghost's target", function()
    local legs = {
      { kind = "step", far = "Turn in \194\183 300 yd", near = "Turn in \194\183 40 yd", at = "Turn in \194\183 here" },
      { kind = "crossing", name = "Stonetalon Mountains", far = "Stonetalon Mountains \194\183 300 yd",
        near = "Stonetalon Mountains \194\183 40 yd", at = "Cross into Stonetalon Mountains" },
      { kind = "dock", far = "Dock \194\183 300 yd", near = "Dock \194\183 40 yd", at = "Dock \194\183 5 yd" },
      { kind = "flight", far = "Flight master \194\183 300 yd", near = "Flight master \194\183 40 yd", at = "Flight master \194\183 5 yd" },
      { kind = "cave", name = "Fake Cave", far = "Fake Cave \194\183 300 yd", near = "Fake Cave \194\183 40 yd", at = "Fake Cave \194\183 5 yd" },
      { kind = "corpse", far = "Corpse \194\183 300 yd", near = "Corpse \194\183 40 yd", at = "Corpse \194\183 5 yd" },
      { kind = "healer", far = "Spirit healer \194\183 300 yd", near = "Spirit healer \194\183 40 yd", at = "Spirit healer \194\183 5 yd" },
    }
    local CHECK = "Interface\\Buttons\\UI-CheckBox-Check"
    Arrow.stepLabel = "Turn in"
    for _, l in ipairs(legs) do
      local seen = {}
      for _, d in ipairs({ 300, 40, 5 }) do
        vector = { rotation = 2, yards = d }
        Arrow:SetTarget({ uiMapId = 1413, x = 0.35, y = 0.28, leg = { kind = l.kind, name = l.name } })
        local here = string.find(Arrow.frame.text.text, "here", 1, true) ~= nil
        seen[#seen + 1] = { Arrow.frame.text.text, Arrow.frame.arrow.texture == CHECK, here }
      end
      local isStep = l.kind == "step"
      expect({ l.kind, seen }).to_equal({ l.kind, { { l.far, false, false }, { l.near, false, false }, { l.at, isStep, isStep } } })
    end
    Arrow.stepLabel = nil
  end)

  it("hides with no target", function()
    Arrow:SetTarget(nil)
    expect(Arrow.frame.shown).to_equal(false)
  end)
end)
