local _, ns = ...

local SourceRegistry = {}
SourceRegistry.__index = SourceRegistry

function SourceRegistry.New()
  return setmetatable({ order = {}, byId = {}, status = {} }, SourceRegistry)
end

function SourceRegistry:Register(adapter)
  self.order[#self.order + 1] = adapter.id
  self.byId[adapter.id] = adapter
end

function SourceRegistry:Probe(id)
  local ok, healthy, detail = pcall(self.byId[id].probe)
  local up = ok and healthy == true
  self.status[id] = up and "up" or "down"
  ns.Journal:Append("source-status", id, { status = self.status[id], detail = tostring(ok and detail or healthy) })
end

function SourceRegistry:Load()
  for _, id in ipairs(self.order) do self:Probe(id) end
end

function SourceRegistry:Status(id) return self.status[id] end

local function candidates(self, portName, method)
  local ranked = ns.Plan:SourceOrder(portName, method) or self.order
  local out = {}
  for _, id in ipairs(ranked) do
    local adapter = self.byId[id]
    local port = adapter and adapter.provides[portName]
    if port and port[method] and self.status[id] == "up" then out[#out + 1] = adapter end
  end
  return out
end

function SourceRegistry:Ask(portName, method, ...)
  for _, adapter in ipairs(candidates(self, portName, method)) do
    local port = adapter.provides[portName]
    local value = port[method](port, ...)
    if value ~= nil then
      return { value = value, provenance = ns.Provenance.New(adapter.id, adapter.trust, method) }
    end
  end
  return nil
end

function SourceRegistry:Answers(portName, method, ...)
  local out = {}
  for _, adapter in ipairs(candidates(self, portName, method)) do
    local port = adapter.provides[portName]
    local value = port[method](port, ...)
    if value ~= nil then
      out[#out + 1] = { value = value, provenance = ns.Provenance.New(adapter.id, adapter.trust, method) }
    end
  end
  return out
end

ns.SourceRegistry = SourceRegistry
ns.Boot:Step("Kernel\\SourceRegistry.lua")
