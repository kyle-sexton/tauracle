-- On logout or /reload, saves what the character wears and carries, so Claude can answer
-- "what should I wear" from the save file (tools/ask.mjs).
local _, ns = ...

local api = ns.ClientApi

local Snapshot = {}

function Snapshot:Take()
  local equipped = {}
  for slot = 1, 19 do
    local link = api.EquippedLink(slot)
    if link then equipped[tostring(slot)] = link end
  end
  -- A real logout can read no worn gear by then; an empty snapshot would hide the last real one.
  if next(equipped) == nil then return end
  local data = { class = api.PlayerClass(), level = api.PlayerLevel(),
    scale = ns.Plan:Get().scale and ns.Plan:Get().scale.name, equipped = equipped, bags = api.BagLinks() }
  -- Journalled only when something in it changed since the last one (tools/ask.mjs reads the latest).
  local parts = { tostring(data.class), tostring(data.level), tostring(data.scale) }
  for slot = 1, 19 do parts[#parts + 1] = equipped[tostring(slot)] or "" end
  for _, link in ipairs(data.bags or {}) do parts[#parts + 1] = link end
  ns.Journal:AppendChanged("snapshot", api.PlayerName() or "?", data, table.concat(parts, "|"))
end

ns.Events:On("PLAYER_LOGOUT", function() Snapshot:Take() end)

ns.Snapshot = Snapshot
ns.Boot:Step("Features\\Gear\\Snapshot.lua")
