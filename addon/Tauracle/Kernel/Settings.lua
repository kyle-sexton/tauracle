local _, ns = ...

local GROUPS = { "Questing", "Route", "Gear", "Training and Talents", "Gathering", "Map: towns and services", "Combat", "Automation", "Display" }
local GOALS = { "fast", "safe", "complete" }
local TARGETS = { account = true, character = true }
local SEEDED = "_seededFromCharacter"
local SET_UP = "_setUp"

local Settings = { options = {}, order = {}, listeners = {}, statuses = {} }

local isGroup = {}
for _, group in ipairs(GROUPS) do isGroup[group] = true end

local function option(self, key)
  local o = self.options[key]
  if not o then error("Tauracle: unknown setting " .. tostring(key), 3) end
  return o
end

--- Adds an option: { key, group, label, description, default, recommended = { fast, safe, complete } }, and
--- perCharacter = true for one bound to the character, which then writes to the character unless told otherwise.
--- An option without a kind is a switch (true or false); kind = "set" holds { [key] = true } and names its
--- choices() -> { [key] = label }; its value is replaced whole, never changed in place. kind = "choice" holds one
--- value of its choices() -> { { value, label } }, in menu order; was = { [old value] = choice } reads a value saved
--- before it became a choice (a switch's true or false) as that choice. shown() -> false keeps an option out of the menu.
function Settings:Define(o)
  local function need(ok, what) if not ok then error("Tauracle: setting " .. tostring(o.key) .. " needs " .. what, 3) end end
  need(type(o.key) == "string", "a key")
  need(self.options[o.key] == nil, "a key no other setting has")
  need(isGroup[o.group], "one of the menu's groups")
  need(type(o.label) == "string" and type(o.description) == "string", "a label and a description")
  need(o.default ~= nil, "a default")
  need(type(o.recommended) == "table", "a recommended value per goal")
  for _, goal in ipairs(GOALS) do need(o.recommended[goal] ~= nil, "a recommended value for " .. goal) end
  self.options[o.key] = o
  self.order[#self.order + 1] = o
end

function Settings:Option(key) return self.options[key] end

function Settings:Options(group)
  local list = {}
  for _, o in ipairs(self.order) do
    if group == nil or o.group == group then list[#list + 1] = o end
  end
  return list
end

function Settings:Groups()
  local list = {}
  for _, group in ipairs(GROUPS) do
    if #self:Options(group) > 0 then list[#list + 1] = group end
  end
  return list
end

local function notify(self, key)
  for _, fn in ipairs(self.listeners[key] or {}) do fn() end
end

-- A saved value as the option reads it now: an old one its `was` maps (Define), else itself.
local function upgraded(o, value)
  if o.was and value ~= nil and o.was[value] ~= nil then return o.was[value] end
  return value
end

-- What this character sees, through anything with the store's Read.
local function resolve(o, reader)
  local value = reader:Read(o.key, "character")
  if value == nil then value = reader:Read(o.key, "account") end
  if value == nil then return o.default end
  return upgraded(o, value)
end

local function applying(self, adapter)
  local function write(keys, value, target)
    local before = {}
    for i, key in ipairs(keys) do before[i] = resolve(self.options[key], adapter) end
    for _, key in ipairs(keys) do adapter:Write(key, value, target) end
    for i, key in ipairs(keys) do
      if resolve(self.options[key], adapter) ~= before[i] then notify(self, key) end
    end
  end
  return {
    Read = function(_, key, target) return adapter:Read(key, target) end,
    Write = function(_, key, value, target) write({ key }, value, target) end,
    Reset = function(_, keys, _, target) write(keys, nil, target) end,
  }
end

local function bound(self)
  if not self.store then error("Tauracle: the settings store is not bound yet", 3) end
end

local function checked(target)
  if not TARGETS[target] then error("Tauracle: no settings target called " .. tostring(target), 3) end
  return target
end

function Settings:Use(adapter, ...)
  local store = applying(self, adapter)
  for i = select("#", ...), 1, -1 do store = select(i, ...)(store) end
  self.adapter, self.store = adapter, store
end

function Settings:Get(key)
  local o = option(self, key)
  if not self.store then return o.default end
  return resolve(o, self.store)
end

function Settings:Value(key, target)
  local o = option(self, key)
  if checked(target) == "character" then return self:Get(key) end
  local value = self.store and self.store:Read(key, "account")
  if value == nil then return o.default end
  return upgraded(o, value)
end

function Settings:Overridden(key)
  option(self, key)
  return self.store ~= nil and self.store:Read(key, "character") ~= nil
end

function Settings:Set(key, value, target)
  local o = option(self, key)
  target = checked(target or (o.perCharacter and "character" or "account"))
  bound(self)
  self.store:Write(key, value, target)
end

function Settings:ClearOverride(key) self:Reset(key, "character") end

function Settings:Reset(scope, target)
  local keys = {}
  if self.options[scope] then
    keys[1] = scope
  elseif scope == "all" or isGroup[scope] then
    for _, o in ipairs(self:Options(scope ~= "all" and scope or nil)) do keys[#keys + 1] = o.key end
  else
    error("Tauracle: no setting or group called " .. tostring(scope), 2)
  end
  target = checked(target or "account")
  bound(self)
  self.store:Reset(keys, scope, target)
end

function Settings:OnChange(key, fn)
  local list = self.listeners[key]
  if not list then
    list = {}
    self.listeners[key] = list
  end
  list[#list + 1] = fn
end

function Settings:SetStatus(key, text)
  option(self, key)
  self.statuses[key] = text
end

function Settings:Status(key) return self.statuses[key] end

function Settings:Migrate(character)
  if type(character) ~= "table" or (tonumber(character.settingsMigrated) or 0) >= 2 then return 0 end
  local adapter, moved = self.adapter, 0
  local seeding = adapter:Read(SEEDED, "account") == nil
  local features = type(character.features) == "table" and character.features or {}
  for _, o in ipairs(self.order) do
    local value = features[o.key]
    if type(value) == "boolean" then value = upgraded(o, value) else value = nil end
    if value ~= nil and (seeding or value ~= resolve(o, adapter)) then
      adapter:Write(o.key, value, seeding and "account" or "character")
      moved = moved + 1
    end
  end
  adapter:Write(SEEDED, true, "account")
  character.settingsMigrated = 2
  return moved
end

function Settings:AccountSetUp()
  if not self.adapter then return false end
  if self.adapter:Read(SET_UP, "account") ~= nil then return true end
  for _, o in ipairs(self.order) do
    if self.adapter:Read(o.key, "account") ~= nil then return true end
  end
  return false
end

function Settings:MarkSetUp()
  bound(self)
  self.adapter:Write(SET_UP, true, "account")
end

function Settings:Remembered(name)
  return self.adapter and self.adapter:Read("_" .. name, "account")
end

function Settings:Remember(name, value)
  bound(self)
  self.adapter:Write("_" .. name, value, "account")
end

function Settings.CombatDeferred(store)
  return {
    Read = function(_, key, target) return store:Read(key, target) end,
    Write = function(_, key, value, target) ns.CombatQueue:Run(function() store:Write(key, value, target) end) end,
    Reset = function(_, keys, scope, target) ns.CombatQueue:Run(function() store:Reset(keys, scope, target) end) end,
  }
end

function Settings.Journaled(store)
  return {
    Read = function(_, key, target) return store:Read(key, target) end,
    Write = function(_, key, value, target)
      store:Write(key, value, target)
      ns.Journal:Append("setting", key, { [key] = value, scope = key, target = target })
    end,
    Reset = function(_, keys, scope, target)
      store:Reset(keys, scope, target)
      ns.Journal:Append("setting", scope, { scope = scope, target = target })
    end,
  }
end

ns.Settings = Settings
ns.Boot:Step("Kernel\\Settings.lua")
