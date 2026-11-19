local ScaleProviderName = "Classic"

function PawnClassicScaleProvider_AddScales()
	local HitRatingPer
	if VgerCore.IsClassic or VgerCore.IsForever then
		HitRatingPer = 10
	end
	if VgerCore.IsClassic or VgerCore.IsBurningCrusade then
		PawnAddPluginScaleFromTemplate(ScaleProviderName, 11, 2, { Strength=1.48, MeleeDps=0 })
	elseif VgerCore.IsForever then
		PawnAddPluginScaleFromTemplate(ScaleProviderName, 11, 2, { Strength=1.3, Agility=1, MeleeDps=6, HitRating=HitRatingPer*0.5 })
		PawnAddPluginScaleFromTemplate(ScaleProviderName, 4, nil, { IsShield=PawnIgnoreStatValue, Agility=1 }).LocalizedName = select(1, PawnGetClassInfo(4)) .. ": " .. SECONDARYHANDSLOT
	end
	local _, Class = UnitClass("player")
	PawnSetAllScaleProviderScalesVisible(ScaleProviderName, false)
	if PawnGetVisibleScaleCount() == 0 then PawnEnableAllScalesForClass() end
end

PawnAddPluginScaleProvider(ScaleProviderName, PawnLocal.UI.StarterProvider, PawnClassicScaleProvider_AddScales)
