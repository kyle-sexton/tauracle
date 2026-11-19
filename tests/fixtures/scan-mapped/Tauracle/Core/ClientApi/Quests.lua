-- synthetic
-- A mapped call made from a ClientApi file other than the one it maps to.
local ClientApi = {}
function ClientApi.Fly() TakeTaxiNode(1) end
function ClientApi.Pick(id) C_GossipInfo.SelectOption(id, "", true) end
