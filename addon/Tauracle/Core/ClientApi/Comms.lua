local _, ns = ...
local ClientApi = ns.ClientApi
local plain = ClientApi.plain

function ClientApi.RegisterAddonPrefix(prefix)
  local register = C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix
  if not register then return false end
  return register(prefix) ~= false
end

function ClientApi.SendAddon(prefix, text, channel)
  local send = C_ChatInfo and C_ChatInfo.SendAddonMessage
  if not send then return false end
  local ok, result = pcall(send, prefix, text, channel)
  return ok and result ~= false
end

function ClientApi.GroupChannel()
  if plain(IsInRaid()) then return "RAID" end
  if plain(IsInGroup()) then return "PARTY" end
  return nil
end

function ClientApi.InGuild() return plain(IsInGuild()) == true end

function ClientApi.PlayerRealm()
  local realm = plain(GetNormalizedRealmName and GetNormalizedRealmName())
  if type(realm) ~= "string" or realm == "" then realm = plain(GetRealmName and GetRealmName()) end
  if type(realm) ~= "string" then return nil end
  realm = string.gsub(realm, "[%s%-]", "")
  return realm ~= "" and realm or nil
end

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

function ClientApi.RequestGuildRoster()
  if not plain(IsInGuild()) then return end
  local request = (C_GuildInfo and C_GuildInfo.GuildRoster) or GuildRoster
  if request then request() end
end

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
