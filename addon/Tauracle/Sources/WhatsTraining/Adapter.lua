-- TrainerSource over WhatsTraining's Forever trainer data (vendored as ns.TrainerSpells[classFile][level] and
-- ns.TrainerData by tools/vendor.mjs).
local _, ns = ...

local TrainerSource = {}

local function data() return ns.TrainerData or {} end

-- A row with no race tag is for every race; else its `race` or one of its `races` is the player's (WhatsTraining
-- Utils.lua RaceFilter).
local function forRace(s, race)
  if s.race == nil and s.races == nil then return true end
  if s.races == nil then return s.race == race end
  for _, r in ipairs(s.races) do if r == race then return true end end
  return false
end

--- Every trainer spell for the class, faction and race up to `level`, as TrainableSpell rows
--- { spellId, level, cost, requiredIds?, requiredTalentId? }, or nil for an unknown class.
function TrainerSource:SpellsFor(classFile, faction, level, race)
  local byLevel = ns.TrainerSpells and ns.TrainerSpells[classFile]
  if not byLevel then return nil end
  local out = {}
  for spellLevel, spells in pairs(byLevel) do
    if spellLevel <= level then
      for _, s in ipairs(spells) do
        if (s.faction == nil or s.faction == faction) and forRace(s, race) then
          out[#out + 1] = { spellId = s.id, level = spellLevel, cost = s.cost, requiredIds = s.requiredIds, requiredTalentId = s.requiredTalentId }
        end
      end
    end
  end
  return out
end

--- The class's rank groups (spell ids, lowest rank first) in which a higher rank replaces the lower ones.
function TrainerSource:RankGroups(classFile) return (data().overridden or {})[classFile] or {} end

--- { [spellId] = true } for the Hunter pet abilities, which the pet trainer teaches, not the class trainer.
function TrainerSource:PetAbilities(classFile)
  if classFile ~= "HUNTER" then return {} end
  return data().petAbilities or {}
end

--- { { spellId, level, quests, uiMapIds } }: the class spells quests teach the player's race (WhatsTraining Utils.lua
--- questSpellsFor); `level` is the first quest's minimum level, `uiMapIds` the start zones, from the AreaTable ids
--- through the vendored zone table.
function TrainerSource:QuestSpells(classFile, race)
  local out = {}
  for spellId, entries in pairs((data().questSpells or {})[classFile] or {}) do
    for _, e in ipairs(entries) do
      if forRace({ races = e.races }, race) then
        local maps = {}
        for _, area in ipairs(e.areas or { e.area }) do maps[#maps + 1] = (ns.AreaToUiMap or {})[area] end
        out[#out + 1] = { spellId = spellId, level = e.level, quests = e.quests, uiMapIds = maps }
        break
      end
    end
  end
  return out
end

--- { { id, city } }: the reputations whose trainers teach this class on the player's side.
function TrainerSource:TrainerFactions(classFile, faction)
  local f = data().factions or {}
  local out = {}
  for _, id in ipairs(((f.roles or {})[classFile] or {})[faction] or {}) do
    out[#out + 1] = { id = id, city = ((f.factions or {})[id] or {}).city == true }
  end
  return out
end

--- { { spellId, level?, cost?, masters = { { name, uiMapId, x, y } } } }: the weapon skills the class can learn,
--- with the side's weapon masters (x, y as 0..100 map percentages).
function TrainerSource:WeaponSkills(classFile, faction)
  local out = {}
  for spellId, w in pairs(data().weapons or {}) do
    if w.classes and w.classes[classFile] then
      -- WhatsTraining.lua prices a weapon skill without a cost at 1000 copper, its own guess.
      out[#out + 1] = { spellId = spellId, level = w.level, cost = w.cost or 1000, masters = (w.trainers or {})[faction] or {} }
    end
  end
  return out
end

-- The summon spell of each demon family (WhatsTraining Classes/Camelot/WarlockTomes.lua WarlockPetSummonIds).
local SUMMONS = { Imp = 688, Voidwalker = 697, Succubus = 712, Incubus = 713, Felhunter = 691 }

--- { { itemId, level, cost, family, summonId, taughtSpell } }: the Warlock demon tomes, sold by vendors.
function TrainerSource:Tomes(classFile)
  if classFile ~= "WARLOCK" then return {} end
  local tomes = data().tomes or {}
  local out = {}
  for level, list in pairs(tomes.byLevel or {}) do
    for _, t in ipairs(list) do
      out[#out + 1] = { itemId = t.itemId, level = level, cost = t.cost, family = t.family, summonId = SUMMONS[t.family],
        taughtSpell = (tomes.taught or {})[t.itemId] }
    end
  end
  return out
end

--- { [skillLineId] = { { spell, skill, rank, source, cost?, level?, item?, quests? } } }: profession rank-ups.
function TrainerSource:RankUps() return data().ranks or {} end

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
