-- Game-event fan-out. Handlers register by name; Attach (called once at load) wires a frame to the game.
local _, ns = ...

local Events = { handlers = {} }

function Events:On(event, handler)
  local list = self.handlers[event]
  if not list then
    list = {}
    self.handlers[event] = list
    if self.frame then self.frame:RegisterEvent(event) end
  end
  list[#list + 1] = ns.ClientApi.Protect(event, handler)
end

function Events:Dispatch(event, ...)
  for _, handler in ipairs(self.handlers[event] or {}) do handler(...) end
end

function Events:Attach()
  self.frame = ns.ClientApi.CreateFrame("Frame")
  for event in pairs(self.handlers) do self.frame:RegisterEvent(event) end
  self.frame:SetScript("OnEvent", function(_, event, ...) Events:Dispatch(event, ...) end)
end

ns.Events = Events
