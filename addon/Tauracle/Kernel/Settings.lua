-- The settings port (T13). Each slice defines its options in its own Features/<slice>/Options.lua; an adapter
-- (Adapters/Settings/AceDB.lua in the game, Memory.lua in tests) holds the values, wrapped by decorators that
-- share the adapter's shape: Read(key), Write(key, value), Reset(keys, scope). Until Use binds an adapter
-- (Core/Bootstrap.lua, once the save file is loaded), Get answers each option's default.
local _, ns = ...

local GROUPS = { "Questing", "Route", "Gear", "Training and Talents", "Gathering", "Combat", "Automation", "Display" }
local GOALS = { "fast", "safe", "complete" }

local Settings = { options = {}, order = {}, listeners = {}, statuses = {} }

local isGroup = {}
for _, group in ipairs(GROUPS) do isGroup[group] = true end

local function option(self, key)
  local o = self.options[key]
  if not o then error("Tauracle: unknown setting " .. tostring(key), 3) end
  return o
end

--- Adds an option: { key, group, label, description, default, recommended = { fast, safe, complete } }.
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

--- The options in definition order; only one group's when `group` is given.
function Settings:Options(group)
  local list = {}
  for _, o in ipairs(self.order) do
    if group == nil or o.group == group then list[#list + 1] = o end
  end
  return list
end

--- The menu's groups that have at least one option, in menu order.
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

-- The innermost store: writes the adapter, then tells each changed key's listeners.
local function applying(self, adapter)
  return {
    Read = function(_, key) return adapter:Read(key) end,
    Write = function(_, key, value)
      adapter:Write(key, value)
      notify(self, key)
    end,
    Reset = function(_, keys)
      for _, key in ipairs(keys) do adapter:Write(key, nil) end
      for _, key in ipairs(keys) do notify(self, key) end
    end,
  }
end

--- Binds the adapter, wrapped by each decorator given (the first given is the outermost).
function Settings:Use(adapter, ...)
  local store = applying(self, adapter)
  for i = select("#", ...), 1, -1 do store = select(i, ...)(store) end
  self.adapter, self.store = adapter, store
end

function Settings:Get(key)
  local o = option(self, key)
  local value = self.store and self.store:Read(key)
  if value == nil then return o.default end
  return value
end

function Settings:Set(key, value)
  option(self, key)
  if not self.store then error("Tauracle: the settings store is not bound yet", 2) end
  self.store:Write(key, value)
end

--- Returns options to their defaults. Scope: an option key, a group name, or "all".
function Settings:Reset(scope)
  local keys = {}
  if self.options[scope] then
    keys[1] = scope
  elseif scope == "all" or isGroup[scope] then
    for _, o in ipairs(self:Options(scope ~= "all" and scope or nil)) do keys[#keys + 1] = o.key end
  else
    error("Tauracle: no setting or group called " .. tostring(scope), 2)
  end
  if not self.store then error("Tauracle: the settings store is not bound yet", 2) end
  self.store:Reset(keys, scope)
end

--- Calls fn() after the key's value changes (a set or a reset that reached the store).
function Settings:OnChange(key, fn)
  local list = self.listeners[key]
  if not list then
    list = {}
    self.listeners[key] = list
  end
  list[#list + 1] = fn
end

--- A line the options view shows under the option (another addon doing the job, say); nil clears it.
function Settings:SetStatus(key, text)
  option(self, key)
  self.statuses[key] = text
end

function Settings:Status(key) return self.statuses[key] end

--- Moves the switches the character saved before the port (TauracleCharacter.features) into the store, once:
--- the character is marked, so a re-run (or one after a reset) changes nothing. The old table stays. Returns
--- how many switches moved.
function Settings:Migrate(character)
  if type(character) ~= "table" or character.settingsMigrated then return 0 end
  local moved = 0
  if type(character.features) == "table" then
    for _, o in ipairs(self.order) do
      local value = character.features[o.key]
      if type(value) == "boolean" then
        self.adapter:Write(o.key, value)
        moved = moved + 1
      end
    end
  end
  character.settingsMigrated = 1
  return moved
end

--- Decorator: a write or reset made in combat waits until combat ends (Core/CombatQueue.lua).
function Settings.CombatDeferred(store)
  return {
    Read = function(_, key) return store:Read(key) end,
    Write = function(_, key, value) ns.CombatQueue:Run(function() store:Write(key, value) end) end,
    Reset = function(_, keys, scope) ns.CombatQueue:Run(function() store:Reset(keys, scope) end) end,
  }
end

--- Decorator: each change appends a `setting` Journal entry (key=value; a reset, scope=<scope>).
function Settings.Journaled(store)
  return {
    Read = function(_, key) return store:Read(key) end,
    Write = function(_, key, value)
      store:Write(key, value)
      ns.Journal:Append("setting", key, { [key] = value })
    end,
    Reset = function(_, keys, scope)
      store:Reset(keys, scope)
      ns.Journal:Append("setting", scope, { scope = scope })
    end,
  }
end

ns.Settings = Settings
ns.Boot:Step("Kernel\\Settings.lua")
