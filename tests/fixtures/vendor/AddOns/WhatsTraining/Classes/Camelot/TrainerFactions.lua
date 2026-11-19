-- licence: MIT WhatsTraining (Sveng), cut down to the shape tools/vendor.mjs reads
local _, wt = ...

wt.TrainerFactions = {
	factions = {
		[81] = { side = 2, city = true },
		[609] = { side = 0 },
	},
	roles = {
		DRUID = {
			Horde = { 81, 609 },
		},
	},
	npcs = {
		[11869] = 81,
	},
}
