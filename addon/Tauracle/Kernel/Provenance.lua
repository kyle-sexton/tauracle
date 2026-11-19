-- Where a value came from and whether its source is trusted. Every display shows the trust mark.
local _, ns = ...

local TRUST = { verified = true, unverified = true }

local Provenance = {}

function Provenance.New(sourceId, trust, field)
  if not TRUST[trust] then error("Tauracle: trust must be verified or unverified, got " .. tostring(trust), 2) end
  return { sourceId = sourceId, trust = trust, field = field }
end

ns.Provenance = Provenance
ns.Boot:Step("Kernel\\Provenance.lua")
