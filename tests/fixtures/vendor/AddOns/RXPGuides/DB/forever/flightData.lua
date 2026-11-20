-- synthetic
-- Invented nodes in the shape tools/vendor.mjs reads (FPDB[faction][nodeId] = { [destId] = seconds, name }): a pair
-- timed one way only, and a destination with no node row, which has no name and is dropped.
local _,addon = ...

if addon.game ~= "FOREVER" then return end

addon.FPDB = {
    ["Horde"] = {
        [11] = {
            ["name"] = "Camp Alpha, Zone One",
            [12] = 95,
            [404] = 30,
        },
        [12] = {
            ["name"] = "Bravo's Rest, Zone Two",
        },
    },
}
