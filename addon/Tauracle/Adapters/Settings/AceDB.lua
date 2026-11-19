-- A settings adapter over AceDB-3.0 (Vendor/Libs, copied from RXPGuides by tools/vendor.mjs). The values live in
-- the profile of the SavedVariables table it is given, with each option's default registered, so AceDB drops a
-- value equal to its default at logout. No default profile is passed: AceDB then gives each character its own
-- profile (true would share one "Default" profile), so two characters never share settings.
local _, ns = ...

local AceDB = {}
AceDB.__index = AceDB

--- `lib` is the AceDB-3.0 library, `savedVariables` the TOC's SavedVariables name, `options` the port's options.
function AceDB.New(lib, savedVariables, options)
  local defaults = {}
  for _, o in ipairs(options) do defaults[o.key] = o.default end
  return setmetatable({ db = lib:New(savedVariables, { profile = defaults }) }, AceDB)
end

function AceDB:Read(key) return self.db.profile[key] end
function AceDB:Write(key, value) self.db.profile[key] = value end

ns.SettingsAdapters = ns.SettingsAdapters or {}
ns.SettingsAdapters.AceDB = AceDB
ns.Boot:Step("Adapters\\Settings\\AceDB.lua")
