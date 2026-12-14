local _, ns = ...

local api = ns.ClientApi

local Tracker = { SHOWN = 3 }

local function level(data, n)
  data.levels[n] = data.levels[n] or { seconds = 0, deaths = 0, quest = 0, kill = 0, other = 0 }
  return data.levels[n]
end

function Tracker.New() return { levels = {}, pending = { quest = 0, kill = 0 } } end

function Tracker.Tick(data, n, seconds)
  if n and seconds and seconds > 0 then
    local l = level(data, n)
    l.seconds = l.seconds + seconds
  end
end

function Tracker.Death(data, n) local l = level(data, n) l.deaths = l.deaths + 1 end

function Tracker.Credit(data, source, amount)
  if amount and amount > 0 then data.pending[source] = (data.pending[source] or 0) + amount end
end

local function attribute(data, n, amount)
  if amount <= 0 then return end
  local l, pending = level(data, n), data.pending
  local quest = math.min(amount, pending.quest or 0)
  local kill = math.min(amount - quest, pending.kill or 0)
  pending.quest, pending.kill = (pending.quest or 0) - quest, (pending.kill or 0) - kill
  l.quest, l.kill, l.other = l.quest + quest, l.kill + kill, l.other + amount - quest - kill
end

function Tracker.Gain(data, n, xp, max)
  local snap, finished = data.snap, {}
  data.snap = { level = n, xp = xp, max = max }
  if snap and n == snap.level then
    attribute(data, n, xp - snap.xp)
  elseif snap and n > snap.level then
    attribute(data, snap.level, snap.max - snap.xp)
    local l = level(data, snap.level)
    finished[1] = { level = snap.level, reached = n, seconds = l.seconds, deaths = l.deaths, quest = l.quest, kill = l.kill, other = l.other }
    attribute(data, n, xp)
  end
  data.pending.quest, data.pending.kill = 0, 0
  return finished
end

function Tracker.Duration(seconds)
  seconds = math.floor(seconds or 0)
  if seconds < 60 then return seconds .. "s" end
  if seconds < 3600 then return math.floor(seconds / 60) .. "m" end
  return string.format("%dh %02dm", math.floor(seconds / 3600), math.floor(seconds % 3600 / 60))
end

local function line(prefix, l)
  local head = string.format("%s: %s, %d %s", prefix, Tracker.Duration(l.seconds), l.deaths, l.deaths == 1 and "death" or "deaths")
  if l.quest + l.kill + l.other == 0 then return head .. "; no experience yet this level" end
  return string.format("%s; experience from quests %d, kills %d, other %d", head, l.quest, l.kill, l.other)
end

function Tracker.Lines(data, n)
  local lines = { line("Level " .. n .. " so far", level(data, n)) }
  for k = n - 1, math.max(1, n - Tracker.SHOWN), -1 do
    if data.levels[k] then lines[#lines + 1] = line("Level " .. k, data.levels[k]) end
  end
  return lines
end

function Tracker.KillXp(message)
  local xp = tonumber(string.match(message or "", "gain (%d+)"))
  if not xp then return nil end
  return xp + (tonumber(string.match(string.lower(message), "%+(%d+)[%a ]-group bonus")) or 0)
end

function Tracker.Kill(message)
  local mob, xp = string.match(message or "", "^(.-) dies, you gain (%d+)")
  if not mob then return nil end
  local lower = string.lower(message)
  return { mob = mob, xp = tonumber(xp), rested = tonumber(string.match(lower, "%+(%d+)[%a ]-rested bonus")) or 0,
    group = tonumber(string.match(lower, "%+(%d+)[%a ]-group bonus")) or 0 }
end

function Tracker:Data()
  local c = ns.Plan:Character()
  if type(c.leveling) ~= "table" or type(c.leveling.levels) ~= "table" then c.leveling = Tracker.New() end
  c.leveling.pending = type(c.leveling.pending) == "table" and c.leveling.pending or { quest = 0, kill = 0 }
  return c.leveling
end

local session

local function tick(data)
  local now = api.Now()
  if session then Tracker.Tick(data, data.snap and data.snap.level or api.PlayerLevel(), now - session) end
  session = now
end

function Tracker:Update()
  if not ns.Features:IsOn("levelingTracker") then return end
  local data = self:Data()
  tick(data)
  local xp, max = api.PlayerXP()
  for _, f in ipairs(Tracker.Gain(data, api.PlayerLevel() or 1, xp, max)) do
    ns.Journal:Append("level-up", "level:" .. f.level, f)
  end
end

local function schedule()
  if Tracker.scheduled then return end
  Tracker.scheduled = true
  api.After(0.5, function()
    Tracker.scheduled = false
    Tracker:Update()
  end)
end

ns.Events:On("PLAYER_ENTERING_WORLD", function()
  if not session then session = api.Now() end
  if ns.Features:IsOn("levelingTracker") then ns.Journal:Append("rested", "pool", { xp = api.RestedXP() }) end
  if ns.Features:IsOn("levelingTracker") and not Tracker:Data().snap then Tracker:Update() end
end)
ns.Events:On("PLAYER_XP_UPDATE", schedule)
ns.Events:On("PLAYER_LEVEL_UP", schedule)
ns.Events:On("QUEST_TURNED_IN", function(_, xpReward)
  if ns.Features:IsOn("levelingTracker") then Tracker.Credit(Tracker:Data(), "quest", tonumber(xpReward)) end
end)

local fight
local pool = 0
ns.Events:On("PLAYER_REGEN_DISABLED", function() fight, pool = api.Now(), api.RestedXP() end)

local function setting(kill)
  local seen = ns.DeathRecorder and ns.DeathRecorder:Named(kill.mob)
  local group = api.GroupSnapshot and api.GroupSnapshot()
  kill.level, kill.fight = api.PlayerLevel(), fight
  kill.mobLevel = seen and seen.level and seen.level > 0 and seen.level or nil
  kill.rank = seen and seen.classification ~= "normal" and seen.classification or nil
  kill.size = group and group.grouped and group.size or nil
  if kill.rested == 0 then kill.rested = math.floor(math.min(kill.xp, pool) / 2) end
  pool = api.RestedXP()
  kill.pool = pool > 0 and pool or nil
  return kill
end

ns.Events:On("CHAT_MSG_COMBAT_XP_GAIN", function(message)
  if not ns.Features:IsOn("levelingTracker") then return end
  Tracker.Credit(Tracker:Data(), "kill", Tracker.KillXp(message))
  local kill = Tracker.Kill(message)
  if kill then ns.Journal:Append("kill-xp", kill.mob, setting(kill)) end
end)
ns.Events:On("PLAYER_DEAD", function()
  if ns.Features:IsOn("levelingTracker") then Tracker.Death(Tracker:Data(), api.PlayerLevel() or 1) end
end)
ns.Events:On("TIME_PLAYED_MSG", function(_, thisLevel)
  if not (ns.Features:IsOn("levelingTracker") and tonumber(thisLevel)) then return end
  level(Tracker:Data(), api.PlayerLevel() or 1).seconds = tonumber(thisLevel)
  session = api.Now()
end)
ns.Events:On("PLAYER_LOGOUT", function()
  if ns.Features:IsOn("levelingTracker") then tick(Tracker:Data()) end
end)

ns.Events:On("PLAYER_LOGIN", function()
  local window = ns.Facade.Window
  if not window then return end
  window:Extend("now", function()
    if not ns.Features:IsOn("levelingTracker") then return {} end
    local data = Tracker:Data()
    tick(data)
    local lines, rested = Tracker.Lines(data, api.PlayerLevel() or 1), api.RestedXP()
    if rested > 0 then table.insert(lines, 2, string.format("Rested: the next %d experience from kills comes at double rate", rested)) end
    return { { title = "Leveling", lines = lines } }
  end)
end)

ns.LevelingTracker = Tracker
ns.Boot:Step("Features\\Leveling\\Tracker.lua")
