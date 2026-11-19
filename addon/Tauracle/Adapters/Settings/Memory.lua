-- A settings adapter over plain tables: the specs' store, and the game's when AceDB-3.0 did not load (the
-- values then last until /reload). Two adapters given one `account` table stand for two characters on it.
local _, ns = ...

local Memory = {}
Memory.__index = Memory

--- Target "account" reads and writes `account`, target "character" this adapter's own overrides.
function Memory.New(account) return setmetatable({ layers = { account = account or {}, character = {} } }, Memory) end
function Memory:Read(key, target) return self.layers[target][key] end
function Memory:Write(key, value, target) self.layers[target][key] = value end

ns.SettingsAdapters = ns.SettingsAdapters or {}
ns.SettingsAdapters.Memory = Memory
ns.Boot:Step("Adapters\\Settings\\Memory.lua")
