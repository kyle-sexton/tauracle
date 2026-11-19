-- Notices: the once-per-event lines a slice wants the player to see (new skills at the trainer, the gear check
-- finished). Each one is kept for the Now tab of the Tauracle window and lights the minimap button until the player
-- reads it; it reaches chat too only while the "Chat notices" switch (Features/Settings/Options.lua) is on.
local _, ns = ...

local api = ns.ClientApi

local CAP = 20

local Notices = { items = {}, unread = 0, listeners = {} }

local function changed(self)
  for _, fn in ipairs(self.listeners) do fn() end
end

--- Keeps the notice, newest first, and prints it when chat notices are on.
function Notices:Say(text)
  table.insert(self.items, 1, { time = api.Now(), text = text })
  self.items[CAP + 1] = nil
  self.unread = self.unread + 1
  if ns.Settings:Get("chatNotices") then api.Print(text) end
  changed(self)
end

--- The kept notices, newest first: { time, text }.
function Notices:Recent() return self.items end

--- How many notices came since the player last read them.
function Notices:Unread() return self.unread end

function Notices:MarkRead()
  if self.unread == 0 then return end
  self.unread = 0
  changed(self)
end

--- Calls fn() after a notice arrives or the notices are read.
function Notices:OnChange(fn) self.listeners[#self.listeners + 1] = fn end

ns.Notices = Notices
ns.Boot:Step("Kernel\\Notices.lua")
