-- synthetic
-- The shape of Next Step's Learned.lua, values made up for the seed tool's tests.
-- A comment with an apostrophe: the Ogre's camp.
local _, ns = ...
error("the seed tool must never run this file")
ns.LearnedShipped = {
  ["100:o1"] = { x = 10.5, y = -20.25, inst = 0, zone = 40, sub = "Fake Cave" },
  ["100:o2"] = { x = 11, y = -21, inst = 0, zone = 40, zoneName = "Westfall", n = 2 },
  ["200:o1"] = { x = 5, y = 6, inst = 2991, zone = 16593, sub = "Far Highlands" },
  ["300:o1"] = { tricky = true },
  ["300:t"] = { x = 1, y = 2, inst = 1 },
}

-- Cave entrances: the Kobold's den.
ns.EntrancesShipped = {
  ["Fake Cave"] = { { x = 30, y = -40, inst = 0, n = 2 }, { x = 31, y = -41, inst = 0, n = 1 } },
  ["Empty Den"] = { {} },
}

ns.NotesShipped = {
  ["100:o1"] = "Up the hill, not in the pit",
}
