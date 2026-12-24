local _, ns = ...

local CombatQueue = { pending = {} }

function CombatQueue:Run(change)
  if ns.ClientApi.InCombat() then
    self.pending[#self.pending + 1] = change
  else
    change()
  end
end

ns.Events:On("PLAYER_REGEN_ENABLED", function()
  local pending = CombatQueue.pending
  CombatQueue.pending = {}
  for _, change in ipairs(pending) do
    ns.ClientApi.Protect("combat queue", change)()
  end
end)

ns.CombatQueue = CombatQueue
ns.Boot:Step("Core\\CombatQueue.lua")
