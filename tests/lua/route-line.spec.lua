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
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Quests/Options.lua
-- loads: addon/Tauracle/Features/Gear/Options.lua
-- loads: addon/Tauracle/Features/Training/Options.lua
-- loads: addon/Tauracle/Features/Talents/Options.lua
-- loads: addon/Tauracle/Features/Gathering/Options.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Automation/Options.lua
-- loads: addon/Tauracle/Features/Settings/Options.lua
-- loads: addon/Tauracle/Features/CombatSetup/Options.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Display/MapPins.lua
-- loads: addon/Tauracle/Display/RouteLine.lua
-- loads: addon/Tauracle/Display/Arrow.lua
-- loads: tests/fixtures/route/Route.lua
-- loads: addon/Tauracle/Sources/RestedXP/Adapter.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua
-- loads: addon/Tauracle/Features/Route/State.lua
-- loads: addon/Tauracle/Features/Route/Trips.lua
-- loads: addon/Tauracle/Features/Route/Aim.lua
-- loads: addon/Tauracle/Features/Route/Stops.lua
-- loads: addon/Tauracle/Features/Route/View.lua
-- loads: addon/Tauracle/Features/Route/Service.lua
-- loads: addon/Tauracle/Features/Route/Choices.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi

local frames = {}
local function fake(kind)
  local object = { kind = kind, shown = false, scripts = {}, over = false, alpha = 1 }
  object.SetText = function(self, text) self.text = text end
  object.Show = function(self) self.shown = true end
  object.Hide = function(self) self.shown = false end
  object.IsShown = function(self) return self.shown end
  object.IsMouseOver = function(self) return self.over end
  object.SetAlpha = function(self, a) self.alpha = a end
  object.SetScript = function(self, name, fn) self.scripts[name] = fn end
  object.SetPoint = function(self, ...) self.point = { ... } end
  object.GetPoint = function() return "TOPLEFT", nil, "BOTTOMLEFT", 300, 500 end
  object.StartMoving = function(self) self.moving = true end
  object.CreateFontString = function() return fake("FontString") end
  object.CreateTexture = function() return fake("Texture") end
  return setmetatable(object, {
    __index = function()
      return function() end
    end,
  })
end
api.CreateFrame = function(_, name)
  local frame = fake("Frame")
  frame.name = name
  frames[#frames + 1] = frame
  return frame
end
api.Global = function() return fake("UIParent") end

local inCombat = false
api.InCombat = function() return inCombat end
api.Now = function() return 1 end
api.After = function(_, fn) fn() end
api.PlayerClass = function() return "DRUID" end
api.PlayerRaceFile = function() return "Tauren" end
api.PlayerFaction = function() return "Horde" end
api.PlayerGender = function() return "MALE" end
api.Locale = function() return "enUS" end
api.PlayerLevel = function() return 1 end
api.PlayerXP = function() return 0, 1000 end
api.IsQuestCompleted = function() return false end
api.IsQuestInLog = function() return false end
api.IsQuestComplete = function() return false end
api.QuestObjectiveDone = function() return false end
api.MapPosFromWorld = function() return nil end
api.MapName = function() return "Mulgore" end
api.PlayerMapPosition = function() return nil end
api.WorldVector = function() return 0, 10 end
ns.MapPins.renderer = { Clear = function() end, Draw = function() end, Highlight = function() end }

TauracleCharacter = { mode = "fast" }
TauracleJournal = nil
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.RestedXP)
registry:Load()
ns.Sources = registry

local DOT = " \194\183 "
local FIRST = "|cffffd1002|r" .. DOT .. "Accept 747"

describe("Route line text", function()
  it(
    "shows the step and where it is",
    function()
      expect(ns.RouteLine.Text({ text = "Kill Plainstriders", where = "Mulgore 47.4, 83.1" })).to_equal(
        "Route: Kill Plainstriders (Mulgore 47.4, 83.1)"
      )
    end
  )

  it(
    "puts each warning before the step, marked Careful",
    function()
      expect(ns.RouteLine.Text({ text = "Kill Plainstriders", careful = { "They hit hard", "Elites nearby" } })).to_equal(
        "Careful: They hit hard\nCareful: Elites nearby\nRoute: Kill Plainstriders"
      )
    end
  )
end)

describe("Route step frame", function()
  it("draws one named frame with the step on one line, and the arrow under it labeled with the step", function()
    ns.Facade.Route.lastId = nil
    ns.Facade.Route:Refresh()
    expect(#frames).to_equal(2)
    expect(frames[1].name).to_equal("TauracleRouteLine")
    expect(frames[2].name).to_equal("TauracleArrow")
    expect(ns.Arrow.target.uiMapId ~= nil).to_equal(true)
    expect(ns.RouteLine.frame.text.text).to_equal(FIRST)
    expect(ns.RouteLine.frame.shown).to_equal(true)
    expect(ns.Arrow.frame.text.text).to_equal("Step 2" .. DOT .. "10 yd")
    expect(rawequal(ns.Arrow.frame.point[2], ns.RouteLine.frame)).to_equal(true)
  end)

  it("shows the survival route's first warning under the step in safe mode", function()
    TauracleCharacter = { mode = "fast", safe = true }
    ns.Facade.Route:Refresh()
    local lines = {}
    for line in string.gmatch(ns.RouteLine.frame.text.text, "[^\n]+") do
      lines[#lines + 1] = line
    end
    expect(lines[2]).to_equal("|cffff8040Careful:|r Stay away from the Battleboars")
    TauracleCharacter = { mode = "fast" }
    ns.Facade.Route:Refresh()
  end)

  it(
    "opens on hover to the guide's full text, the next steps and the buttons, and closes once the cursor leaves both",
    function()
      local f = ns.RouteLine.frame
      f.over = true
      f.scripts.OnEnter(f)
      local d = ns.RouteLine.detail
      expect(d.shown).to_equal(true)
      expect(string.find(d.text.text, "Talk to Grull Hawkwind - Accept 747 (Mulgore 44.9, 77.1)", 1, true)).to_equal(1)
      expect(string.find(d.text.text, "|cffffd100Next|r\n", 1, true) ~= nil).to_equal(true)
      expect(d.skip.text).to_equal("Skip step")
      f.over, d.over = false, true
      f.scripts.OnLeave(f)
      expect(d.shown).to_equal(true)
      d.over = false
      d.skip.scripts.OnLeave(d.skip)
      expect(d.shown).to_equal(false)
    end
  )

  it(
    "skips the step from the panel as the Now tab does, without opening the window; the gear opens Settings",
    function()
      local opened = {}
      ns.Facade.Window = { Open = function(_, tab) opened[#opened + 1] = tab end, Refresh = function() end }
      local before = ns.Facade.Route:Current().value.id
      local f = ns.RouteLine.frame
      f.scripts.OnEnter(f)
      ns.RouteLine.detail.skip.scripts.OnClick(ns.RouteLine.detail.skip)
      expect(ns.Facade.Route:Current().value.id ~= before).to_equal(true)
      expect(ns.RouteLine.frame.text.text ~= FIRST).to_equal(true)
      expect(#opened).to_equal(0)
      ns.RouteChoices:Unskip()
      ns.Facade.Route.lastId = false
      ns.Facade.Route:Refresh()
      expect(ns.RouteLine.frame.text.text).to_equal(FIRST)
      ns.RouteLine.detail.gear.scripts.OnClick(ns.RouteLine.detail.gear)
      expect(opened).to_equal({ "settings" })
      ns.Facade.Window = nil
      ns.RouteLine:Expand(false)
    end
  )

  it("keeps the place it is dragged to, and does not move while locked", function()
    local f = ns.RouteLine.frame
    f.scripts.OnDragStart(f)
    expect(f.moving).to_equal(true)
    f.scripts.OnDragStop(f)
    expect(ns.Settings:Remembered("stepFrame")).to_equal({
      point = "TOPLEFT",
      relativePoint = "BOTTOMLEFT",
      x = 300,
      y = 500,
    })
    f.moving = false
    ns.Features:Set("stepFrameLocked", true)
    f.scripts.OnDragStart(f)
    expect(f.moving).to_equal(false)
    ns.Features:Set("stepFrameLocked", false)
  end)

  it("holds changes in combat and shows only the latest once combat ends", function()
    ns.Facade.Route:Refresh()
    local before = ns.RouteLine.frame.text.text
    inCombat = true
    ns.RouteLine:Show({ text = "first" })
    ns.RouteLine:Show({ text = "second" })
    expect(ns.RouteLine.frame.text.text).to_equal(before)
    expect(#ns.CombatQueue.pending).to_equal(1)
    inCombat = false
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    expect(ns.RouteLine.frame.text.text).to_equal("second")
    ns.Facade.Route.lastId = false
    ns.Facade.Route:Refresh()
  end)

  it("hides with the arrow in combat when its switch is on, and comes back after", function()
    ns.Events:Dispatch("PLAYER_REGEN_DISABLED")
    expect(ns.RouteLine.frame.shown).to_equal(true)
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    ns.Features:Set("stepFrameCombatHide", true)
    ns.Events:Dispatch("PLAYER_REGEN_DISABLED")
    expect(ns.RouteLine.frame.shown).to_equal(false)
    expect(ns.Arrow.frame.alpha).to_equal(0)
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    expect(ns.RouteLine.frame.shown).to_equal(true)
    expect(ns.Arrow.frame.alpha).to_equal(1)
    ns.Features:Set("stepFrameCombatHide", false)
  end)

  local function onStep(step, body)
    local route = ns.Facade.Route
    local real, inLog = route.Current, api.IsQuestInLog
    route.Current = function() return { value = step, steps = { step }, position = 1 } end
    api.IsQuestInLog = function(q) return q == 747 end
    local ok, err = pcall(body, route)
    route.Current, api.IsQuestInLog = real, inLog
    route.lastId = false
    route:Refresh()
    if not ok then error(err, 0) end
  end

  it("repaints an objective's count on a quest log update with no new step", function()
    local step = {
      id = "x#9",
      index = 9,
      text = "Kill Plainstriders",
      elements = { { kind = "complete", questId = 747, objective = 1 } },
      warnings = {},
      guards = {},
    }
    onStep(step, function(route)
      local done = 2
      api.QuestObjectiveProgress = function() return "Plainstrider Beak: " .. done .. "/7", done, 7 end
      ns.RouteLine:Show(route:View(step))
      expect(ns.RouteLine.frame.text.text).to_equal(
        "|cffffd1009|r" .. DOT .. "Kill Plainstriders" .. DOT .. "Plainstrider Beak 2/7"
      )
      done = 3
      ns.Events:Dispatch("QUEST_LOG_UPDATE")
      expect(ns.RouteLine.frame.text.text).to_equal(
        "|cffffd1009|r" .. DOT .. "Kill Plainstriders" .. DOT .. "Plainstrider Beak 3/7"
      )
    end)
  end)

  it(
    "says how the guide does the step's open quest, in the frame and the hover, and nothing once it is done",
    function()
      local clear = "Clear the mobs around the bonfire, then light it, then kill Arikara. Loot her"
      local step = {
        id = "x#9",
        index = 9,
        warnings = {},
        guards = {},
        elements = {
          { kind = "use", itemId = 1, text = "For mages only", filter = "Mage" },
          { kind = "use", itemId = 12785, text = clear },
          { kind = "complete", questId = 747, objective = 1, text = "Arikara" },
        },
      }
      onStep(step, function(route)
        api.QuestObjectiveProgress = function() return "", 0, 1 end
        ns.RouteLine:Show(route:View(step))
        expect(ns.RouteLine.frame.text.text).to_equal(
          "|cffffd1009|r"
            .. DOT
            .. "Arikara"
            .. DOT
            .. "0/1\n|cff9d9d9dClear the mobs around the bonfire, then light it, then kill Arikara...|r"
        )
        ns.RouteLine:Expand(true)
        expect(string.find(ns.RouteLine.detail.text.text, clear .. " - Arikara", 1, true)).to_equal(1)
        ns.RouteLine:Expand(false)
        api.IsQuestComplete = function() return true end
        expect(route:View(step).how).to_be_nil()
        api.IsQuestComplete = function() return false end
      end)
    end
  )

  it("hides when there is no step, and the route is off in complete mode", function()
    TauracleCharacter = { mode = "complete" }
    ns.Facade.Route:Refresh()
    expect(ns.RouteLine.frame.shown).to_equal(false)
    TauracleCharacter = { mode = "fast" }
  end)

  it("hides when its switch is off, and draws the step again when switched on", function()
    ns.Facade.Route:Refresh()
    expect(ns.RouteLine.frame.shown).to_equal(true)
    ns.Features:Set("routeLine", false)
    expect(ns.RouteLine.frame.shown).to_equal(false)
    ns.Features:Set("routeLine", true)
    expect(ns.RouteLine.frame.shown).to_equal(true)
  end)

  it("hides the arrow alone when its switch is off", function()
    ns.Features:Set("routeArrow", false)
    expect(ns.Arrow.frame.shown).to_equal(false)
    expect(ns.RouteLine.frame.shown).to_equal(true)
    ns.Features:Set("routeArrow", true)
    expect(ns.Arrow.frame.shown).to_equal(true)
  end)
end)

describe("Route step frame play mode line", function()
  it("shows the mode dimmed under the step, and a click on it cycles the player's choice", function()
    ns.Facade.Route:Refresh()
    expect(ns.RouteLine.modeButton).to_be_nil()
    local cycled = 0
    ns.Facade.Context = { NextChoice = function() cycled = cycled + 1 end }
    ns.RouteLine:SetMode("Mode: Group (Dungeon, tank)")
    local b = ns.RouteLine.modeButton
    expect({ b.shown, b.text.text }).to_equal({ true, "|cff9d9d9dMode: Group (Dungeon, tank)|r" })
    b.scripts.OnClick()
    expect(cycled).to_equal(1)
    ns.RouteLine:SetMode(nil)
    expect(b.shown).to_equal(false)
    ns.Facade.Context = nil
  end)
end)
