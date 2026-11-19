-- licence: MIT WhatsTraining (Sveng), cut down to the shape tools/vendor.mjs reads
local _, wt = ...
local class = wt.forClass("DRUID")

local rake = {1822, 1823}

class.overriddenGroups = { rake }

class.spellsByLevel = {
	[1] = {{id = 1126, cost = 10}},
	[4] = {{id = 8921, cost = 100}, {id = 774, cost = 100}},
	[24] = {{id = 1822, cost = 2600, requiredIds = {768}}, {id = 3029, cost = 4500, requiredIds = {16942}, requiredTalentId = 16942}},
}
