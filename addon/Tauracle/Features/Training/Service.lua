-- Training slice: which trainer spells the character can learn now, and a notice when that list changes.
-- Port it reads (TrainerSource, implemented by Sources/*): SpellsFor(classFile, faction, level) -> TrainableSpell[]
-- It advises only: it never buys or learns anything.
local _, ns = ...

local api = ns.ClientApi

local function allKnown(ids)
  for _, id in ipairs(ids or {}) do if not api.KnownSpell(id) then return false end end
  return true
end

local Training = {}

--- Spells learnable now: at or below the player's level, not known, their required spells and talent known.
function Training:Due()
  local answer = ns.Sources:Ask("TrainerSource", "SpellsFor", api.PlayerClass(), api.PlayerFaction(), api.PlayerLevel() or 0)
  local due = {}
  for _, s in ipairs(answer and answer.value or {}) do
    if not api.KnownSpell(s.spellId) and allKnown(s.requiredIds)
      and (s.requiredTalentId == nil or api.KnownSpell(s.requiredTalentId)) then
      due[#due + 1] = s
    end
  end
  table.sort(due, function(a, b) return a.level < b.level or (a.level == b.level and a.spellId < b.spellId) end)
  return due
end

--- Prints what to train when the list differs from the last one told, and records it.
function Training:Notify()
  if not ns.Features:IsOn("trainerNotice") then return end
  local due = self:Due()
  local key = {}
  for i, s in ipairs(due) do key[i] = s.spellId end
  key = table.concat(key, ",")
  if key == self.lastTold then return end
  self.lastTold = key
  if #due == 0 then return end
  local names = {}
  for i, s in ipairs(due) do names[i] = api.SpellName(s.spellId) or tostring(s.spellId) end
  api.Print(string.format("Tauracle: %d new skills at your trainer: %s", #due, table.concat(names, ", ")))
  ns.Journal:Append("training-due", "level:" .. tostring(api.PlayerLevel()), { count = #due, spells = key })
end

ns.Facade:Register("Training", Training)
ns.Boot:Step("Features\\Training\\Service.lua")
