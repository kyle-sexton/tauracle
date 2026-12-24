-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Trainer.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: tests/lua/support/Globals.lua
-- defer: addon/Tauracle/Features/Training/Overlay.lua

local ns = __addon_ns
local api = ns.ClientApi

local overlayOn = true
ns.Features = {
  IsOn = function(_, key) return key == "trainerOverlay" and overlayOn end,
  OnChange = function() end,
}
ns.Journal = { Append = function() end }
ns.Facade:Register("Training", {
  IsIgnored = function() return false end,
  Curated = function() return true end,
  Heard = function() return false end,
  Money = function(copper) return copper .. "c" end,
})
api.InCombat = function() return false end
api.IsClassTrainer = function() return true end
api.Money = function() return 1000 end
api.TrainerServices = function() return { { name = "Moonfire", kind = "available", cost = 300, spellId = 8924 } } end
for _, file in ipairs(__deferred) do
  __deferred[file]("Tauracle", ns)
end

local function trainerWindow()
  local line = { shown = false }
  function line:SetPoint(point, frame, relativePoint)
    if point == "BOTTOMLEFT" then self.above = relativePoint == "TOPLEFT" and frame end
  end
  function line:SetJustifyH() end
  function line:SetText(text) self.text = text end
  function line:Show() self.shown = true end
  function line:Hide() self.shown = false end
  return { line = line, CreateFontString = function() return line end }
end

describe("Trainer window summary", function()
  it(
    "stands above the open class trainer and hides when switched off; UNVERIFIED in the game: open a class trainer who has a spell for you and look for the 'Tauracle: ... to train here' line above the window",
    function()
      local window = trainerWindow()
      ns.TestGlobals.ClassTrainerFrame = window
      ns.Events:Dispatch("TRAINER_SHOW")
      expect(window.line.shown).to_equal(true)
      expect(window.line.above == window).to_equal(true)
      expect(window.line.text).to_equal("Tauracle: 1 to train here, 300c")
      overlayOn = false
      ns.Events:Dispatch("TRAINER_UPDATE")
      expect(window.line.shown).to_equal(false)
    end
  )
end)
