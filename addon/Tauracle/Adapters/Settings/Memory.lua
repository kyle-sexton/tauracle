local _, ns = ...

local Memory = {}
Memory.__index = Memory

function Memory.New(account) return setmetatable({ layers = { account = account or {}, character = {} } }, Memory) end
function Memory:Read(key, target) return self.layers[target][key] end
function Memory:Write(key, value, target) self.layers[target][key] = value end

ns.SettingsAdapters = ns.SettingsAdapters or {}
ns.SettingsAdapters.Memory = Memory
ns.Boot:Step("Adapters\\Settings\\Memory.lua")
