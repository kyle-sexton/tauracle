-- licence: MIT WhatsTraining (Sveng), cut down to the shape tools/vendor.mjs reads
local _, wt = ...
local class = wt.forClass("WARLOCK")

wt.WarlockPetSummonIds = {
	[688] = true, -- Summon Imp
}

class.tomesByLevel = {
	[8] = {{itemId = 16302, cost = 100, family = "Imp"}},
}

class.tomeTaughtSpells = {
	[16302] = 3110,
}
