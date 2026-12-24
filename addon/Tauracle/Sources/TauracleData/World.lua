local _, ns = ...

local data = ns.ClientApi.Global("TauracleData")
if type(data) ~= "table" then data = {} end

local gather = data.gather
if type(gather) == "table" and gather.ids then
  for _, object in ipairs(gather.objects) do
    object.icon = gather.iconRoot .. object.icon
  end
  local objects = {}
  for objectId, index in pairs(gather.ids) do
    objects[objectId] = gather.objects[index]
  end
  gather.ids = nil
  ns.GatherObjects, ns.GatherNodes = objects, gather.nodes
end

if type(data.travel) == "table" then ns.RXPTravel = data.travel end

local survival = data.survival
if type(survival) == "table" and survival.mobs then
  local dangers = {}
  for faction, byMap in pairs(survival.dangers) do
    dangers[faction] = {}
    for uiMapId, places in pairs(byMap) do
      local rows = {}
      for i, p in ipairs(places) do
        local m = survival.mobs[p[1]]
        rows[i] = {
          name = m[1],
          min = m[2] or nil,
          max = m[3] or nil,
          class = m[4] or nil,
          move = m[5] or nil,
          notes = m[6] or nil,
          x = p[2],
          y = p[3],
          patrol = p[4] == 1 or nil,
          path = p[5],
        }
      end
      dangers[faction][uiMapId] = rows
    end
  end
  survival.mobs, survival.dangers = nil, nil
  ns.RXPEmergency, ns.RXPDangers = survival.emergency, dangers
end

ns.Boot:Step("Sources\\TauracleData\\World.lua")
