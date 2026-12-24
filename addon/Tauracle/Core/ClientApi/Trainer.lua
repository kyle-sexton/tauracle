local _, ns = ...
local ClientApi = ns.ClientApi
local plain = ClientApi.plain

function ClientApi.IsClassTrainer()
  if IsTradeskillTrainer and plain(IsTradeskillTrainer()) then return false end
  if C_Trainer and C_Trainer.GetTrainerType and Enum.TrainerType then
    return plain(C_Trainer.GetTrainerType()) == Enum.TrainerType.General
  end
  return true
end

function ClientApi.TrainerShowsAvailable()
  return GetTrainerServiceTypeFilter == nil or (plain(GetTrainerServiceTypeFilter("available")) or false) ~= false
end

function ClientApi.TrainerServices()
  local out = {}
  for index = 1, plain(GetNumTrainerServices()) or 0 do
    local name, kind, _, _, rank = GetTrainerServiceInfo(index)
    if plain(name) and plain(kind) ~= "header" then
      local data = C_TooltipInfo and C_TooltipInfo.GetTrainerService and C_TooltipInfo.GetTrainerService(index)
      local spellId = data and Enum.TooltipDataType and data.type == Enum.TooltipDataType.Spell and plain(data.id)
        or nil
      out[#out + 1] = {
        name = plain(name),
        rank = plain(rank),
        kind = plain(kind),
        cost = plain((GetTrainerServiceCost(index))) or 0,
        spellId = spellId,
      }
    end
  end
  return out
end

ns.Boot:Step("Core\\ClientApi\\Trainer.lua")
