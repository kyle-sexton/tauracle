-- Sends the player's own learned spots, and the player's "Wrong spot" disputes, to the group and guild over the addon
-- channel, and takes other players' spots and disputes in through Features/Quests/Share.lua's checks, while "Share
-- learned spots" is on. Only the player's own spots are sent, never a shared or Next Step one ("Seen it" stays on this
-- client), so one player's spot never comes back as a second sender's. Messages leave one
-- a second; a new group member gets the 100 newest own spots, at most once in ten minutes.
local _, ns = ...

local api = ns.ClientApi
local Share = ns.QuestShare

local Sync = { queue = {}, sending = false, groupSize = 0, lastFull = nil, areas = {}, told = {} }
local FULL_EVERY, FULL_COUNT, SEND_GAP = 600, 100, 1

local function on() return ns.Features:IsOn("shareSpots") end

local function channels()
  local out = {}
  local group = api.GroupChannel()
  if group then out[#out + 1] = group end
  if api.InGuild() then out[#out + 1] = "GUILD" end
  return out
end

-- The next message is scheduled before this one leaves, so a failed send never stops the queue.
local function drain()
  local item = table.remove(Sync.queue, 1)
  if not item then
    Sync.sending = false
    return
  end
  api.After(SEND_GAP, api.Protect("spot sharing", drain))
  api.SendAddon(Share.PREFIX, item.text, item.channel)
end

--- Queues own spots ({ questId, index, inst, x, y, sub? }) for every channel the player is on now.
function Sync:Send(entries)
  if not on() or #entries == 0 then return 0 end
  local count = 0
  for _, channel in ipairs(channels()) do
    for _, text in ipairs(Share.Pack(entries)) do
      self.queue[#self.queue + 1] = { channel = channel, text = text }
      count = count + 1
    end
  end
  if count > 0 and not self.sending then
    self.sending = true
    drain()
  end
  return count
end

--- A spot the player just learned, or the player's dispute of a shared spot (Share:Wrong).
function Sync:Offer(entry) return self:Send({ entry }) end

-- The newest own spots, as entries.
local function newest(count)
  local list = {}
  for key, s in pairs(ns.QuestSpots:Own()) do
    local q, i = string.match(key, "^(%d+):o(%d+)$")
    if q and s.x then list[#list + 1] = { questId = tonumber(q), index = tonumber(i), inst = s.inst, x = s.x, y = s.y, sub = s.sub, t = s.t or 0 } end
  end
  table.sort(list, function(a, b) return a.t > b.t end)
  for i = #list, count + 1, -1 do list[i] = nil end
  return list
end

--- On a roster change: a group that grew gets the newest own spots, unless that was sent in the last ten minutes.
function Sync:Roster()
  local size = #api.GroupNames()
  local grew = size > self.groupSize
  self.groupSize = size
  local now = api.Now()
  if not (grew and on() and api.GroupChannel()) or (self.lastFull and now - self.lastFull < FULL_EVERY) then return end
  self.lastFull = now
  local entries = newest(FULL_COUNT)
  if #entries == 0 then return end
  local channel = api.GroupChannel()
  for _, text in ipairs(Share.Pack(entries)) do self.queue[#self.queue + 1] = { channel = channel, text = text } end
  if not self.sending then
    self.sending = true
    drain()
  end
end

local function member(channel, sender)
  local realm = api.PlayerRealm()
  for _, name in ipairs(channel == "GUILD" and api.GuildNames() or api.GroupNames()) do
    if Share.Name(name, realm) == sender then return true end
  end
  return false
end

-- QuestieDB's spawns for one objective as world points, read once per quest a session.
local function areaPoints(questId, index)
  local key = ns.QuestSpots.Key(questId, index)
  if Sync.areas[key] then return Sync.areas[key] end
  local answer = ns.Sources and ns.Sources:Ask("QuestSource", "Quest", questId)
  local q = answer and answer.value
  local objective = q and q.objectives and q.objectives[index]
  for _, o in ipairs(q and q.extraObjectives or {}) do
    if not objective and o.index == index then objective = o end
  end
  local points = {}
  for _, p in ipairs(objective and objective.points or {}) do
    local x, y, inst = api.MapToWorld(p.uiMapId, p.x, p.y)
    if x then points[#points + 1] = { x = x, y = y, inst = inst } end
  end
  Sync.areas[key] = points
  return points
end

--- Whether a shared spot lies within the objective's known area; false when QuestieDB knows no spawn for it.
function Sync.InArea(questId, index, spot)
  for _, p in ipairs(areaPoints(questId, index)) do
    local d = ns.QuestSpots.Distance2(p, spot)
    if d and d <= Share.AREA_YARDS * Share.AREA_YARDS then return true end
  end
  return false
end

--- One received addon message.
function Sync:Receive(prefix, text, channel, sender)
  if prefix ~= Share.PREFIX or not on() then return 0 end
  local kept, why = Share.Receive(Share:Store(), text, { channel = channel, sender = sender, now = api.Now() },
    { self = api.PlayerName(), realm = api.PlayerRealm(), member = member, area = Sync.InArea })
  -- One entry per sender and outcome a session: a sender cannot fill the Journal.
  local told = tostring(sender) .. ":" .. tostring(kept > 0) .. ":" .. tostring(why)
  if why ~= "self" and why ~= "channel" and (kept > 0 or why) and not self.told[told] then
    self.told[told] = true
    ns.Journal:Append("spots-received", tostring(sender), { kept = kept, refused = why, channel = channel })
  end
  if kept > 0 and ns.QuestObjectives then ns.QuestObjectives:Refresh() end
  return kept
end

ns.Events:On("PLAYER_LOGIN", function()
  api.RegisterAddonPrefix(Share.PREFIX)
  api.RequestGuildRoster()
  local store = Share:Store()
  local dropped = Share.Tidy(store, api.PlayerName(), api.PlayerRealm())
  if dropped > 0 then ns.Journal:Append("spots-own-dropped", "sharedSpots", { dropped = dropped }) end
  Share.Prune(store, api.Now())
end)
ns.Events:On("CHAT_MSG_ADDON", function(prefix, text, channel, sender) Sync:Receive(prefix, text, channel, sender) end)
ns.Events:On("GROUP_ROSTER_UPDATE", function() Sync:Roster() end)

ns.QuestSync = Sync
ns.Boot:Step("Features\\Quests\\Sync.lua")
