local _, ns = ...

local api = ns.ClientApi

local Snapshot = {}

function Snapshot:Take()
  local equipped = {}
  for slot = 1, 19 do
    local link = api.EquippedLink(slot)
    if link then equipped[tostring(slot)] = link end
  end
  if next(equipped) == nil then return end
  local data = {
    class = api.PlayerClass(),
    level = api.PlayerLevel(),
    scale = ns.Plan:Get().scale and ns.Plan:Get().scale.name,
    equipped = equipped,
    bags = api.BagLinks(),
  }
  local parts = { tostring(data.class), tostring(data.level), tostring(data.scale) }
  for slot = 1, 19 do
    parts[#parts + 1] = equipped[tostring(slot)] or ""
  end
  for _, link in ipairs(data.bags or {}) do
    parts[#parts + 1] = link
  end
  ns.Journal:AppendChanged("snapshot", api.PlayerName() or "?", data, table.concat(parts, "|"))
end

ns.Events:On("PLAYER_LOGOUT", function() Snapshot:Take() end)

ns.Snapshot = Snapshot
ns.Boot:Step("Features\\Gear\\Snapshot.lua")
