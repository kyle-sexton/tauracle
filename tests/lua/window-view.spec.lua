-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Settings/Options.lua
-- loads: addon/Tauracle/Kernel/Notices.lua
-- loads: addon/Tauracle/Display/Dialog.lua
-- loads: addon/Tauracle/Features/Window/Models.lua
-- loads: addon/Tauracle/Display/Arrow.lua
-- loads: addon/Tauracle/Display/Window.lua
-- loads: addon/Tauracle/Display/MinimapButton.lua

local ns = __addon_ns
local api = ns.ClientApi
local V = ns.WindowView
local B = ns.MinimapButton

local function fake()
  local object = { shown = true, points = {}, scripts = {} }
  object.SetHeight = function(self, h) self.height = h end
  object.SetSize = function(self, w, h)
    self.width, self.height = w, h
  end
  object.GetWidth = function(self) return rawget(self, "width") or 140 end
  object.SetText = function(self, text) self.text = text end
  object.GetText = function(self) return self.text end
  object.Show = function(self) self.shown = true end
  object.Hide = function(self)
    local was = self.shown
    self.shown = false
    if was and self.scripts.OnHide then self.scripts.OnHide(self) end
  end
  object.SetShown = function(self, shown) self.shown = shown == true end
  object.IsShown = function(self) return self.shown end
  object.SetPoint = function(self, ...) self.points[#self.points + 1] = { ... } end
  object.GetPoint = function(self) return "TOPLEFT", nil, "BOTTOMLEFT", 300, 700 end
  object.ClearAllPoints = function(self) self.points = {} end
  object.SetScript = function(self, name, fn) self.scripts[name] = fn end
  object.GetStringHeight = function(self)
    local _, breaks = string.gsub(self.text or "", "|n", "")
    return (self.text or "") == "" and 0 or 12 * (breaks + 1)
  end
  object.GetStringWidth = function(self) return #(self.text or "") * 6 end
  object.GetFrameLevel = function() return 1 end
  object.CreateFontString = function() return fake() end
  object.CreateTexture = function() return fake() end
  return setmetatable(object, {
    __index = function()
      return function() end
    end,
  })
end
local made = {}
api.CreateFrame = function(_, name)
  local f = fake()
  if name then made[name] = f end
  return f
end
local uiParent, minimap = fake(), fake()
api.Global = function(name) return (name == "Minimap" and minimap) or uiParent end
api.ScreenHeight = function() return 768 end
api.CloseOnEscape = function() end
api.Library = function() return nil end
api.Now = function() return 1 end
api.InCombat = function() return false end
TauracleJournal = nil
ns.Journal:Init()
local account = {}
ns.Settings:Use(ns.SettingsAdapters.Memory.New(account))
local toggled, closed = 0, 0
ns.Facade.Window = {
  Toggle = function() toggled = toggled + 1 end,
  Closed = function() closed = closed + 1 end,
  Open = function() end,
  Run = function() end,
}

local function reopen(tab, sections)
  V.frame = nil
  V:Show(tab, sections)
end

describe("Window rows", function()
  it(
    "draw a heading, its lines without the chat prefix, plain buttons three to a row and an input button on its own",
    function()
      local rows = V.Rows({
        { title = "Due now", lines = { "Tauracle: train Moonfire (level 4, 1s)" } },
        {
          title = "Commands",
          lines = {},
          actions = {
            { label = "a", command = "a" },
            { label = "b", command = "b" },
            { label = "c", command = "c" },
            { label = "d", command = "d" },
            { label = "Why", command = "why", input = { label = "Quest id" } },
          },
        },
      })
      local kinds = {}
      for i, r in ipairs(rows) do
        kinds[i] = r.kind .. (r.actions and #r.actions or "")
      end
      expect(kinds).to_equal({ "heading", "line", "gap", "heading", "actions3", "actions1", "input" })
      expect(rows[2].text).to_equal("train Moonfire (level 4, 1s)")
    end
  )

  it(
    "size each button to its label, at least the usual width, and start a new row when the next would not fit",
    function()
      local widths =
        { ["Skip this step"] = 80, ["Leave out Stonetalon Mountains"] = 200, ["A very long third label"] = 300 }
      local rows = V.Rows({
        {
          title = "This step",
          actions = {
            { label = "Skip this step", command = "skip" },
            { label = "Leave out Stonetalon Mountains", command = "route" },
            { label = "A very long third label", command = "x" },
          },
        },
      }, function(label) return widths[label] end, 582)
      expect(rows[2].widths).to_equal({ 174, 224 })
      expect(rows[3].widths).to_equal({ 324 })
    end
  )
end)

describe("Window size", function()
  it("fits the content, a heading (20) and two lines (15 each), with no empty space under it", function()
    V:Show("now", { { title = "Route step", lines = { "Accept - Raptor Hunt", "Kill raptors" } } })
    expect(V.frame.height).to_equal(70 + 16 + 20 + 15 + 15)
    expect(V.frame.shown).to_equal(true)
  end)

  it("stops at 70% of the screen and scrolls past that", function()
    local lines = {}
    for i = 1, 60 do
      lines[i] = "line " .. i
    end
    V:Show("log", { { title = "Journal", lines = lines } })
    expect(V.frame.height).to_equal(537)
    expect(V.scroll.height).to_equal(537 - 86)
  end)
end)

describe("Window position", function()
  it("is kept for the account where it was dragged, and used when the window is made again", function()
    V.frame.scripts.OnDragStop(V.frame)
    expect(account._window).to_equal({ point = "TOPLEFT", relativePoint = "BOTTOMLEFT", x = 300, y = 700 })
    V.frame = nil
    V:Build()
    expect(V.frame.points[1]).to_equal({ "TOPLEFT", uiParent, "BOTTOMLEFT", 300, 700 })
  end)

  it("tells the slice when the frame closes, and only then", function()
    closed = 0
    reopen("now", {})
    expect(closed).to_equal(0)
    V:Hide()
    expect(closed).to_equal(1)
  end)
end)

describe("Window Settings tab", function()
  it(
    "embeds the menu at full height: the SimpleGroup does not shrink to its rows, so the group list and options get room",
    function()
      local opened
      local group =
        { frame = fake(), SetLayout = function() end, SetWidth = function() end, SetHeight = function() end }
      api.Library = function(name)
        if name == "AceGUI-3.0" then return { Create = function() return group end } end
        if name == "AceConfigDialog-3.0" then
          return { Open = function(_, app, container) opened = { app = app, container = container } end }
        end
        if name == "AceConfigRegistry-3.0" then return { RegisterCallback = function() end } end
      end
      V.frame, V.menu = nil, nil
      V:Show("settings", {})
      expect(opened.app).to_equal("Tauracle")
      expect(opened.container).to_equal(group)
      expect(group.noAutoHeight).to_equal(true)
      api.Library = function() return nil end
      V.frame, V.menu = nil, nil
    end
  )
end)

describe("Window choice", function()
  it("names the chosen value when the dropdown is first made, and regenerates its label on each draw", function()
    local selectedAtCreation, generated = nil, 0
    api.RadioDropdown = function(_, _, isSelected)
      selectedAtCreation = isSelected("all")
      local d = fake()
      d.GenerateMenu = function() generated = generated + 1 end
      return d
    end
    reopen("log", {
      {
        title = "Journal",
        lines = {},
        choice = {
          label = "Show",
          value = "all",
          choices = { { value = "all", label = "All kinds" }, { value = "load", label = "load" } },
          command = "log",
        },
      },
    })
    expect(selectedAtCreation).to_equal(true)
    expect(generated).to_equal(1)
  end)
end)

describe("Window spell list", function()
  local cat = {
    spellId = 768,
    icon = 132115,
    text = "! Cat Form (Shapeshift)",
    right = "10",
    note = "key for your plan",
    tooltip = { "Starts in Moonglade", "key for your plan" },
    uiMapId = 1450,
  }
  local mark = {
    spellId = 5232,
    icon = 136078,
    text = "Mark of the Wild (Rank 2)",
    right = "3s   10",
    tooltip = { "Costs 3s" },
    trainer = true,
  }
  local sections = {
    { title = "What can I train?", lines = {}, search = { value = "" } },
    { title = "Available Now (2)", tone = "now", spells = { cat, mark }, lines = { "Total: 3s." } },
  }

  it("draws the search box under its heading, then one row per spell before the section's lines", function()
    local kinds = {}
    for i, r in ipairs(V.Rows(sections)) do
      kinds[i] = r.kind
    end
    expect(kinds).to_equal({ "heading", "search", "gap", "heading", "spell", "spell", "line" })
    expect(V.Rows(sections)[5]).to_equal({ kind = "spell", spell = cat, tone = "now" })
  end)

  it(
    "shows the game's spell tooltip with the notes on hover, opens the quest's map or points the route at a trainer on a click, and filters as the player types",
    function()
      local shown, hidden, opened, filter, trained = nil, 0, nil, nil, {}
      api.ShowSpellTooltip = function(_, id, lines) shown = { id, lines } end
      api.HideTooltip = function() hidden = hidden + 1 end
      api.OpenWorldMap = function(id) opened = id end
      api.SpellName = function(id) return id == 5232 and "Mark of the Wild" or nil end
      ns.Facade.Route = { Train = function(_, name) trained[#trained + 1] = name end }
      ns.Facade.Window.SetTrainingFilter = function(_, text) filter = text end
      reopen("training", sections)
      local first, second = V.pools.spell[1], V.pools.spell[2]
      first.scripts.OnEnter(first)
      expect(shown).to_equal({ 768, cat.tooltip })
      first.scripts.OnLeave(first)
      expect(hidden).to_equal(1)
      first.scripts.OnClick(first)
      expect(opened).to_equal(1450)
      expect(trained).to_equal({})
      opened = nil
      second.scripts.OnClick(second)
      expect(opened).to_equal(nil)
      expect(trained).to_equal({ "Mark of the Wild" })
      ns.Facade.Route = nil
      local box = V.pools.search[1]
      box:SetText("cat")
      box.scripts.OnTextChanged(box, false)
      expect(filter).to_equal(nil)
      box.scripts.OnTextChanged(box, true)
      expect(filter).to_equal("cat")
    end
  )

  it("links a spell on Shift-click instead of opening its map, and ignores it, every rank, on a right-click", function()
    local linked, opened, ignored = nil, nil, nil
    api.ShiftDown = function() return true end
    api.LinkSpell = function(id) linked = id end
    api.OpenWorldMap = function(id) opened = id end
    api.SpellName = function(id) return id == 768 and "Cat Form" or nil end
    ns.Facade.Training = { SetIgnored = function(_, key, on) ignored = { key, on } end }
    reopen("training", sections)
    local first = V.pools.spell[1]
    first.scripts.OnClick(first, "LeftButton")
    expect(linked).to_equal(768)
    expect(opened).to_equal(nil)
    first.scripts.OnClick(first, "RightButton")
    expect(ignored).to_equal({ "Cat Form", true })
    api.ShiftDown = function() return false end
    ns.Facade.Training = nil
  end)

  it("draws the same rows down another frame, with its own width and search handler", function()
    local typed
    local canvas = { content = fake(), width = 300, onFilter = function(text) typed = text end }
    local height = V.Draw(canvas, sections)
    expect(height).to_equal(20 + 28 + 10 + 20 + 20 + 20 + 15)
    expect(canvas.content.height).to_equal(height)
    expect(canvas.pools.spell[1].width).to_equal(300)
    local box = canvas.pools.search[1]
    box:SetText("ma")
    box.scripts.OnTextChanged(box, true)
    expect(typed).to_equal("ma")
  end)
end)

describe("Window quest log", function()
  local keep, abandon, toggle =
    { on = true, run = function() end, tooltip = "Stop keeping: Tauracle judges this quest again" },
    { run = function() end, tooltip = "Abandon this quest (asks first)" },
    { open = true, run = function() end }
  local horns = {
    id = 865,
    text = "[18] Raptor Horns",
    status = "3/8 done",
    right = "350 yd",
    difficulty = "easy",
    uiMapId = 1413,
    tooltip = { "worth 1450 xp" },
    keep = keep,
    abandon = abandon,
  }
  local hand = {
    id = 99048,
    text = "[9] A Missing Hand",
    status = "Not worth finishing",
    right = "",
    tooltip = { "gray" },
    keep = { on = false, run = function() end, tooltip = "Keep: never offer to abandon this quest" },
  }
  local sections = { { title = "The Barrens (2)", lines = {}, toggle = toggle, quests = { horns, hand } } }

  it("draws a collapsing header, then one 18-high row per quest", function()
    local rows = V.Rows(sections)
    expect({ rows[1].kind, rows[1].text, rows[1].toggle, rows[2].kind, rows[2].quest, rows[3].quest }).to_equal({
      "toggle",
      "The Barrens (2)",
      toggle,
      "quest",
      horns,
      hand,
    })
    local canvas = { content = fake(), width = 300 }
    expect(V.Draw(canvas, sections)).to_equal(20 + 18 + 18)
  end)

  it(
    "colors the name by difficulty, shows the reason on hover, and runs the header, keep and X through the window",
    function()
      local ran, tips = {}, {}
      ns.Facade.Window.Run = function(_, action) ran[#ran + 1] = action end
      api.ShowTextTooltip = function(_, lines) tips[#tips + 1] = lines[1] end
      reopen("quests", sections)
      local header, first, second = V.pools.toggle[1], V.pools.quest[1], V.pools.quest[2]
      expect(header.label.text).to_equal("[-] The Barrens (2)")
      expect(first.label.text).to_equal("[18] Raptor Horns  |cff9d9d9d3/8 done|r")
      first.scripts.OnEnter(first)
      first.keep.scripts.OnEnter(first.keep)
      first.abandon.scripts.OnEnter(first.abandon)
      expect(tips).to_equal({
        "worth 1450 xp",
        "Stop keeping: Tauracle judges this quest again",
        "Abandon this quest (asks first)",
      })
      header.scripts.OnClick(header)
      first.keep.scripts.OnClick(first.keep)
      first.abandon.scripts.OnClick(first.abandon)
      expect(ran).to_equal({ toggle, keep, abandon })
      expect({ first.abandon.shown, second.abandon.shown, second.keep.shown }).to_equal({ true, false, true })
      ns.Facade.Window.Run = function() end
    end
  )

  it("runs the View choice's own action with the value picked", function()
    local picked, onSelect
    api.RadioDropdown = function(_, _, _, select)
      onSelect = select
      return fake()
    end
    ns.Facade.Window.Run = function(_, action, value) picked = { action, value } end
    local action = { run = function() end }
    reopen("quests", {
      {
        title = "Quest log (0)",
        lines = {},
        choice = {
          label = "View",
          value = "next",
          choices = { { value = "next", label = "Next up" }, { value = "zone", label = "By zone" } },
          action = action,
        },
      },
    })
    onSelect("zone")
    expect(picked).to_equal({ action, "zone" })
    ns.Facade.Window.Run = function() end
  end)
end)

describe("Window buttons", function()
  it("fit their label: a long zone name widens its button and moves the next one along", function()
    local canvas = { content = fake(), width = 582 }
    V.Draw(canvas, {
      {
        title = "This step",
        actions = {
          { label = "Leave out Stonetalon Mountains", command = "route" },
          { label = "Skip this step", command = "skip" },
        },
      },
    })
    local leave, skip = canvas.pools.button[1], canvas.pools.button[2]
    expect(leave.width).to_equal(204)
    expect(skip.width).to_equal(174)
    expect(skip.points[#skip.points][4]).to_equal(210)
  end)
end)

describe("Route arrow under the window", function()
  it("hides while the window is open and comes back when it closes", function()
    api.WorldVector = function() return 1, 88 end
    local arrowFrame = fake()
    arrowFrame.SetAlpha = function(self, a) self.alpha = a end
    arrowFrame.IsUserPlaced = function() return true end
    local make = api.CreateFrame
    api.CreateFrame = function(kind, name, ...)
      if name == "TauracleArrow" then return arrowFrame end
      return make(kind, name, ...)
    end
    ns.Arrow:SetTarget({ uiMapId = 1, x = 0.5, y = 0.5 })
    expect(arrowFrame.alpha).to_equal(1)
    V.frame = nil
    V:Build()
    V.frame.shown = true
    V.frame.scripts.OnShow(V.frame)
    expect(arrowFrame.alpha).to_equal(0)
    V.frame.shown = false
    V.frame.scripts.OnHide(V.frame)
    expect(arrowFrame.alpha).to_equal(1)
    api.CreateFrame = make
    ns.Arrow:SetTarget(nil)
  end)
end)

describe("Minimap button", function()
  it("sits on the minimap's edge at its angle: 0 degrees to the right, 90 above", function()
    local x, y = B.Offset(0, 70)
    expect({ math.floor(x + 0.5), math.floor(y + 0.5) }).to_equal({ 80, 0 })
    x, y = B.Offset(90, 70)
    expect({ math.floor(x + 0.5), math.floor(y + 0.5) }).to_equal({ 0, 80 })
    expect(B.Angle(100, 0, 0, 0)).to_equal(0)
    expect(B.Angle(0, 100, 0, 0)).to_equal(90)
    expect(B.Angle(-100, -100, 0, 0)).to_equal(225)
  end)

  it("opens and closes the window on a click, and shows its dot while a notice is unread", function()
    B:Build()
    made.TauracleMinimapButton.scripts.OnClick()
    expect(toggled).to_equal(1)
    expect(B.dot.shown).to_equal(false)
    ns.Notices:Say("Tauracle: take reward 2, [Leather]")
    expect(B.dot.shown).to_equal(true)
    ns.Notices:MarkRead()
    expect(B.dot.shown).to_equal(false)
  end)

  it("keeps the angle it was dragged to for the account", function()
    api.CursorOnMinimap = function() return 0, 100, 0, 0, 70 end
    local b = made.TauracleMinimapButton
    b.scripts.OnDragStart()
    b.scripts.OnUpdate()
    b.scripts.OnDragStop()
    expect(account._minimapAngle).to_equal(90)
  end)
end)
