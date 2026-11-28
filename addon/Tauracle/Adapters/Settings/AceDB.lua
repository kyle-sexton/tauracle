local _, ns = ...

local AceDB = {}
AceDB.__index = AceDB

local SECTIONS = { account = "global", character = "char" }

function AceDB.New(lib, savedVariables) return setmetatable({ db = lib:New(savedVariables) }, AceDB) end

function AceDB:Read(key, target) return self.db[SECTIONS[target]][key] end
function AceDB:Write(key, value, target) self.db[SECTIONS[target]][key] = value end

ns.SettingsAdapters = ns.SettingsAdapters or {}
ns.SettingsAdapters.AceDB = AceDB
ns.Boot:Step("Adapters\\Settings\\AceDB.lua")
