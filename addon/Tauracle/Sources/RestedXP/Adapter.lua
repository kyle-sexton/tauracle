-- RouteSource over the faction's Route.lua (RestedXP's guide text compiled by tools/route.mjs into
-- Tauracle_Route<Faction>, loaded after login by Features/Route/Data.lua; RXPGuides code never loads). The data is
-- git-ignored and regenerated; until it loads the probe fails with "route loading", then it is probed again.
local _, ns = ...

local api = ns.ClientApi

local function route() return ns.GeneratedRoute end

local chains = {}

local RouteSource = {}

function RouteSource:StepsFor(ctx)
  local data = route()
  if not data then return nil end
  local key = table.concat({ ctx.variant or "", ctx.faction or "", ctx.race or "", ctx.class or "" }, "|")
  local steps = chains[key]
  if not steps then
    steps = ns.RoutePort.Chain(data.guides, ctx)
    chains[key] = steps
  end
  return #steps > 0 and steps or nil
end

-- The first world point of a guide for the player's faction, with its own map coordinates beside it.
local function samplePoint(guides, faction)
  for _, guide in ipairs(guides) do
    if faction == nil or guide.faction == nil or guide.faction == faction then
      for _, step in ipairs(guide.steps) do
        local p = step.point
        if p and p.space == "world" and p.zx then return p end
      end
    end
  end
end

ns.SourceAdapters = ns.SourceAdapters or {}
ns.SourceAdapters.RestedXP = {
  id = "RestedXP",
  trust = "verified",
  provides = { RouteSource = RouteSource },
  probe = function()
    local data = route()
    if not (data and data.guides) then
      return false, ns.RouteData and ns.RouteData:Missing() or "route data not loaded (run node tools/route.mjs)"
    end
    local p = samplePoint(data.guides, api.PlayerFaction())
    if not p then return false, "no guide for faction " .. tostring(api.PlayerFaction()) end
    local head = string.format("guides=%d version=%s", #data.guides, tostring(data.rxp and data.rxp.version))
    local point, converted = ns.RoutePort.MapPoint(p, api.MapPosFromWorld)
    if not converted then return true, string.format("%s point=%d:%.3f,%.3f (guide)", head, point.uiMapId, point.x, point.y) end
    local off = math.max(math.abs(point.x - p.zx), math.abs(point.y - p.zy))
    return true, string.format("%s point=%d:%.3f,%.3f guide=%.3f,%.3f off=%.3f", head, point.uiMapId, point.x, point.y, p.zx, p.zy, off)
  end,
}
ns.Boot:Step("Sources\\RestedXP\\Adapter.lua")
