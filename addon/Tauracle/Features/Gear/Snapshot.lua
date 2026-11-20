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
  ns.Journal:Append("snapshot", api.PlayerName() or "?", {
    class = api.PlayerClass(), level = api.PlayerLevel(),
    scale = ns.Plan:Get().scale and ns.Plan:Get().scale.name,
    equipped = equipped, bags = api.BagLinks(),
  })
end

ns.Events:On("PLAYER_LOGOUT", function() Snapshot:Take() end)

ns.Snapshot = Snapshot
ns.Boot:Step("Features\\Gear\\Snapshot.lua")
