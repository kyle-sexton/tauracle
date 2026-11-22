-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Display/Dialog.lua

local ns = __addon_ns
local api = ns.ClientApi
local D = ns.Dialog

-- A frame stand-in that keeps its height, shown state, word wrap and anchors; a font string is as tall as its
-- text's line count times 12 (one line per "|n").
local function fake()
  local object = { shown = true, points = {}, scripts = {} }
  object.SetHeight = function(self, h) self.height = h end
  object.GetHeight = function(self) return self.height end
  object.SetText = function(self, text) self.text = text end
  object.GetText = function(self) return self.text end
  object.Show = function(self) self.shown = true end
  object.Hide = function(self) self.shown = false end
  object.SetShown = function(self, shown) self.shown = shown == true end
  object.IsShown = function(self) return self.shown end
  object.SetWordWrap = function(self, on) self.wrap = on end
  object.SetPoint = function(self, ...) self.points[#self.points + 1] = { ... } end
  object.ClearAllPoints = function(self) self.points = {} end
  object.GetStringHeight = function(self)
    local _, breaks = string.gsub(self.text or "", "|n", "")
    return (self.text or "") == "" and 0 or 12 * (breaks + 1)
  end
  object.SetScript = function(self, name, fn) self.scripts[name] = fn end
  object.SetBackdropColor = function(self, ...) self.ground = { ... } end
  object.CreateFontString = function() return fake() end
  return setmetatable(object, { __index = function() return function() end end })
end
api.CreateFrame = function() return fake() end
api.Global = function() return fake() end
local screen = 768
api.ScreenHeight = function() return screen end

describe("Dialog size", function()
  -- The title takes 44, the gap and button row under the content 52 (12 + 24 + 16): 96 around the content.
  it("is the content's height plus the title and the button row directly under it", function()
    expect(D.Size(200, 768)).to_equal({ height = 296, view = 200, scroll = false })
  end)

  it("stops at 70% of the screen height and scrolls the content past that", function()
    -- 768 * 0.7 = 537.6, so 537; the content area keeps 537 - 96 = 441.
    expect(D.Size(800, 768)).to_equal({ height = 537, view = 441, scroll = true })
    expect(D.Size(441, 768)).to_equal({ height = 537, view = 441, scroll = false })
    expect(D.Size(442, 768)).to_equal({ height = 537, view = 441, scroll = true })
  end)

  it("has no cap when the screen height is unknown", function()
    expect(D.Size(900, nil)).to_equal({ height = 996, view = 900, scroll = false })
  end)
end)

describe("Dialog rows", function()
  it("stack the shown rows top down and take no space for a hidden one", function()
    local offsets, total = D.Stack({ { shown = true, height = 20 }, { shown = false, height = 30 }, { shown = true, height = 44 } })
    expect(offsets).to_equal({ 0, false, 20 })
    expect(total).to_equal(64)
  end)

  it("size the frame to the rows shown now, so a short page leaves no empty space", function()
    local d = D.New("TestDialog", "Test", 400)
    local first = d:Text("One line")
    local second = d:Text("Three|nwrapped|nlines")
    d:Button("OK", function() end)
    d:Show()
    local tall = d.frame.height
    second:Hide()
    d:Layout()
    expect(tall - d.frame.height).to_equal(36 + 6)
    expect(first.wrap).to_equal(true)
  end)

  it("put a switch's description under its label however many lines the label wraps to", function()
    local d = D.New("TestCheck", "Check", 400)
    local c = d:Check(function() end)
    c.Set(false, "Long|nlabel", "Line")
    d:Show()
    -- Label at 6, two lines of 12, then a gap of 4: the description starts 34 down.
    local point = c.description.points[#c.description.points]
    expect(point[5]).to_equal(-34)
    -- The row: 6 + 24 beside the 26-high box, 14 for the one-line description (at least 14), 4 and 6 apart; 96 around.
    expect(d.frame.height).to_equal(96 + 30 + 14 + 4 + 6)
  end)

  it("end each switch's description above the next row, however many lines it wraps to", function()
    local d = D.New("TestStack", "Stack", 400)
    local a, b = d:Check(function() end), d:Check(function() end)
    local after = d:Text("Below")
    a.Set(true, "First", "Two|nlines")
    b.Set(false, "Sound for a dangerous mob near", "Plays the alert|nsound once|nper mob")
    d:Show()
    local function top(region) return -region.points[#region.points][5] end
    expect(top(a.description) + 24 <= top(b.label) - 6).to_equal(true)
    expect(top(b.description) + 36 <= top(after)).to_equal(true)
  end)

  it("lay out again a frame after each layout, once the game has measured the text it drew", function()
    local d = D.New("TestMeasure", "Measure", 400)
    local c = d:Check(function() end)
    c.Set(false, "Label", "One line")
    d:Show()
    local first = d.frame.height
    -- The game measured one line before the text was drawn; drawn, it wraps to three.
    c.description.text = "Wrapped|nover|nthree"
    d.frame.scripts.OnUpdate(d.frame)
    -- 14 (the one line, at least 14) grows to 36.
    expect(d.frame.height - first).to_equal(22)
    -- Once: the next frame lays nothing out again.
    expect(d.frame.scripts.OnUpdate).to_be_nil()
  end)

  it("draw on a solid ground, so nothing behind shows through", function()
    local d = D.New("TestGround", "Ground", 400)
    expect(d.frame.ground).to_equal({ 0.05, 0.05, 0.05, 1 })
  end)

  it("scroll a page taller than 70% of the screen", function()
    screen = 200
    local d = D.New("TestTall", "Tall", 400)
    for _ = 1, 10 do d:Text("A|nB") end
    d:Show()
    expect(d.frame.height).to_equal(140)
    expect(d.scrolling).to_equal(true)
    screen = 768
  end)
end)
