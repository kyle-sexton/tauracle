local _, ns = ...

local TrainerSource = {}

local function data() return ns.TrainerData or {} end

local function forRace(s, race)
  if s.race == nil and s.races == nil then return true end
  if s.races == nil then return s.race == race end
  for _, r in ipairs(s.races) do
    if r == race then return true end
  end
  return false
end

function TrainerSource:SpellsFor(classFile, faction, level, race)
  local byLevel = ns.TrainerSpells and ns.TrainerSpells[classFile]
  if not byLevel then return nil end
  local out = {}
  for spellLevel, spells in pairs(byLevel) do
    if spellLevel <= level then
      for _, s in ipairs(spells) do
        if (s.faction == nil or s.faction == faction) and forRace(s, race) then
          out[#out + 1] = {
            spellId = s.id,
            level = spellLevel,
            cost = s.cost,
            requiredIds = s.requiredIds,
            requiredTalentId = s.requiredTalentId,
          }
        end
      end
    end
  end
  return out
end

function TrainerSource:RankGroups(classFile) return (data().overridden or {})[classFile] or {} end

function TrainerSource:PetAbilities(classFile)
  if classFile ~= "HUNTER" then return {} end
  return data().petAbilities or {}
end

function TrainerSource:QuestSpells(classFile, race)
  local out = {}
  for spellId, entries in pairs((data().questSpells or {})[classFile] or {}) do
    for _, e in ipairs(entries) do
      if forRace({ races = e.races }, race) then
        local maps = {}
        for _, area in ipairs(e.areas or { e.area }) do
          maps[#maps + 1] = ns.Zones and ns.Zones:UiMap(area) or nil
        end
        out[#out + 1] = { spellId = spellId, level = e.level, quests = e.quests, uiMapIds = maps }
        break
      end
    end
  end
  return out
end

function TrainerSource:TrainerFactions(classFile, faction)
  local f = data().factions or {}
  local out = {}
  for _, id in ipairs(((f.roles or {})[classFile] or {})[faction] or {}) do
    out[#out + 1] = { id = id, city = ((f.factions or {})[id] or {}).city == true }
  end
  return out
end

function TrainerSource:WeaponSkills(classFile, faction)
  local out = {}
  for spellId, w in pairs(data().weapons or {}) do
    if w.classes and w.classes[classFile] then
      out[#out + 1] =
        { spellId = spellId, level = w.level, cost = w.cost or 1000, masters = (w.trainers or {})[faction] or {} }
    end
  end
  return out
end

local SUMMONS = { Imp = 688, Voidwalker = 697, Succubus = 712, Incubus = 713, Felhunter = 691 }

function TrainerSource:Tomes(classFile)
  if classFile ~= "WARLOCK" then return {} end
  local tomes = data().tomes or {}
  local out = {}
  for level, list in pairs(tomes.byLevel or {}) do
    for _, t in ipairs(list) do
      out[#out + 1] = {
        itemId = t.itemId,
        level = level,
        cost = t.cost,
        family = t.family,
        summonId = SUMMONS[t.family],
        taughtSpell = (tomes.taught or {})[t.itemId],
      }
    end
  end
  return out
end

function TrainerSource:RankUps() return data().ranks or {} end

ns.SourceAdapters = ns.SourceAdapters or {}
ns.SourceAdapters.WhatsTraining = {
  id = "WhatsTraining",
  trust = "verified",
  provides = { TrainerSource = TrainerSource },
  probe = function()
    local count = 0
    for _ in pairs(ns.TrainerSpells or {}) do
      count = count + 1
    end
    if count == 0 then return false, "no trainer spells vendored" end
    return true, "classes=" .. count
  end,
}
ns.Boot:Step("Sources\\WhatsTraining\\Adapter.lua")
