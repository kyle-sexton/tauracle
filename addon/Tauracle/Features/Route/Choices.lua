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

local function key(step) return step and ns.RoutePort.Key(step) end

function Choices:Skip(step)
  local k = key(step)
  if not k then return false end
  mine().skipped[k] = true
  ns.Journal:Append("route-skip", k, { step = step.id })
  return true
end

--- Takes one step's skip back.
function Choices:Forget(step)
  local k = key(step)
  if k then mine().skipped[k] = nil end
end

--- Takes every skip back. Returns how many there were.
function Choices:Unskip()
  local count, keys = 0, mine().skipped
  for _ in pairs(keys) do count = count + 1 end
  mine().skipped = {}
  ns.Journal:Append("route-unskip", "all", { count = count })
  -- A step taken back that the route's mark has passed comes back: the mark returns to it.
  local route = ns.Facade.Route
  if count > 0 and route and route.Unskipped then route:Unskipped(keys) end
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
function Choices:SetNote(step, text)
  local k = key(step)
  if not k then return nil end
  local note = Choices.Clean(text)
  local t = notes()
  t[k] = note
  if step.id ~= k then t[step.id] = nil end
  ns.Journal:Append("route-note", k, { text = note, step = step.id })
  return note
end

function Choices:Note(step)
  if not step then return nil end
  local t = notes()
  return t[key(step)] or t[step.id]
end

--- Moves every note and skip still kept under a step's "guide#index" id to its Port.Key, for the steps of `lists` (each a
--- route's steps); a key no step of them resolves (another faction's guide, a guide since renamed) stays as it is, and a
--- note already under the new key wins. Returns how many moved.
function Choices:Migrate(lists)
  local skipped, t = mine().skipped, notes()
  local pending = false
  for k in pairs(skipped) do if string.find(k, "#", 1, true) then pending = true end end
  for k in pairs(t) do if string.find(k, "#", 1, true) then pending = true end end
  if not pending then return 0 end
  local moved = 0
  for _, steps in ipairs(lists) do
    for _, step in ipairs(steps) do
      local k = ns.RoutePort.Key(step)
      if k ~= step.id then
        if skipped[step.id] then
          skipped[k], skipped[step.id], moved = true, nil, moved + 1
        end
        if t[step.id] then
          if t[k] == nil then t[k] = t[step.id] end
          t[step.id], moved = nil, moved + 1
        end
      end
    end
  end
  if moved > 0 then ns.Journal:Append("route-keys-migrated", "choices", { moved = moved }) end
  return moved
end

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
--- gives the shipped hints for a quest; `zoneName(uiMapId)` a map's name. `realign` (optional) = { line?, apply?,
--- undo? } adds the Realign section: where Realign would move the route, with its button and the one that undoes it.
function Choices:Sections(step, hints, zoneName, realign)
  local sections = {}
  if step then
    local lines = {}
    for _, q in ipairs(questsOf(step)) do
      for _, h in ipairs(hints(q) or {}) do lines[#lines + 1] = "Hint: " .. h end
    end
    local note = self:Note(step)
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
  if realign and (realign.line or realign.undo) then
    local section = { title = "Realign the route", lines = { realign.line }, actions = {} }
    if realign.line and realign.apply then section.actions[#section.actions + 1] = { label = "Realign", run = realign.apply } end
    if realign.undo then section.actions[#section.actions + 1] = { label = "Undo realign", run = realign.undo } end
    sections[#sections + 1] = section
  end
  return sections
end

-- The old "guide#index" keys move once the route data has arrived (after login, Features/Route/Data.lua), over both
-- variants of every route source.
if ns.RouteData then
  ns.RouteData:OnLoaded(function()
    local route = ns.Facade.Route
    if not (route and ns.Sources) then return end
    local lists = {}
    for _, variant in ipairs({ "standard", "survival" }) do
      local ctx = route:Context()
      ctx.variant = variant
      for _, answer in ipairs(ns.Sources:Answers("RouteSource", "StepsFor", ctx)) do lists[#lists + 1] = answer.value end
    end
    Choices:Migrate(lists)
  end)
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
    local plan = route.Realignment and route:Realignment()
    local mark = route.Mark and route:Mark(route:Context().variant)
    local realign = {
      line = plan and plan.line,
      apply = plan and function() route:Realign() end,
      undo = mark and mark.undo and function() route:Unrealign() end,
    }
    return Choices:Sections(current and current.value, hints, api.MapName, realign)
  end)
end)

ns.RouteChoices = Choices
ns.Boot:Step("Features\\Route\\Choices.lua")
