local _, ns = ...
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

ns.RouteFrames = { fake = fake, frames = frames }
