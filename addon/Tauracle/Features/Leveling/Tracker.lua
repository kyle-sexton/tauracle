-- Leveling slice: the leveling tracker, as RestedXP's (RXPGuides LevelingTracker.lua:56-853, rewritten): per level, the
-- time played on it, the deaths, and the experience by source (quests, kills, other: exploration, discovery and the
-- rest). Kept per character in TauracleCharacter.leveling; each finished level is journalled once as `level-up`, and the
-- Now tab shows the level so far and the last ones.
-- Time is counted from the session clock while logged in, not from /played: RequestTimePlayed prints to chat, which
-- Tauracle keeps quiet (Phase 26), and RestedXP hides that line only by replacing the chat handler. A TIME_PLAYED_MSG the
-- player asks for corrects it.
-- Experience gained is the change in UnitXP; the quest share is QUEST_TURNED_IN's reward, the kill share the kill lines
-- (CHAT_MSG_COMBAT_XP_GAIN), counted as they arrive and spent by the next gain, which also takes what is left as other.
local _, ns = ...

local api = ns.ClientApi

local Tracker = { SHOWN = 3 }

local function level(data, n)
  data.levels[n] = data.levels[n] or { seconds = 0, deaths = 0, quest = 0, kill = 0, other = 0 }
  return data.levels[n]
end

--- An empty record: { levels = { [n] = { seconds, deaths, quest, kill, other } }, pending = { quest, kill }, snap? }.
function Tracker.New() return { levels = {}, pending = { quest = 0, kill = 0 } } end

--- Adds `seconds` of play to level `n`.
function Tracker.Tick(data, n, seconds)
  if n and seconds and seconds > 0 then
    local l = level(data, n)
    l.seconds = l.seconds + seconds
  end
end

function Tracker.Death(data, n) local l = level(data, n) l.deaths = l.deaths + 1 end

--- Experience a quest turn-in or a kill gave, to be spent by the next gain.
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

--- Takes the experience now (`n` the level, `xp` into it, `max` it needs) against the last reading and splits the gain
--- by source; a gain that crosses a level gives the old level the rest it needed and the new level what is past it.
--- Credit left over is dropped. Returns the levels finished, each { level, reached, seconds, deaths, quest, kill, other }.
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

--- "45s", "23m", "1h 05m".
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

--- The Now tab's lines: level `n` so far, then the last SHOWN finished levels, newest first.
function Tracker.Lines(data, n)
  local lines = { line("Level " .. n .. " so far", level(data, n)) }
  for k = n - 1, math.max(1, n - Tracker.SHOWN), -1 do
    if data.levels[k] then lines[#lines + 1] = line("Level " .. k, data.levels[k]) end
  end
  return lines
end

--- The first number after "gain" in a kill line ("Kobold dies, you gain 45 experience."), plus its group bonus
--- ("(+9 group bonus)", "(+45 exp Rested bonus, +9 exp group bonus)"), which the first number leaves out; or nil.
function Tracker.KillXp(message)
  local xp = tonumber(string.match(message or "", "gain (%d+)"))
  if not xp then return nil end
  return xp + (tonumber(string.match(string.lower(message), "%+(%d+)[%a ]-group bonus")) or 0)
end

-- The character's record, made when missing.
function Tracker:Data()
  local c = ns.Plan:Character()
  if type(c.leveling) ~= "table" or type(c.leveling.levels) ~= "table" then c.leveling = Tracker.New() end
  c.leveling.pending = type(c.leveling.pending) == "table" and c.leveling.pending or { quest = 0, kill = 0 }
  return c.leveling
end

local session

-- Counts the play since the last reading to the level the player was on.
local function tick(data)
  local now = api.Now()
  if session then Tracker.Tick(data, data.snap and data.snap.level or api.PlayerLevel(), now - session) end
  session = now
end

--- Reads the experience now and journals each level finished.
function Tracker:Update()
  if not ns.Features:IsOn("levelingTracker") then return end
  local data = self:Data()
  tick(data)
  local xp, max = api.PlayerXP()
  for _, f in ipairs(Tracker.Gain(data, api.PlayerLevel() or 1, xp, max)) do
    ns.Journal:Append("level-up", "level:" .. f.level, f)
  end
end

-- Quest log and kill events come in the same moment as the experience change; one reading after them.
local function schedule()
  if Tracker.scheduled then return end
  Tracker.scheduled = true
  api.After(0.5, function()
    Tracker.scheduled = false
    Tracker:Update()
  end)
end

-- The clock starts at login or /reload (this file runs again); a loading screen within the session keeps counting.
ns.Events:On("PLAYER_ENTERING_WORLD", function()
  if not session then session = api.Now() end
  if ns.Features:IsOn("levelingTracker") and not Tracker:Data().snap then Tracker:Update() end
end)
ns.Events:On("PLAYER_XP_UPDATE", schedule)
ns.Events:On("PLAYER_LEVEL_UP", schedule)
ns.Events:On("QUEST_TURNED_IN", function(_, xpReward)
  if ns.Features:IsOn("levelingTracker") then Tracker.Credit(Tracker:Data(), "quest", tonumber(xpReward)) end
end)
ns.Events:On("CHAT_MSG_COMBAT_XP_GAIN", function(message)
  if ns.Features:IsOn("levelingTracker") then Tracker.Credit(Tracker:Data(), "kill", Tracker.KillXp(message)) end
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

-- The Now tab's section, added once the window's slice has loaded (it loads after this file).
ns.Events:On("PLAYER_LOGIN", function()
  local window = ns.Facade.Window
  if not window then return end
  window:Extend("now", function()
    if not ns.Features:IsOn("levelingTracker") then return {} end
    local data = Tracker:Data()
    tick(data)
    return { { title = "Leveling", lines = Tracker.Lines(data, api.PlayerLevel() or 1) } }
  end)
end)

ns.LevelingTracker = Tracker
ns.Boot:Step("Features\\Leveling\\Tracker.lua")
