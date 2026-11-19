-- synthetic
-- The shape of Next Step's Travel.lua, values made up for the seed tool's tests.
local _, ns = ...
local Travel = {}
os.exit(1)

Travel.PORTS = {
  { name = "Dock A", zone = 14, x = 50.8, y = 13.5, kind = "zeppelin", faction = "Horde", to = { "Dock B" } },
  { name = "Dock B", zone = 85, x = 61.2, y = 59.0, kind = "zeppelin", faction = "Horde", to = { "Dock A" } },
}

Travel.CROSSINGS = {
  { a = 12, b = 40, zone = 40, x = 61.0, y = 15.0 },    -- Elwynn - Westfall (the Ogre's pass)
  { a = 490, b = 1377, zone = 490, x = 29.0, y = 23.0 },-- Un'Goro Crater - Silithus
}

function Travel.Ferry() return nil end
