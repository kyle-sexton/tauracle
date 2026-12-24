local _, ns = ...

local api = ns.ClientApi

local Share = {
  PREFIX = "Tauracle",
  VERSION = "T1",
  MAX_TEXT = 40,
  MAX_MESSAGE = 250,
  AREA_YARDS = 300,
  MERGE_YARDS = 60,
  EXPIRE = 30 * 24 * 3600,
  RATE = 30,
  RATE_WINDOW = 60,
  SESSION = 300,
  CAP = 2000,
  SENDERS = 5,
  CHANNELS = { PARTY = true, RAID = true, GUILD = true },
}

function Share.Plain(text, max)
  if type(text) ~= "string" then return nil end
  text = string.gsub(text, "|c%x%x%x%x%x%x%x%x", "")
  text = string.gsub(text, "|H.-|h(.-)|h", "%1")
  text = string.gsub(text, "|[TAK].-|[tak]", "")
  text = string.gsub(text, "|[rn]", " ")
  text = string.gsub(text, "[|%c]", " ")
  text = string.gsub(string.gsub(text, "%s+", " "), "^ ?(.-) ?$", "%1")
  text = string.sub(text, 1, max)
  return text ~= "" and text or nil
end

function Share.Clean(text)
  return Share.Plain(type(text) == "string" and string.gsub(text, "[;~]", " ") or nil, Share.MAX_TEXT)
end

local function entryText(e)
  if e.dispute then return string.format("D;%d;%d;%d;%.1f;%.1f;", e.questId, e.index, e.inst, e.x, e.y) end
  return string.format("S;%d;%d;%d;%.1f;%.1f;%s", e.questId, e.index, e.inst, e.x, e.y, Share.Clean(e.sub) or "")
end

function Share.Pack(entries)
  local out, current = {}, Share.VERSION
  for _, e in ipairs(entries) do
    local text = entryText(e)
    if #current + 1 + #text > Share.MAX_MESSAGE and current ~= Share.VERSION then
      out[#out + 1] = current
      current = Share.VERSION
    end
    current = current .. "~" .. text
  end
  if current ~= Share.VERSION then out[#out + 1] = current end
  return out
end

local function number(text, lo, hi)
  local n = tonumber(text)
  if not n or n ~= n or n < lo or n > hi then return nil end
  return n
end

local function integer(text, lo, hi)
  local n = number(text, lo, hi)
  return n and math.floor(n) == n and n or nil
end

function Share.Decode(message)
  if type(message) ~= "string" or #message > 255 then return nil end
  local parts = {}
  for part in string.gmatch(message, "[^~]+") do
    parts[#parts + 1] = part
  end
  if parts[1] ~= Share.VERSION then return nil end
  local out = {}
  for i = 2, #parts do
    local kind, q, o, inst, x, y, sub = string.match(parts[i], "^(%a);([^;]*);([^;]*);([^;]*);([^;]*);([^;]*);?(.*)$")
    local e = (kind == "S" or kind == "D")
      and {
        questId = integer(q, 1, 10000000),
        index = integer(o, 1, 20),
        inst = integer(inst, 0, 100000),
        x = number(x, -100000, 100000),
        y = number(y, -100000, 100000),
        sub = kind == "S" and Share.Clean(sub) or nil,
        dispute = kind == "D" or nil,
      }
    if e and e.questId and e.index and e.inst and e.x and e.y then out[#out + 1] = e end
  end
  return #out > 0 and out or nil
end

local function realmKey(realm)
  if type(realm) ~= "string" then return nil end
  realm = string.lower((string.gsub(realm, "[%s%-]", "")))
  return realm ~= "" and realm or nil
end

function Share.Split(name)
  if type(name) ~= "string" then return nil end
  local base, realm = string.match(name, "^%s*([^%s%-]+)[%s%-]*(.-)%s*$")
  if not base then return nil end
  realm = string.gsub(realm, "[%s%-]", "")
  return base, realm ~= "" and realm or nil
end

function Share.Name(name, realm)
  local base, theirs = Share.Split(name)
  if not base then return nil end
  if not theirs or realmKey(theirs) == realmKey(realm) then return base end
  return base .. "-" .. theirs
end

function Share.IsSelf(name, self, realm)
  local base, theirs = Share.Split(name)
  if not base or base ~= self then return false end
  return not theirs or not realmKey(realm) or realmKey(theirs) == realmKey(realm)
end

local rates = {}

local function allowed(sender, now)
  local r = rates[sender]
  if not r or now - r.start >= Share.RATE_WINDOW then
    r = { start = now, count = 0, total = r and r.total or 0 }
    rates[sender] = r
  end
  if r.count >= Share.RATE or r.total >= Share.SESSION then return false end
  r.count, r.total = r.count + 1, r.total + 1
  return true
end

function Share.ResetRates() rates = {} end

function Share.Prune(store, now)
  local live = 0
  for key, bySender in pairs(store) do
    for sender, s in pairs(bySender) do
      if type(s) ~= "table" or now - (s.t or 0) > Share.EXPIRE then
        bySender[sender] = nil
      else
        live = live + 1
      end
    end
    if next(bySender) == nil then store[key] = nil end
  end
  if live <= Share.CAP then return live end
  local all = {}
  for key, bySender in pairs(store) do
    for sender, s in pairs(bySender) do
      all[#all + 1] = { key = key, sender = sender, t = s.t }
    end
  end
  table.sort(all, function(a, b) return a.t > b.t end)
  for i = Share.CAP + 1, #all do
    local bySender = store[all[i].key]
    bySender[all[i].sender] = nil
    if next(bySender) == nil then store[all[i].key] = nil end
  end
  return Share.CAP
end

local function near(a, b) return ns.QuestSpots.Near(a, b, Share.MERGE_YARDS) end

local function count(t)
  local n = 0
  for _ in pairs(t) do
    n = n + 1
  end
  return n
end

function Share.Dispute(store, key, point, who, now)
  local touched = 0
  for sender, s in pairs(store[key] or {}) do
    if type(s) == "table" and sender ~= who and near(s, point) then
      s.disputes = s.disputes or {}
      s.disputes[who] = now
      if count(s.disputes) >= 2 then s.dropped = true end
      touched = touched + 1
    end
  end
  return touched
end

local function keep(store, key, sender, e, now)
  local bySender = store[key] or {}
  local held = bySender[sender]
  if type(held) ~= "table" and count(bySender) >= Share.SENDERS then return false end
  if type(held) == "table" and near(held, e) then
    if held.dropped then return false end
    held.x, held.y, held.sub, held.t = e.x, e.y, e.sub, now
  else
    bySender[sender] = { x = e.x, y = e.y, inst = e.inst, sub = e.sub, t = now }
  end
  store[key] = bySender
  return true
end

function Share.Receive(store, message, meta, deps)
  if not Share.CHANNELS[meta.channel] then return 0, "channel" end
  local sender = Share.Name(meta.sender, deps.realm)
  if not sender or Share.IsSelf(meta.sender, deps.self, deps.realm) then return 0, "self" end
  if not deps.member(meta.channel, sender) then return 0, "sender" end
  local entries = Share.Decode(message)
  if not entries then return 0, "format" end
  local kept, why = 0, nil
  for _, e in ipairs(entries) do
    local key = ns.QuestSpots.Key(e.questId, e.index)
    if not allowed(sender, meta.now) then
      why = "rate"
    elseif e.dispute then
      if Share.Dispute(store, key, e, sender, meta.now) > 0 then kept = kept + 1 end
    elseif not deps.area(e.questId, e.index, e) then
      why = "area"
    elseif keep(store, key, sender, e, meta.now) then
      kept = kept + 1
    elseif type((store[key] or {})[sender]) == "table" then
      why = "dropped"
    end
  end
  Share.Prune(store, meta.now)
  return kept, why
end

function Share.Tidy(store, self, realm)
  local dropped = 0
  for key, bySender in pairs(store) do
    local tidy = {}
    for sender, s in pairs(bySender) do
      if Share.IsSelf(sender, self, realm) then
        dropped = dropped + 1
      else
        local name = Share.Name(sender, realm)
        local held = name and tidy[name]
        if name and type(s) == "table" and (not held or (s.t or 0) > (held.t or 0)) then tidy[name] = s end
      end
    end
    store[key] = next(tidy) and tidy or nil
  end
  return dropped
end

function Share.Pick(store, key, now)
  local spots = {}
  for sender, s in pairs(store[key] or {}) do
    if type(s) == "table" and not s.hidden and not s.dropped and now - (s.t or 0) <= Share.EXPIRE then
      spots[#spots + 1] = { sender = sender, s = s }
    end
  end
  table.sort(spots, function(a, b)
    if (a.s.mine == true) ~= (b.s.mine == true) then return a.s.mine == true end
    if (a.s.t or 0) ~= (b.s.t or 0) then return (a.s.t or 0) > (b.s.t or 0) end
    return a.sender < b.sender
  end)
  local best
  for _, a in ipairs(spots) do
    local group = {}
    for _, b in ipairs(spots) do
      if near(a.s, b.s) then group[#group + 1] = b end
    end
    if not best or #group > #best then best = group end
  end
  if not best then return nil end
  local x, y, names, mine = 0, 0, {}, false
  for i, m in ipairs(best) do
    x, y, names[i], mine = x + m.s.x, y + m.s.y, m.sender, mine or m.s.mine == true
  end
  table.sort(names)
  return {
    x = x / #best,
    y = y / #best,
    inst = best[1].s.inst,
    sub = best[1].s.sub,
    verified = #best >= 2 or mine,
    senders = names,
  },
    #best
end

function Share.Verify(store, key, point)
  local marked = 0
  for _, s in pairs(store[key] or {}) do
    if type(s) == "table" and near(s, point) then
      s.mine, marked = true, marked + 1
    end
  end
  return marked
end

function Share.Hide(store, key, point, self, now)
  local hidden = 0
  for _, s in pairs(store[key] or {}) do
    if type(s) == "table" and near(s, point) then
      s.hidden, hidden = true, hidden + 1
    end
  end
  Share.Dispute(store, key, point, self, now)
  return hidden
end

function Share.CanSee(spot, here) return spot ~= nil and here ~= nil and near(spot, here) end

function Share:Store() return ns.QuestSpots.Stored("sharedSpots") end

function Share:Spot(key) return Share.Pick(self:Store(), key, api.Now()) end

function Share:Completed(key, point) return Share.Verify(self:Store(), key, point) end

function Share:Seen(key, here)
  local spot = self:Spot(key)
  if not Share.CanSee(spot, here) then return false end
  return Share.Verify(self:Store(), key, spot) > 0
end

function Share:Wrong(questId, index, player)
  local key = ns.QuestSpots.Key(questId, index)
  local spot = self:Spot(key)
  if not spot then return nil end
  Share.Hide(self:Store(), key, spot, player, api.Now())
  return { questId = questId, index = index, inst = spot.inst, x = spot.x, y = spot.y, dispute = true }
end

function Share:Clear()
  local store, cleared = self:Store(), 0
  for _, bySender in pairs(store) do
    cleared = cleared + count(bySender)
  end
  if ns.Settings.adapter then
    ns.Settings:Remember("sharedSpots", {})
  else
    for key in pairs(store) do
      store[key] = nil
    end
  end
  return cleared
end

function Share:Counts()
  local store, now, spots, verified = self:Store(), api.Now(), 0, 0
  for key, bySender in pairs(store) do
    spots = spots + count(bySender)
    local spot = Share.Pick(store, key, now)
    if spot and spot.verified then verified = verified + 1 end
  end
  return spots, verified
end

ns.QuestShare = Share
ns.Boot:Step("Features\\Quests\\Share.lua")
