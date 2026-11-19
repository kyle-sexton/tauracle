-- licence: MIT WhatsTraining (Sveng), cut down to the shape tools/vendor.mjs reads
local _, wt = ...
local class = wt.forClass("HUNTER")

class.spellsByLevel = {
	[4] = {{id = 1978, cost = 100}, {id = 9999, cost = 100, faction = "Horde"}},
}
