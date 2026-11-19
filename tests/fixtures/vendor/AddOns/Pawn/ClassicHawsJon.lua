-- synthetic
-- Invented weights in the call shape tools/vendor.mjs stubs: a provider registering scales per game flavour.
local Provider = "Fixture"

local function AddScales()
	local hitPer = 8
	if VgerCore.IsClassic then
		PawnAddPluginScaleFromTemplate(Provider, 11, 2, { Strength = 9, MeleeDps = 9 })
	elseif VgerCore.IsForever then
		PawnAddPluginScaleFromTemplate(Provider, 11, 2, { Strength = 2, Agility = 1.5, MeleeDps = 4, HitRating = hitPer * 0.25 })
		PawnAddPluginScaleFromTemplate(Provider, 11, 1, { HitRating = 0, SpellHitRating = 9, CritRating = 3, SpellCritRating = 2,
			SpellHasteRating = 0, Stamina = 0, ResilienceRating = 0.2, SpellPower = 0, Health = 0.5 })
		local shield = PawnAddPluginScaleFromTemplate(Provider, 4, nil, { IsShield = PawnIgnoreStatValue, Agility = 1.2, Stamina = PawnIgnoreStatValue })
		shield.LocalizedName = PawnGetClassInfo(4) .. " " .. SECONDARYHANDSLOT
	end
	PawnSetAllScaleProviderScalesVisible(Provider, false)
	if PawnGetVisibleScaleCount() == 0 then PawnEnableAllScalesForClass() end
end

PawnAddPluginScaleProvider(Provider, PawnLocal.UI.StarterProvider, AddScales)
