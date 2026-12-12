local _, ns = ...

local api = ns.ClientApi

local Live = {}

function Live:ScaleName()
  local scale, class = ns.Plan:Get().scale, api.PlayerClass()
  if not (scale and class) then return nil end
  local spec = (scale.spec and scale.spec ~= 0) and tostring(scale.spec) or ""
  return "\"Classic\":" .. class .. spec
end

local function skipReason(v, pawn)
  if not v.score then return "no-tauracle-score" end
  if not (v.provenance and v.provenance.sourceId == "Pawn") then return "not-pawn-scored" end
  if not pawn.ready then return v.equipped and "pawn-silent-equipped" or "pawn-not-ready" end
  if pawn.value == nil then return "scale-hidden-in-pawn" end
  return nil
end

function Live:Compare(link, v, quiet)
  if not api.PawnLoaded() then return end
  local scaleName = self:ScaleName()
  if not scaleName then return end
  local pawn = api.PawnVerdict(link, scaleName)
  local upgradeAtAnyRequiredLevel = v.isUpgrade == true or (v.fromLevel ~= nil and not v.wrongArmor)
  local data = { scale = scaleName, tauracle = upgradeAtAnyRequiredLevel, tauracleScore = v.score, tauraclePercent = v.percent,
    source = v.provenance and v.provenance.sourceId }
  local reason = skipReason(v, pawn)
  if reason then
    data.status, data.reason = "skipped", reason
  else
    data.status, data.pawn, data.pawnValue, data.pawnPercent = "compared", pawn.upgrade, pawn.value, pawn.percent
    data.agree = data.pawn == data.tauracle
  end
  if not quiet then ns.Journal:Append("pawn-compare", "item:" .. v.itemId, data) end
  return data
end

ns.PawnLive = Live
ns.Boot:Step("Sources\\Pawn\\Live.lua")
