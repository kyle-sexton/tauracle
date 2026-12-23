local _, ns = ...
local api = ns.ClientApi

api.InCombat = function() return false end
api.After = function(_, fn) fn() end
api.PlayerGender = function() return "MALE" end
api.Locale = function() return "enUS" end
api.IsQuestComplete = function() return false end
api.MapPosFromWorld = function() return nil end
api.MapName = function() return nil end
ns.MapPins.renderer = { Clear = function() end, Draw = function() end, Highlight = function() end }
ns.RouteLine.Show = function() end
ns.Arrow.SetTarget = function() end
