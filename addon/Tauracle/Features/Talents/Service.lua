local _, ns = ...

local api = ns.ClientApi

local function line(step) return string.format("%d %s %d (%s)", step.level, step.talent, step.rank, step.tree) end

local Talents = {}

function Talents:Next()
  local ranks = api.TalentRanks() or {}
  for index, step in ipairs(ns.Plan:Get().talentBuild or {}) do
    if (ranks[step.talent] or 0) < step.rank then
      return { index = index, level = step.level, talent = step.talent, tree = step.tree, rank = step.rank }
    end
  end
  return nil
end

function Talents:Mode() return ns.Settings:Get("talentSpend") end

function Talents:NextSteps(count)
  local have, steps = {}, {}
  for name, rank in pairs(api.TalentRanks() or {}) do
    have[name] = rank
  end
  for index, step in ipairs(ns.Plan:Get().talentBuild or {}) do
    while #steps < (count or 0) and (have[step.talent] or 0) < step.rank do
      have[step.talent] = (have[step.talent] or 0) + 1
      steps[#steps + 1] = { index = index, talent = step.talent, rank = have[step.talent], tree = step.tree }
    end
  end
  return steps
end

local function ranksText(steps)
  local parts = {}
  for i, s in ipairs(steps) do
    parts[i] = s.talent .. " " .. s.rank
  end
  return table.concat(parts, ", ")
end

function Talents:SpendAction()
  if self:Mode() ~= "click" then return nil end
  local steps = self:NextSteps(api.UnspentTalentPoints() or 0)
  if #steps == 0 then return nil end
  local label = string.format("Spend %d point%s: %s", #steps, #steps == 1 and "" or "s", ranksText(steps))
  return { label = label, run = function() Talents:Spend("click") end }
end

local function skipReason()
  return api.InCombat() and "combat"
    or api.PlayerDead() and "dead"
    or api.ModifierHeld() and "ctrl"
    or api.TalentsStaged() and "staged"
    or nil
end

local function stagePlanned(planned)
  local spent, stop = {}, nil
  for _, step in ipairs(planned) do
    local node = api.TalentNode(step.talent)
    if not node then
      stop = { step = step, why = "it is not in your talent tree" }
    elseif not node.canPurchase then
      stop = { step = step, why = "it cannot be learned yet (its tier or prerequisite is missing)" }
    elseif not api.StageTalent(node) then
      stop = { step = step, why = "the game did not take the point" }
    end
    if stop then break end
    spent[#spent + 1] = step
  end
  if #spent > 0 and not api.CommitTalents() then
    stop = { step = spent[1], why = "the game did not save the points" }
    spent = {}
  end
  return spent, stop
end

local function journalSpend(how, points, planned, result, extra)
  local data = { points = points, names = ranksText(planned), result = result }
  for k, v in pairs(extra or {}) do
    data[k] = v
  end
  ns.Journal:Append("talent-spend", how, data)
end

function Talents:Spend(how)
  local points = api.UnspentTalentPoints() or 0
  local planned = self:NextSteps(points)
  local skipped = skipReason()
  if skipped then
    if skipped == "staged" and how == "click" then
      ns.Notices:Say("Tauracle: the talent window holds points you placed and did not learn: learn or undo them first.")
    end
    journalSpend(how, points, planned, skipped)
    return { spent = {}, skipped = skipped }
  end
  local spent, stop = stagePlanned(planned)
  if #spent > 0 then ns.Notices:Say("Tauracle: spent: " .. ranksText(spent)) end
  if stop then
    local key = stop.step.talent .. " " .. stop.step.rank
    if how ~= "auto" or self.stopped ~= key then
      ns.Notices:Say(
        string.format(
          "Tauracle: the plan's next talent, %s (%s), was not spent: %s. Spend it yourself.",
          key,
          stop.step.tree,
          stop.why
        )
      )
    end
    self.stopped = key
    journalSpend(how, points, planned, #spent > 0 and "partial" or "stopped", {
      spent = ranksText(spent),
      talent = key,
      why = stop.why,
    })
  else
    self.stopped = nil
    journalSpend(how, points, planned, #spent > 0 and "spent" or "nothing", { spent = ranksText(spent) })
  end
  return { spent = spent, stop = stop }
end

function Talents:OnPoints()
  if self:Mode() ~= "auto" or (api.UnspentTalentPoints() or 0) <= 0 then return end
  ns.CombatQueue:Run(function()
    if self.spending then return end
    self.spending = true
    local ok, err = pcall(self.Spend, self, "auto")
    self.spending = false
    if not ok then error(err, 0) end
  end)
end

function Talents:Notify()
  if not ns.Features:IsOn("talentPlan") then return end
  if (api.UnspentTalentPoints() or 0) <= 0 then return end
  local step = self:Next()
  if not step then return end
  local click = self:Mode() == "click" and ". Spend it with one click in the Training tab or beside the talent window"
    or ""
  ns.Notices:Say(string.format("Tauracle: next talent point: %s %d (%s)%s", step.talent, step.rank, step.tree, click))
  ns.Journal:AppendChanged(
    "talent-next",
    step.talent,
    { talent = step.talent, rank = step.rank, tree = step.tree, index = step.index },
    string.format("%s|%s|%s|%s", tostring(step.talent), tostring(step.rank), tostring(step.tree), tostring(step.index))
  )
  return true
end

function Talents:PlanLines(count)
  local build = ns.Plan:Get().talentBuild or {}
  local nextStep = self:Next()
  local first = math.max(1, (nextStep and nextStep.index or #build + 1) - 1)
  local lines = {}
  for i = first, math.min(#build, first + count - 1) do
    lines[#lines + 1] = (nextStep and i == nextStep.index and "> " or "  ") .. line(build[i])
  end
  return lines
end

ns.Facade:Register("Talents", Talents)
ns.Events:On("PLAYER_LEVEL_UP", function()
  api.After(1, function() Talents:OnPoints() end)
end)
ns.Events:On("CHARACTER_POINTS_CHANGED", function() Talents:OnPoints() end)
ns.Events:On("PLAYER_ENTERING_WORLD", function() Talents:OnPoints() end)
ns.Events:On("PLAYER_LOGIN", function()
  local window = ns.Facade.Window
  if not window then return end
  window:Extend("now", function()
    local action = Talents:SpendAction()
    if not action then return {} end
    return {
      {
        title = "Talent points",
        lines = { "Unspent talent points; the plan names where they go." },
        actions = { action },
      },
    }
  end)
end)
ns.Boot:Step("Features\\Talents\\Service.lua")
