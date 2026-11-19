-- The player's own say over the route, as Next Step's skip, exclude-zone and /qr note: skip a step, leave a zone out,
-- and keep a note on a step. Skips and excluded zones are this character's (TauracleCharacter.route, as Next Step
-- keeps them per character); notes are the account's (the settings store). The route leaves set-aside steps out
-- (RoutePort.Skipped); everything is undone from the Now tab, which this file adds a section to.
local _, ns = ...

local api = ns.ClientApi

local Choices = { MAX_NOTE = 200 }

local function mine()
  local c = ns.Plan:Character()
  c.route = type(c.route) == "table" and c.route or {}
  c.route.skipped = type(c.route.skipped) == "table" and c.route.skipped or {}
  c.route.excluded = type(c.route.excluded) == "table" and c.route.excluded or {}
  return c.route
end

local session = {}
local function notes()
  if not ns.Settings.adapter then return session end
  local t = ns.Settings:Remembered("routeNotes")
  if type(t) ~= "table" then
    t = {}
    ns.Settings:Remember("routeNotes", t)
  end
  return t
end

function Choices:Skipped() return mine().skipped end
function Choices:Excluded() return mine().excluded end

function Choices:Skip(stepId)
  if not stepId then return false end
  mine().skipped[stepId] = true
  ns.Journal:Append("route-skip", stepId, {})
  return true
end

--- Takes every skip back. Returns how many there were.
function Choices:Unskip()
  local count = 0
  for _ in pairs(mine().skipped) do count = count + 1 end
  mine().skipped = {}
  ns.Journal:Append("route-unskip", "all", { count = count })
  return count
end

function Choices:Exclude(uiMapId, name)
  if not uiMapId then return false end
  mine().excluded[uiMapId] = name or ("map " .. uiMapId)
  ns.Journal:Append("route-exclude", "map:" .. uiMapId, { name = name })
  return true
end

function Choices:Include(uiMapId)
  if not (uiMapId and mine().excluded[uiMapId]) then return false end
  mine().excluded[uiMapId] = nil
  ns.Journal:Append("route-include", "map:" .. uiMapId, {})
  return true
end

--- A note as kept: UI escape codes and line breaks out, trimmed, at most MAX_NOTE characters; nil when empty.
function Choices.Clean(text) return ns.QuestShare.Plain(text, Choices.MAX_NOTE) end

--- Saves (or, with no text, removes) the note on a step. Returns the note kept.
function Choices:SetNote(stepId, text)
  if not stepId then return nil end
  local note = Choices.Clean(text)
  notes()[stepId] = note
  ns.Journal:Append("route-note", stepId, { text = note })
  return note
end

function Choices:Note(stepId) return stepId and notes()[stepId] end

-- The quest ids a step names, in order.
local function questsOf(step)
  local out, seen = {}, {}
  for _, e in ipairs(step.elements or {}) do
    if e.questId and not seen[e.questId] then
      seen[e.questId] = true
      out[#out + 1] = e.questId
    end
  end
  return out
end

--- The Now tab's sections for the current step (`step`, nil when there is none): its hints and note with a box to
--- change the note, the skip and exclude buttons, and what is set aside with the buttons that undo it. `hints(q)`
--- gives the shipped hints for a quest; `zoneName(uiMapId)` a map's name.
function Choices:Sections(step, hints, zoneName)
  local sections = {}
  if step then
    local lines = {}
    for _, q in ipairs(questsOf(step)) do
      for _, h in ipairs(hints(q) or {}) do lines[#lines + 1] = "Hint: " .. h end
    end
    local note = self:Note(step.id)
    if note then lines[#lines + 1] = "Your note: " .. note end
    local actions = { { label = "Save note", command = "note", input = { label = "Note", value = note or "", text = true } },
      { label = "Skip this step", command = "route", args = { "skip" } } }
    local map = step.point and step.point.uiMapId
    if map then actions[#actions + 1] = { label = "Leave out " .. (zoneName(map) or "this zone"), command = "route", args = { "exclude" } } end
    sections[#sections + 1] = { title = "This step", lines = lines, actions = actions }
  end
  local skipped, lines, actions = 0, {}, {}
  for _ in pairs(self:Skipped()) do skipped = skipped + 1 end
  if skipped > 0 then
    lines[#lines + 1] = skipped .. (skipped == 1 and " step skipped." or " steps skipped.")
    actions[#actions + 1] = { label = "Unskip all", command = "route", args = { "unskip" } }
  end
  local ids = {}
  for id in pairs(self:Excluded()) do ids[#ids + 1] = id end
  table.sort(ids)
  for _, id in ipairs(ids) do
    lines[#lines + 1] = "Left out: " .. tostring(self:Excluded()[id])
    actions[#actions + 1] = { label = "Include " .. tostring(self:Excluded()[id]), command = "route", args = { "include", tostring(id) } }
  end
  if #lines > 0 then sections[#sections + 1] = { title = "Set aside on the route", lines = lines, actions = actions } end
  return sections
end

-- The Now tab section, added once the window's slice has loaded (it loads after the route's files).
ns.Events:On("PLAYER_LOGIN", function()
  local window, route = ns.Facade.Window, ns.Facade.Route
  if not (window and route) then return end
  window:Extend("now", function()
    local current = route:Current()
    local function hints(q)
      local answer = ns.Sources and ns.Sources:Ask("SpotSource", "Hints", q)
      return answer and answer.value
    end
    return Choices:Sections(current and current.value, hints, api.MapName)
  end)
end)

ns.RouteChoices = Choices
ns.Boot:Step("Features\\Route\\Choices.lua")
