-- TrainerSource over WhatsTraining's Forever trainer data (vendored as ns.TrainerSpells[classFile][level]).
local _, ns = ...

local TrainerSource = {}

--- Every trainer spell for the class and faction up to `level`, as TrainableSpell rows, or nil for an unknown class.
function TrainerSource:SpellsFor(classFile, faction, level)
  local byLevel = ns.TrainerSpells and ns.TrainerSpells[classFile]
  if not byLevel then return nil end
  local out = {}
  for spellLevel, spells in pairs(byLevel) do
    if spellLevel <= level then
      for _, s in ipairs(spells) do
        if s.faction == nil or s.faction == faction then
          out[#out + 1] = { spellId = s.id, level = spellLevel, cost = s.cost, requiredIds = s.requiredIds, requiredTalentId = s.requiredTalentId }
        end
      end
    end
  end
  return out
end

ns.SourceAdapters = ns.SourceAdapters or {}
ns.SourceAdapters.WhatsTraining = {
  id = "WhatsTraining",
  trust = "verified",
  provides = { TrainerSource = TrainerSource },
  probe = function()
    local count = 0
    for _ in pairs(ns.TrainerSpells or {}) do count = count + 1 end
    if count == 0 then return false, "no trainer spells vendored" end
    return true, "classes=" .. count
  end,
}
ns.Boot:Step("Sources\\WhatsTraining\\Adapter.lua")
