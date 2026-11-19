-- A settings adapter over a plain table: the specs' store, and the game's when AceDB-3.0 did not load (the
-- values then last until /reload).
local _, ns = ...

local Memory = {}
Memory.__index = Memory

function Memory.New(values) return setmetatable({ values = values or {} }, Memory) end
function Memory:Read(key) return self.values[key] end
function Memory:Write(key, value) self.values[key] = value end

ns.SettingsAdapters = ns.SettingsAdapters or {}
ns.SettingsAdapters.Memory = Memory
ns.Boot:Step("Adapters\\Settings\\Memory.lua")
