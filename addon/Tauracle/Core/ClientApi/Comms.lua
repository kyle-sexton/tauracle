-- Addon messages to the group and guild (hidden addon-to-addon text, not chat), and who is in the group and guild.
-- Used to share learned spots (Features/Quests/Sync.lua).
local _, ns = ...
local ClientApi = ns.ClientApi
local plain = ClientApi.plain

--- Registers the prefix this client receives addon messages for; true when the game accepted it.
function ClientApi.RegisterAddonPrefix(prefix)
  local register = C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix
  if not register then return false end
  return register(prefix) ~= false
end

--- Sends an addon message (at most 255 bytes) on "PARTY", "RAID" or "GUILD"; true when the game took it. A refusal
--- (a throttle, a channel the player just left) is returned, never raised.
function ClientApi.SendAddon(prefix, text, channel)
  local send = C_ChatInfo and C_ChatInfo.SendAddonMessage
  if not send then return false end
  local ok, result = pcall(send, prefix, text, channel)
  return ok and result ~= false
end

--- "RAID" or "PARTY" while the player is in a group, else nil.
function ClientApi.GroupChannel()
  if plain(IsInRaid()) then return "RAID" end
  if plain(IsInGroup()) then return "PARTY" end
  return nil
end

function ClientApi.InGuild() return plain(IsInGuild()) == true end

--- The player's realm as the game writes it in "Name-Realm" (no spaces): GetNormalizedRealmName, else GetRealmName
--- without its spaces and hyphens; nil when neither answers.
function ClientApi.PlayerRealm()
  local realm = plain(GetNormalizedRealmName and GetNormalizedRealmName())
  if type(realm) ~= "string" or realm == "" then realm = plain(GetRealmName and GetRealmName()) end
  if type(realm) ~= "string" then return nil end
  realm = string.gsub(realm, "[%s%-]", "")
  return realm ~= "" and realm or nil
end

--- The names of the other group members, each "Name" or "Name-Realm" as the game gives them.
function ClientApi.GroupNames()
  local out = {}
  local raid = plain(IsInRaid())
  local count = plain(GetNumGroupMembers()) or 0
  for i = 1, raid and count or math.max(count - 1, 0) do
    local name, realm = UnitName((raid and "raid" or "party") .. i)
    name, realm = plain(name), plain(realm)
    if name then out[#out + 1] = (realm and realm ~= "") and (name .. "-" .. realm) or name end
  end
  return out
end

--- Asks the server for the guild roster (the game answers at most every ten seconds); GuildNames reads it.
function ClientApi.RequestGuildRoster()
  if not plain(IsInGuild()) then return end
  local request = (C_GuildInfo and C_GuildInfo.GuildRoster) or GuildRoster
  if request then request() end
end

--- The names in the guild roster the client holds, "Name-Realm"; empty outside a guild or before the roster arrives.
function ClientApi.GuildNames()
  local out = {}
  if not plain(IsInGuild()) then return out end
  for i = 1, plain(GetNumGuildMembers()) or 0 do
    local name = plain((GetGuildRosterInfo(i)))
    if name then out[#out + 1] = name end
  end
  return out
end

ns.Boot:Step("Core\\ClientApi\\Comms.lua")
