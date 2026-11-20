-- While the Pawn addon is loaded, journals Pawn's verdict beside Tauracle's for each item (pawn-compare), so
-- `node tools/parity.mjs --compare Pawn` measures how often the two agree on the same scale.
local _, ns = ...

local api = ns.ClientApi

local Live = {}

--- Pawn's full name for the plan's scale: provider "Classic", the class token, then the spec number if any.
function Live:ScaleName()
  local scale, class = ns.Plan:Get().scale, api.PlayerClass()
  if not (scale and class) then return nil end
  local spec = (scale.spec and scale.spec ~= 0) and tostring(scale.spec) or ""
  return "\"Classic\":" .. class .. spec
end

--- Why a verdict cannot be compared, or nil when it can.
local function skipReason(v, pawn)
  if not v.score then return "no-tauracle-score" end
  if not (v.provenance and v.provenance.sourceId == "Pawn") then return "not-pawn-scored" end
  -- Pawn returns nothing both while data loads and for a hovered item already worn in a one-slot place.
  if not pawn.ready then return v.equipped and "pawn-silent-equipped" or "pawn-not-ready" end
  if pawn.value == nil then return "scale-hidden-in-pawn" end
  return nil
end

--- Journals the pair (unless `quiet`) and returns the entry's data; nil when Pawn is not loaded or the plan has no
--- scale.
function Live:Compare(link, v, quiet)
  if not api.PawnLoaded() then return end
  local scaleName = self:ScaleName()
  if not scaleName then return end
  local pawn = api.PawnVerdict(link, scaleName)
  local data = { scale = scaleName, tauracle = v.isUpgrade == true, tauracleScore = v.score, tauraclePercent = v.percent,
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
