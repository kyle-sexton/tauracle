-- Game-event fan-out. Handlers register by name; Attach (called once at load) wires a frame to the game.
-- An event this client does not have is skipped and listed (Events.skipped, the boot trace), never registered:
-- the game raises an error for it, which would leave every event unwired.
local _, ns = ...

local Events = { handlers = {}, skipped = {} }

local function register(self, event)
  if ns.ClientApi.IsEventKnown(event) then
    self.frame:RegisterEvent(event)
  else
    self.skipped[#self.skipped + 1] = event
    ns.Boot:Step("skipped-event:" .. event)
  end
end

function Events:On(event, handler)
  local list = self.handlers[event]
  if not list then
    list = {}
    self.handlers[event] = list
    if self.frame then register(self, event) end
  end
  list[#list + 1] = ns.ClientApi.Protect(event, handler)
end

function Events:Dispatch(event, ...)
  for _, handler in ipairs(self.handlers[event] or {}) do handler(...) end
end

function Events:Attach()
  self.frame = ns.ClientApi.CreateFrame("Frame")
  self.frame:SetScript("OnEvent", function(_, event, ...) Events:Dispatch(event, ...) end)
  self.frame:SetScript("OnUpdate", function(frame)
    frame:SetScript("OnUpdate", nil)
    ns.Boot:Flush()
  end)
  local names = {}
  for event in pairs(self.handlers) do names[#names + 1] = event end
  table.sort(names)
  for _, event in ipairs(names) do register(self, event) end
  ns.Boot:Step("events-wired")
end

ns.Events = Events
ns.Boot:Step("Core\\Events.lua")
