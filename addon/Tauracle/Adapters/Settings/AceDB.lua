-- A settings adapter over AceDB-3.0 (Vendor/Libs, copied from RXPGuides by tools/vendor.mjs), on an account-wide
-- SavedVariables table: the account's values live in AceDB's `global` section and each character's overrides in
-- its `char` section, which AceDB keys by "<name> - <realm key>". No AceDB defaults are registered: at logout AceDB
-- drops every value equal to its default, which would erase an override that restores an option's default over
-- a different account value. The port answers defaults itself.
local _, ns = ...

local AceDB = {}
AceDB.__index = AceDB

local SECTIONS = { account = "global", character = "char" }

--- `lib` is the AceDB-3.0 library, `savedVariables` the TOC's SavedVariables name.
function AceDB.New(lib, savedVariables) return setmetatable({ db = lib:New(savedVariables) }, AceDB) end

function AceDB:Read(key, target) return self.db[SECTIONS[target]][key] end
function AceDB:Write(key, value, target) self.db[SECTIONS[target]][key] = value end

ns.SettingsAdapters = ns.SettingsAdapters or {}
ns.SettingsAdapters.AceDB = AceDB
ns.Boot:Step("Adapters\\Settings\\AceDB.lua")
