local _, ns = ...

local api = ns.ClientApi

local function training()
  local data = api.Global("TauracleData")
  return type(data) == "table" and type(data.training) == "table" and data.training or nil
end

local SIDES = { Alliance = 1, Horde = 2 }

local function contains(list, value)
  for _, v in ipairs(list) do
    if v == value then return true end
  end
  return false
end

local function forRace(races, race) return races == nil or contains(races, race) end

local TrainerSource = {}

function TrainerSource:SpellsFor(classFile, faction, level, race)
  local t = training()
  local spells = t and t.spells[classFile]
  if not spells then return nil end
  local out = {}
  for spellId, row in pairs(spells) do
    local side = row[3] or 0
    if row[1] <= level and (side == 0 or side == SIDES[faction]) and forRace(row[4], race) then
      out[#out + 1] =
        { spellId = spellId, level = row[1], cost = row[2], requiredIds = row[5], requiredTalentId = row[6] }
    end
  end
  return out
end

function TrainerSource:RankGroups(classFile)
  local t = training()
  if not t then return nil end
  return t.groups[classFile] or {}
end

function TrainerSource:PetAbilities(classFile)
  local t = training()
  if not t then return nil end
  if classFile ~= "HUNTER" then return {} end
  return t.pets
end

function TrainerSource:QuestSpells(classFile, race)
  local t = training()
  if not t then return nil end
  local out = {}
  for spellId, entries in pairs(t.quests[classFile] or {}) do
    for _, e in ipairs(entries) do
      if forRace(e.races, race) then
        local maps = {}
        for _, area in ipairs(e.areas) do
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
  local t = training()
  if not t then return nil end
  local out = {}
  for _, f in ipairs((t.factions[classFile] or {})[faction] or {}) do
    out[#out + 1] = { id = f.id, city = f.city == true }
  end
  return out
end

function TrainerSource:WeaponSkills(classFile, faction)
  local t = training()
  if not t then return nil end
  local out = {}
  for spellId, w in pairs(t.weapons) do
    if contains(w.classes or {}, classFile) then
      out[#out + 1] =
        { spellId = spellId, level = w.level, cost = w.cost or 1000, masters = (w.masters or {})[faction] or {} }
    end
  end
  return out
end

local SUMMONS = { Imp = 688, Voidwalker = 697, Succubus = 712, Incubus = 713, Felhunter = 691 }

function TrainerSource:Tomes(classFile)
  local t = training()
  if not t then return nil end
  if classFile ~= "WARLOCK" then return {} end
  local out = {}
  for _, tome in ipairs(t.tomes) do
    out[#out + 1] = {
      itemId = tome.itemId,
      level = tome.level,
      cost = tome.cost,
      family = tome.family,
      summonId = SUMMONS[tome.family],
      taughtSpell = tome.taughtSpell,
    }
  end
  return out
end

function TrainerSource:RankUps()
  local t = training()
  return t and t.ranks
end

ns.SourceAdapters = ns.SourceAdapters or {}
ns.SourceAdapters.TauracleDataTrainer = {
  id = "TauracleDataTrainer",
  trust = "verified",
  provides = { TrainerSource = TrainerSource },
  probe = function()
    local t = training()
    local count = 0
    for _ in pairs(t and t.spells or {}) do
      count = count + 1
    end
    if count == 0 then return false, "no Tauracle_Data training" end
    return true, "classes=" .. count
  end,
}
ns.Boot:Step("Sources\\TauracleData\\Trainer.lua")
