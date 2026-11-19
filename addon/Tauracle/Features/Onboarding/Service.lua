-- Onboarding slice: the setup wizard's steps and answers (T15). It preselects a spec from spent talent points
-- (D10), opens the wizard (Features/Onboarding/Wizard.lua) at login until it is done, saves the choice through
-- Kernel/Plan (CharacterChoice) and the option values through the settings port, and after a respec offers the
-- wizard again (C18). The steps are a pure model (Onboarding.Flow) the view only shows and drives.
local _, ns = ...

local api = ns.ClientApi

-- The menu group asked last and on every character: its options are per character (CombatSetup/Options.lua), and
-- a finish with combatSetup on leads into the combat setup offer (CombatSetup/Setup.lua listens to the switch).
local COMBAT = "Combat"

-- The wizard's mode dropdown: level fast (preselected), level fast on the survival route, or complete
-- everything (route off). Saved as mode fast | complete plus safe.
local MODES = {
  { label = "Level fast", value = "fast" },
  { label = "Level fast, safely", value = "safe" },
  { label = "Complete everything", value = "complete" },
}

local Onboarding = { modes = MODES }

local function generated() return ns.GeneratedPlan or { defaults = {}, specs = {} } end

--- The spec to preselect: the primaryForTab spec of the tab with the most points; with no points or a tie
--- for the most, the class's leveling spec.
function Onboarding.Preselect(classId, tabPoints)
  local plan = generated()
  local leveling = plan.defaults[classId]
  local best, most, tied = nil, 0, false
  for tab, points in ipairs(tabPoints or {}) do
    if points > most then
      best, most, tied = tab, points, false
    elseif points == most and points > 0 then
      tied = true
    end
  end
  if not best or tied then return leveling end
  for id, spec in pairs(plan.specs[classId] or {}) do
    if spec.tab == best and spec.primaryForTab then return id end
  end
  return leveling
end

--- The class's specs as dropdown entries, in spec id order.
function Onboarding.Specs(classId)
  local byId = generated().specs[classId] or {}
  local ids = {}
  for id in pairs(byId) do ids[#ids + 1] = id end
  table.sort(ids)
  local entries = {}
  for i, id in ipairs(ids) do entries[i] = { label = byId[id].name, value = id } end
  return entries
end

local function specName(classId, id)
  local spec = (generated().specs[classId] or {})[id]
  return spec and spec.name
end

local function tabPoints(tabs)
  local list = {}
  for i, tab in ipairs(tabs) do list[i] = tab.points end
  return list
end

--- The groups the setup steps through, from the options defined now: each menu group's switches, Combat last and
--- marked `always`. A list option (kind "set") is no step's: its recommended value would clear the player's list.
function Onboarding.Groups(settings)
  local groups, combat = {}, nil
  for _, name in ipairs(settings:Groups()) do
    local options = {}
    for _, o in ipairs(settings:Options(name)) do
      if o.kind == nil then
        options[#options + 1] = { key = o.key, label = o.label, description = o.description, recommended = o.recommended }
      end
    end
    if #options > 0 then
      local group = { name = name, options = options, always = name == COMBAT }
      if group.always then combat = group else groups[#groups + 1] = group end
    end
  end
  groups[#groups + 1] = combat
  return groups
end

-- The setup's steps: goal, spec, then one per group. While `keep` is on, only the groups marked `always` are
-- steps; the others keep the values they have. A shown value is the player's edit, else the value the goal
-- recommends, so Back keeps edits and a goal change moves only what the player has not touched.
local Flow = {}
Flow.__index = Flow

--- input: { goal, spec, groups (Onboarding.Groups), keep (the account has settings: keep them by default) }.
function Flow.New(input)
  return setmetatable({ input = input, goal = input.goal, spec = input.spec, keep = input.keep == true,
    edits = {}, skipped = {}, current = "goal" }, Flow)
end

function Flow:Steps()
  local steps = { { id = "goal" }, { id = "spec" } }
  for _, group in ipairs(self.input.groups) do
    if group.always or not self.keep then steps[#steps + 1] = { id = group.name, group = group } end
  end
  return steps
end

local function at(self)
  local steps = self:Steps()
  for i, step in ipairs(steps) do
    if step.id == self.current then return steps, i end
  end
  return steps, 1
end

function Flow:Value(o)
  local edit = self.edits[o.key]
  if edit == nil then return o.recommended[self.goal] end
  return edit
end

--- The step to show: { id, kind = "goal" | "spec" | "group", number, count, first, last, goal, spec, keep, canKeep,
--- options = { { key, label, description, value, recommended } } on a group step }.
function Flow:Current()
  local steps, i = at(self)
  local step = steps[i]
  local view = { id = step.id, kind = step.group and "group" or step.id, number = i, count = #steps, first = i == 1,
    last = i == #steps, goal = self.goal, spec = self.spec, keep = self.keep, canKeep = self.input.keep == true }
  if step.group then
    view.options = {}
    for j, o in ipairs(step.group.options) do
      view.options[j] = { key = o.key, label = o.label, description = o.description, value = self:Value(o),
        recommended = o.recommended[self.goal] }
    end
  end
  return view
end

-- Moves by one step; true when that moves past the last one (the setup is finished).
local function move(self, by)
  local steps, i = at(self)
  local to = steps[i + by]
  if to then self.current = to.id end
  return to == nil and by > 0
end

function Flow:Next()
  self.skipped[self.current] = nil
  return move(self, 1)
end

function Flow:Back() move(self, -1) end

--- Leaves the step's values as they were before the setup (the goal and spec as saved) and moves on; true when
--- that finishes the setup.
function Flow:Skip()
  if self.current == "goal" then self.goal = self.input.goal end
  if self.current == "spec" then self.spec = self.input.spec end
  self.skipped[self.current] = true
  return move(self, 1)
end

function Flow:SetGoal(goal) self.goal = goal end
function Flow:SetSpec(spec) self.spec = spec end
function Flow:SetValue(key, value) self.edits[key] = value end
function Flow:SetKeep(keep) self.keep = keep == true end

--- { goal, spec, values = { { key, value } } of the groups walked, steps (every step id, kept groups too),
--- skipped and kept (step ids) }.
function Flow:Result()
  local result = { goal = self.goal, spec = self.spec, values = {}, steps = { "goal", "spec" }, skipped = {}, kept = {} }
  for _, id in ipairs({ "goal", "spec" }) do
    if self.skipped[id] then result.skipped[#result.skipped + 1] = id end
  end
  for _, group in ipairs(self.input.groups) do
    result.steps[#result.steps + 1] = group.name
    if self.keep and not group.always then
      result.kept[#result.kept + 1] = group.name
    elseif self.skipped[group.name] then
      result.skipped[#result.skipped + 1] = group.name
    else
      for _, o in ipairs(group.options) do result.values[#result.values + 1] = { key = o.key, value = self:Value(o) } end
    end
  end
  return result
end

Onboarding.Flow = Flow

--- What the wizard shows: the class, its talent tabs with points, the specs and the preselected answers.
function Onboarding:Model()
  local classId = api.PlayerClassId()
  local tabs = api.TalentTabs()
  local preselect = self.Preselect(classId, tabPoints(tabs))
  local mode = ns.Plan:Goal()
  return {
    classId = classId, classFile = api.PlayerClass(), className = api.PlayerClassName(), tabs = tabs,
    preselect = preselect, spec = ns.Plan:WizardDone() and ns.Plan:Spec() or preselect,
    specs = self.Specs(classId), modes = MODES, mode = mode,
  }
end

--- Saves a finished setup (Flow:Result): the spec and goal, then each value that differs from what the character
--- sees, through the settings port (the account, or the character for a perCharacter option); marks the account
--- set up, journals a `wizard` entry and has every slice redraw.
function Onboarding:Finish(model, result)
  local goal = result.goal
  ns.Plan:SaveChoice(result.spec, goal == "complete" and "complete" or "fast", goal == "safe")
  local written = 0
  for _, v in ipairs(result.values) do
    if ns.Settings:Get(v.key) ~= v.value then
      ns.Settings:Set(v.key, v.value)
      written = written + 1
    end
  end
  ns.Settings:MarkSetUp()
  local data = {
    class = model.classFile, preselect = model.preselect, preselectName = specName(model.classId, model.preselect),
    spec = result.spec, specName = specName(model.classId, result.spec), mode = goal,
    steps = table.concat(result.steps, ","), skipped = table.concat(result.skipped, ","),
    kept = table.concat(result.kept, ","), written = written, done = true,
  }
  for i, tab in ipairs(model.tabs) do
    data["tab" .. i] = tostring(tab.name) .. ":" .. tostring(tab.points)
    data["raw" .. i] = tab.raw
  end
  ns.Journal:Append("wizard", tostring(model.classFile), data)
  self.noticed = nil
  ns.Features:Changed()
end

--- Opens the wizard out of combat, its answers preselected now (talent data can be empty at login) and its
--- groups read now (some slices define their options after this file loads).
function Onboarding:Open()
  ns.CombatQueue:Run(function()
    local model = Onboarding:Model()
    local flow = Flow.New({ goal = model.mode, spec = model.spec, groups = Onboarding.Groups(ns.Settings),
      keep = ns.Settings:AccountSetUp() })
    ns.Wizard:Show(model, flow, function(result) Onboarding:Finish(model, result) end)
  end)
end

--- After a talent change: when the points now preselect a spec on another tab than the saved one, says so
--- once and offers the wizard.
function Onboarding:CheckRespec(event)
  if not ns.Plan:WizardDone() then return end
  local classId, saved = api.PlayerClassId(), ns.Plan:Spec()
  local preselect = self.Preselect(classId, tabPoints(api.TalentTabs()))
  local specs = generated().specs[classId] or {}
  if not (specs[preselect] and specs[saved]) or specs[preselect].tab == specs[saved].tab then return end
  if self.noticed == preselect then return end
  self.noticed = preselect
  ns.Notices:Say(string.format("Tauracle: your talent points now point to %s, not %s. /taur setup to choose again.",
    specs[preselect].name, specs[saved].name))
  ns.Journal:Append("spec-notice", tostring(api.PlayerClass()), { event = event, preselect = preselect, spec = saved })
end

ns.Events:On("PLAYER_ENTERING_WORLD", function(isLogin, isReload)
  if not (isLogin or isReload) or ns.Plan:WizardDone() then return end
  api.After(2, function() Onboarding:Open() end)
end)
-- PLAYER_TALENT_UPDATE is not confirmed on this client; Events skips it when unknown. CHARACTER_POINTS_CHANGED
-- is the event the installed Details watches for classic talent trees.
for _, event in ipairs({ "PLAYER_TALENT_UPDATE", "CHARACTER_POINTS_CHANGED" }) do
  ns.Events:On(event, function() Onboarding:CheckRespec(event) end)
end

ns.Facade:Register("Onboarding", Onboarding)
ns.Boot:Step("Features\\Onboarding\\Service.lua")
