local _, ns = ...

local api = ns.ClientApi

local CAP = 20

local Notices = { items = {}, unread = 0, listeners = {} }

local function changed(self)
  for _, fn in ipairs(self.listeners) do
    fn()
  end
end

function Notices:Say(text)
  table.insert(self.items, 1, { time = api.Now(), text = text })
  self.items[CAP + 1] = nil
  self.unread = self.unread + 1
  if ns.Settings:Get("chatNotices") then api.Print(text) end
  changed(self)
end

function Notices:Recent() return self.items end

function Notices:Unread() return self.unread end

function Notices:MarkRead()
  if self.unread == 0 then return end
  self.unread = 0
  changed(self)
end

function Notices:OnChange(fn) self.listeners[#self.listeners + 1] = fn end

ns.Notices = Notices
ns.Boot:Step("Kernel\\Notices.lua")
