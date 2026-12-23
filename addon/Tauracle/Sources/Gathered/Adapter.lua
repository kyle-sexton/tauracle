local _, ns = ...

local NodeSource = {}

local function gathered() return type(TauracleCharacter) == "table" and TauracleCharacter.gathered or {} end

function NodeSource:NodesOn(uiMapId)
  local out = {}
  for _, n in ipairs(gathered()) do
    local object = ns.GatherObjects and ns.GatherObjects[n.objectId]
    if object and n.uiMapId == uiMapId then
      local node = ns.NewGatherNode(n.objectId, object, { uiMapId = uiMapId, x = n.x, y = n.y })
      node.learned = true
      out[#out + 1] = node
    end
  end
  if #out == 0 then return nil end
  return out
end

ns.SourceAdapters = ns.SourceAdapters or {}
ns.SourceAdapters.Gathered = {
  id = "Gathered",
  trust = "verified",
  provides = { NodeSource = NodeSource },
  probe = function()
    return true, "learned=" .. #gathered()
  end,
}
ns.Boot:Step("Sources\\Gathered\\Adapter.lua")
