-- synthetic
-- Invented template data in the shape tools/vendor.mjs reads: a template finder, a starter-values builder and a
-- per-class list of stats the class can never use.
function PawnFindScaleTemplate(ClassID, SpecID)
	for _, Template in pairs(PawnScaleTemplatesClassic) do
		if Template.ClassID == ClassID then return Template end
	end
	VgerCore.Fail("no template for " .. tostring(ClassID))
end

function PawnGetStatValuesForTemplate(Template)
	local Values = { Stamina = 0.01, Armor = 0.1, HitRating = 1, SpellHitRating = 1, CritRating = 1, SpellCritRating = 1, HasteRating = 1, SpellHasteRating = 1, Mana = 1 }
	for _, Stat in pairs(PawnNeverUsableStats[Template.ClassID]) do Values[Stat] = PawnIgnoreStatValue end
	return Values
end

PawnScaleTemplatesClassic = { { ClassID = 11 }, { ClassID = 4 } }

PawnNeverUsableStats = { [11] = { "IsWand", "IsPlate" }, [4] = { "IsPlate" } }

if VgerCore.IsForever then
	tinsert(PawnNeverUsableStats[4], "IsMail")
end
