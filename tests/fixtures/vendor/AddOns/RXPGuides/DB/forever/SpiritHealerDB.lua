-- synthetic
-- Invented spirit healers in the shape tools/vendor.mjs reads (SpiritHealerWorld[instance] = { { id, wx, wy, name } }).
local addonName, addon = ...

if addon.game ~= "FOREVER" then return end

addon.SpiritHealerWorld = {
  [0] = {
    { id = 1, wx = -100.5, wy = 20.25, name = "Field One" },
  },
  [1] = {
    { id = 2, wx = 300, wy = -40, name = "Field Two" },
    { id = 3, wx = 10, wy = 11, name = "Field Three" },
  },
}
