local _, ns = ...
local ClientApi = ns.ClientApi

function ClientApi.PawnLoaded()
  return type(PawnGetItemData) == "function"
    and type(PawnIsItemAnUpgrade) == "function"
    and type(PawnGetSingleValueFromItem) == "function"
end

local function counted(...) return select("#", ...), ... end

function ClientApi.PawnVerdict(link, scaleName)
  local item = PawnGetItemData(link)
  if not item then return { ready = false } end
  local n, upgrades, _, best, secondBest = counted(PawnIsItemAnUpgrade(item))
  if n == 0 then return { ready = false } end
  local verdict = {
    ready = true,
    upgrade = false,
    equipped = ((best and best[scaleName]) or (secondBest and secondBest[scaleName])) == true,
  }
  for _, u in ipairs(upgrades or {}) do
    if u.ScaleName == scaleName then
      verdict.upgrade, verdict.percent = true, u.PercentUpgrade
    end
  end
  local _, unenchanted = PawnGetSingleValueFromItem(item, scaleName)
  verdict.value = unenchanted
  return verdict
end

ns.Boot:Step("Core\\ClientApi\\Pawn.lua")
