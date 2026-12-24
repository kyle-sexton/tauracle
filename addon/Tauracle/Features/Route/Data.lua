local _, ns = ...

local api = ns.ClientApi

local Data = { state = "waiting", listeners = {} }

function Data.AddonFor(faction) return "Tauracle_Route" .. tostring(faction) end

function Data:Loading() return self.state == "waiting" or self.state == "loading" end

function Data:Missing()
  if self:Loading() then return "route loading" end
  return string.format(
    "%s did not load (%s); run node tools/route.mjs and node tools/link.mjs",
    tostring(self.addon),
    tostring(self.reason)
  )
end

function Data:Receive(data) self.received = data end

function Data:OnLoaded(fn) self.listeners[#self.listeners + 1] = fn end

local function reprobe(id)
  if ns.Sources and ns.Sources.byId[id] then ns.Sources:Probe(id) end
end

local function finish(self, state, fields)
  self.state = state
  fields.status = state
  ns.Journal:Append("route-data", self.addon, fields)
  api.After(
    0,
    api.Protect("route data", function()
      for _, fn in ipairs(self.listeners) do
        fn()
      end
    end)
  )
end

function Data:Load()
  if self.state ~= "waiting" then return end
  self.state = "loading"
  self.addon = Data.AddonFor(api.PlayerFaction())
  ns.CombatQueue:Run(function()
    local loaded, reason = api.LoadAddOn(self.addon)
    local data = self.received
    if not (loaded and data) then
      self.state, self.reason = "failed", loaded and "no data handed over" or tostring(reason)
      reprobe("RestedXP")
      reprobe("Aggregate")
      return finish(self, "failed", { reason = self.reason })
    end
    api.After(
      0,
      api.Protect("route data", function()
        ns.GeneratedRoute = data.route
        reprobe("RestedXP")
        api.After(
          0,
          api.Protect("route data", function()
            ns.GeneratedAggregate = data.aggregate
            reprobe("Aggregate")
            self.received = nil
            finish(self, "loaded", { route = data.route ~= nil, aggregate = data.aggregate ~= nil })
          end)
        )
      end)
    )
  end)
end

ns.Events:On("PLAYER_ENTERING_WORLD", function(isLogin, isReload)
  if isLogin or isReload then Data:Load() end
end)

ns.RouteData = Data
ns.Facade:Register("RouteData", Data)
ns.Boot:Step("Features\\Route\\Data.lua")
