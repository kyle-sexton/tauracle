-- Talents slice: the plan's talent build and the next point to spend. Ranks in the plan are cumulative targets.
-- It advises only: it never learns a talent.
local _, ns = ...

local api = ns.ClientApi

local function line(step) return string.format("%d %s %d (%s)", step.level, step.talent, step.rank, step.tree) end

local Talents = {}

--- The first plan step whose target rank is above the current rank, with its index, or nil when all are spent.
function Talents:Next()
  local ranks = api.TalentRanks() or {}
  for index, step in ipairs(ns.Plan:Get().talentBuild or {}) do
    if (ranks[step.talent] or 0) < step.rank then
      return { index = index, level = step.level, talent = step.talent, tree = step.tree, rank = step.rank }
    end
  end
  return nil
end

--- Prints and records where the next point goes while points are unspent.
function Talents:Notify()
  if not ns.Features:IsOn("talentPlan") then return end
  if (api.UnspentTalentPoints() or 0) <= 0 then return end
  local step = self:Next()
  if not step then return end
  ns.Notices:Say(string.format("Tauracle: next talent point: %s %d (%s)", step.talent, step.rank, step.tree))
  ns.Journal:Append("talent-next", step.talent, { talent = step.talent, rank = step.rank, tree = step.tree, index = step.index })
end

--- Up to `count` plan lines starting just before the next step; "> " marks the next one.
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
ns.Boot:Step("Features\\Talents\\Service.lua")
