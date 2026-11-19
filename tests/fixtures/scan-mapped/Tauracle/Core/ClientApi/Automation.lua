-- synthetic
-- The automation file makes its mapped calls, and one acting call no automation maps.
local ClientApi = {}
function ClientApi.FlyToNode(index) TakeTaxiNode(index) end
function ClientApi.SellJunk() C_MerchantFrame.SellAllJunkItems() end
function ClientApi.UseBagItem(bag, slot) C_Container.UseContainerItem(bag, slot) end
