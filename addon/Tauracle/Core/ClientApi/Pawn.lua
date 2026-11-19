-- Pawn's own item verdicts, read while the Pawn addon is loaded so Tauracle's can be checked against them
-- (Sources/Pawn/Live.lua). Read-only calls into Pawn's public functions (installed Pawn.lua lines 1328, 1700, 3590).
local _, ns = ...
local ClientApi = ns.ClientApi

function ClientApi.PawnLoaded()
  return type(PawnGetItemData) == "function" and type(PawnIsItemAnUpgrade) == "function"
    and type(PawnGetSingleValueFromItem) == "function"
end

local function counted(...) return select("#", ...), ... end

--- Pawn's verdict for `link` on the scale `scaleName` (Pawn's full name, "\"Classic\":DRUID2"): { ready = false }
--- while Pawn cannot say yet, else { ready = true, upgrade, percent, equipped, value }; value (Pawn's unenchanted
--- score) is nil when that scale is hidden in Pawn.
function ClientApi.PawnVerdict(link, scaleName)
  local item = PawnGetItemData(link)
  if not item then return { ready = false } end
  local n, upgrades, _, best, secondBest = counted(PawnIsItemAnUpgrade(item))
  if n == 0 then return { ready = false } end
  local verdict = { ready = true, upgrade = false, equipped = ((best and best[scaleName]) or (secondBest and secondBest[scaleName])) == true }
  for _, u in ipairs(upgrades or {}) do
    if u.ScaleName == scaleName then verdict.upgrade, verdict.percent = true, u.PercentUpgrade end
  end
  local _, unenchanted = PawnGetSingleValueFromItem(item, scaleName)
  verdict.value = unenchanted
  return verdict
end

ns.Boot:Step("Core\\ClientApi\\Pawn.lua")
