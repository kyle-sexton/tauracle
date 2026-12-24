-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Automation/Options.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Display/RouteLine.lua
-- loads: addon/Tauracle/Features/Automation/Helpers.lua

local ns = __addon_ns
local api = ns.ClientApi
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
TauracleJournal = nil
api.Now = function() return 1 end
api.InCombat = function() return false end
ns.Journal:Init()
local RouteLine, Helpers = ns.RouteLine, ns.Facade.Helpers

local function box(left, top, width, height)
  return { left = left, right = left + width, top = top, bottom = top - height }
end
local function centered(top, width, height) return box(-width / 2, top, width, height) end
local function overlap(a, b) return a.left < b.right and b.left < a.right and a.bottom < b.top and b.bottom < a.top end

local ONE_LINE_STEP, EIGHT_LINE_STEP, LONG_PANEL = 24, 124, 500
local ARROW_SIZE, UNDER_STEP, LABEL_GAP, LABEL_HEIGHT = 28, 4, 2, 14
local FLIGHT_TIMER = { width = 220, height = 22 }
local ALERT = { top = -160, width = 800, height = 90 }
local BAR_HEIGHT = 36

local function others(height, expanded, arrow)
  local step = RouteLine.DefaultRect()
  local bottom = step.top - height
  local out = {
    step = box(step.left, step.top, step.right - step.left, height),
    alert = centered(ALERT.top, ALERT.width, ALERT.height),
    flightTimer = centered(bottom - UNDER_STEP, FLIGHT_TIMER.width, FLIGHT_TIMER.height),
  }
  if expanded then out.panel = box(step.left, bottom + 1, RouteLine.WIDTH, LONG_PANEL) end
  if arrow then
    out.arrow = centered(bottom - UNDER_STEP, ARROW_SIZE, ARROW_SIZE)
    out.arrowLabel = centered(bottom - UNDER_STEP - ARROW_SIZE - LABEL_GAP, RouteLine.WIDTH, LABEL_HEIGHT)
  end
  return out
end

describe("Tauracle's frames near the top center by default", function()
  for _, height in ipairs({ ONE_LINE_STEP, EIGHT_LINE_STEP }) do
    for _, expanded in ipairs({ false, true }) do
      for _, arrow in ipairs({ false, true }) do
        local name = string.format(
          "leave the quest item bar clear with the step frame %d tall, %s, %s the arrow",
          height,
          expanded and "expanded" or "collapsed",
          arrow and "with" or "without"
        )
        it(name, function()
          local hits = {}
          for _, half in ipairs({ 512, 683 }) do
            for buttons = 1, 6 do
              local x, y = Helpers.Layout(RouteLine:Rect(nil), half, Helpers.Width(buttons))
              local bar = box(x, y, Helpers.Width(buttons), BAR_HEIGHT)
              for frame, r in pairs(others(height, expanded, arrow)) do
                if overlap(bar, r) then
                  hits[#hits + 1] = frame .. " at " .. half * 2 .. " wide, " .. buttons .. " buttons"
                end
              end
              if bar.right > half then
                hits[#hits + 1] = "off screen at " .. half * 2 .. " wide, " .. buttons .. " buttons"
              end
            end
          end
          expect(hits).to_equal({})
        end)
      end
    end
  end

  it("would catch the old spot (top center, 140 down), which sat on the arrow and the hover panel", function()
    local old = centered(-140, Helpers.Width(4), BAR_HEIGHT)
    local o = others(ONE_LINE_STEP, true, true)
    expect({ overlap(old, o.arrow), overlap(old, o.panel), overlap(old, o.step) }).to_equal({ true, true, false })
  end)

  it(
    "puts the bar 12 px right of the step frame, level with its top, or left of it when the right side has no room",
    function()
      expect({ Helpers.Layout({ left = -200, right = 200, top = -110 }, 683, 156) }).to_equal({ 212, -110 })
      expect({ Helpers.Layout({ left = 300, right = 700, top = -300 }, 683, 156) }).to_equal({ 132, -300 })
    end
  )
end)

describe("The quest item bar's place in the game", function()
  local parent = { GetWidth = function() return 1024 end, GetHeight = function() return 768 end }
  local step = { left = 312, right = 712, top = 658 }
  local userPlaced = false
  local points = {}
  api.Global = function() return parent end
  api.ItemIcon = function() return 1 end
  api.ItemCount = function() return 0 end
  api.CreateFrame = function(_, name)
    local f = { width = 36, name = name }
    f.IsUserPlaced = function() return userPlaced end
    f.SetWidth = function(self, w) self.width = w end
    f.GetWidth = function(self) return self.width end
    f.SetPoint = function(self, ...)
      if self.name == "TauracleQuestItemBar" then points[#points + 1] = { ... } end
    end
    f.CreateTexture = function()
      return setmetatable({}, {
        __index = function()
          return function() end
        end,
      })
    end
    return setmetatable(f, {
      __index = function()
        return function() end
      end,
    })
  end
  RouteLine.frame = {
    GetLeft = function() return step.left end,
    GetRight = function() return step.right end,
    GetTop = function() return step.top end,
  }

  it("sits right of the step frame and follows it when the player drags the step frame", function()
    Helpers:ShowItems({ { itemId = 10327, role = "route" } })
    expect(points[#points]).to_equal({ "TOPLEFT", parent, "TOP", 212, -110 })
    step.left, step.right, step.top = 112, 512, 558
    RouteLine:Placed()
    expect(points[#points]).to_equal({ "TOPLEFT", parent, "TOP", 12, -210 })
  end)

  it("stays where the player dragged it", function()
    userPlaced = true
    local before = #points
    RouteLine:Placed()
    Helpers:ShowItems({ { itemId = 10327, role = "route" }, { itemId = 12346, role = "log" } })
    expect(#points).to_equal(before)
    userPlaced = false
  end)
end)
