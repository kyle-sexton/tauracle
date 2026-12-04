-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Display/RouteLine.lua

local ns = __addon_ns
local RouteLine = ns.RouteLine
local DIM = "|cff9d9d9d"

local REASON = "A New Plague needs the A New Plague quest before it first"
local OTHER = "Betrayal from Within needs Blood Shards of Agamaggan first"
-- Route:View's longer form of a reason whose prerequisite waits on a quest in the log; the step frame's is its start.
local DEEPER = OTHER .. ", which opens after you turn in Blood Shards"
local GUIDE = "Loot Gaea Seeds as you pass through the lake and around the lake."
local LIVE = "Gerenzo Wrenchwhistle needs Further Instructions first"
local TRAIN = "Train: Bear Form (key for your plan), 1s"
local NOTE = "You need 2s more"

local function model(full, why, where) return { full = full, where = where, careful = {}, sources = {}, why = why } end
local function dim(text) return "\n" .. DIM .. text .. "|r" end

-- The hover panel's first line is Route:View's text, which joins the step's words, a stop's reason, the reasons its
-- accepts are closed ("; " between them) and the route's note with " - ". Every reason shows once, wherever it is.
local CASES = {
  { "no reason", model(GUIDE, {}), GUIDE },
  { "a reason of its own", model("Kill boars", { OTHER }), "Kill boars" .. dim(OTHER) },
  { "a reason that is the whole first line", model(REASON, { REASON }), REASON },
  { "a reason that is the first line before its place", model(REASON, { REASON }, "Tirisfal Glades 30.0, 40.0"),
    REASON .. " (Tirisfal Glades 30.0, 40.0)" },
  { "one of two reasons that is the first line", model(REASON, { REASON, OTHER }), REASON .. dim(OTHER) },
  { "a reason appended to the step's words", model(GUIDE .. " - " .. LIVE, { LIVE }, "Stonetalon Mountains 50.6, 36.6"),
    GUIDE .. " - " .. LIVE .. " (Stonetalon Mountains 50.6, 36.6)" },
  { "two reasons appended together", model(GUIDE .. " - " .. LIVE .. "; " .. OTHER, { LIVE, OTHER }), GUIDE .. " - " .. LIVE .. "; " .. OTHER },
  { "one reason appended and one only in the reasons", model(GUIDE .. " - " .. LIVE, { LIVE, REASON }), GUIDE .. " - " .. LIVE .. dim(REASON) },
  { "the longer form of a reason appended", model(GUIDE .. " - " .. DEEPER, { OTHER }), GUIDE .. " - " .. DEEPER },
  { "an inserted stop's reason appended", model("Train at Gennia Runetotem - " .. TRAIN, { TRAIN }), "Train at Gennia Runetotem - " .. TRAIN },
  { "the route's note appended", model(GUIDE .. " - " .. NOTE, { NOTE }), GUIDE .. " - " .. NOTE },
  { "a stop's reason, a closed accept and the note all appended", model("Train at X - " .. TRAIN .. " - " .. LIVE .. " - " .. NOTE,
    { TRAIN, LIVE, NOTE }), "Train at X - " .. TRAIN .. " - " .. LIVE .. " - " .. NOTE },
}

describe("Route hover panel reasons", function()
  for _, case in ipairs(CASES) do
    it("shows " .. case[1] .. " once", function() expect(RouteLine.Detail(case[2])).to_equal(case[3]) end)
  end
end)
