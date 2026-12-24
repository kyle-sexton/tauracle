local _, ns = ...

local RouteSteps = {}

function RouteSteps.step(id, elements, extra)
  local s = { id = id, elements = elements, guards = {}, warnings = {} }
  for k, v in pairs(extra or {}) do
    s[k] = v
  end
  return s
end

function RouteSteps.accept(q) return { kind = "accept", questId = q } end
function RouteSteps.complete(q) return { kind = "complete", questId = q } end
function RouteSteps.turnin(q) return { kind = "turnin", questId = q } end

function RouteSteps.ids(items)
  local out = {}
  for i, item in ipairs(items) do
    out[i] = item.step.id
  end
  return out
end

ns.RouteSteps = RouteSteps
