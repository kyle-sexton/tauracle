-- The open trainer window: read-only. Buying a service is an acting call and is never made here.
local _, ns = ...
local ClientApi = ns.ClientApi
local plain = ClientApi.plain

--- True when the open trainer is a class trainer (not a profession trainer).
function ClientApi.IsClassTrainer()
  if IsTradeskillTrainer and plain(IsTradeskillTrainer()) then return false end
  if C_Trainer and C_Trainer.GetTrainerType and Enum.TrainerType then
    return plain(C_Trainer.GetTrainerType()) == Enum.TrainerType.General
  end
  return true
end

--- { { name, rank, kind, cost, spellId? } } for each service the open trainer lists, as WhatsTraining's
--- Forever/Trainer.lua reads them; kind is "available", "unavailable" or "used".
function ClientApi.TrainerServices()
  local out = {}
  for index = 1, plain(GetNumTrainerServices()) or 0 do
    local name, kind, _, _, rank = GetTrainerServiceInfo(index)
    if plain(name) and plain(kind) ~= "header" then
      local data = C_TooltipInfo and C_TooltipInfo.GetTrainerService and C_TooltipInfo.GetTrainerService(index)
      local spellId = data and Enum.TooltipDataType and data.type == Enum.TooltipDataType.Spell and plain(data.id) or nil
      out[#out + 1] = { name = plain(name), rank = plain(rank), kind = plain(kind), cost = plain((GetTrainerServiceCost(index))) or 0, spellId = spellId }
    end
  end
  return out
end

ns.Boot:Step("Core\\ClientApi\\Trainer.lua")
