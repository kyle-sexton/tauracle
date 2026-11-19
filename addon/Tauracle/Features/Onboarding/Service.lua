-- Onboarding slice: the first-login wizard's answers. It preselects a spec from spent talent points (D10),
-- opens the wizard (Features/Onboarding/Wizard.lua) at login until it is done, saves the choice through
-- Kernel/Plan (CharacterChoice), and after a respec offers the wizard again (C18).
local _, ns = ...

local api = ns.ClientApi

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

--- What the wizard shows: the class, its talent tabs with points, the specs and the preselected answers.
function Onboarding:Model()
  local classId = api.PlayerClassId()
  local tabs = api.TalentTabs()
  local preselect = self.Preselect(classId, tabPoints(tabs))
  local mode = ns.Plan:Mode() == "complete" and "complete" or (ns.Plan:Safe() and "safe" or "fast")
  return {
    classId = classId, classFile = api.PlayerClass(), className = api.PlayerClassName(), tabs = tabs,
    preselect = preselect, spec = ns.Plan:WizardDone() and ns.Plan:Spec() or preselect,
    specs = self.Specs(classId), modes = MODES, mode = mode,
  }
end

--- Saves the wizard's answer (mode: a MODES value), journals it, and has every slice redraw.
function Onboarding:Confirm(model, spec, mode)
  ns.Plan:SaveChoice(spec, mode == "complete" and "complete" or "fast", mode == "safe")
  local data = {
    class = model.classFile, preselect = model.preselect, preselectName = specName(model.classId, model.preselect),
    spec = spec, specName = specName(model.classId, spec), mode = mode,
  }
  for i, tab in ipairs(model.tabs) do
    data["tab" .. i] = tostring(tab.name) .. ":" .. tostring(tab.points)
    data["raw" .. i] = tab.raw
  end
  ns.Journal:Append("wizard", tostring(model.classFile), data)
  self.noticed = nil
  ns.Features:Changed()
end

--- Opens the wizard out of combat, its answers preselected now (talent data can be empty at login).
function Onboarding:Open()
  ns.CombatQueue:Run(function()
    local model = Onboarding:Model()
    ns.Wizard:Show(model, function(spec, mode) Onboarding:Confirm(model, spec, mode) end)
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
  api.Print(string.format("Tauracle: your talent points now point to %s, not %s. /taur setup to choose again.",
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
