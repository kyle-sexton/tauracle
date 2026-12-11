-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Survival/Options.lua
-- loads: addon/Tauracle/Features/Survival/Threat.lua
-- loads: addon/Tauracle/Features/Survival/Holds.lua

local ns = __addon_ns
local api = ns.ClientApi
local MAP, LEVEL = 9, 28
local STEELSNAP, GALAK, DONE = 1131, 4000, 4001

api.PlayerLevel = function() return LEVEL end
api.PlayerFaction = function() return "Horde" end
local class, known = "DRUID", {}
api.PlayerClass = function() return class end
api.KnownSpell = function(id) return known[id] == true end
api.Now = function() return 100 end
api.MapSize = function(uiMapId) if uiMapId == MAP then return 1000, 1000 end end
api.QuestLogIds = function() return { STEELSNAP, GALAK, DONE } end
api.IsQuestComplete = function(q) return q == DONE end
api.QuestObjectives = function() return { { required = 1, finished = false } } end

local MOBS = {
  [1] = { id = 1, name = "Steelsnap", maxLevel = 30, rank = "normal", family = "Hyena", react = { Horde = "hostile" } },
  [2] = { id = 2, name = "Pesterhide Snarler", maxLevel = 29, rank = "normal", family = "Hyena", react = { Horde = "hostile" } },
  [3] = { id = 3, name = "Galak Mauler", maxLevel = 27, rank = "normal", family = "Humanoid", react = { Horde = "hostile" } },
}
local SPAWNS = { { 1, 0.2, 0.2 }, { 2, 0.205, 0.2 }, { 2, 0.2, 0.205 }, { 3, 0.6, 0.6 } }
ns.Mobs = {
  Mob = function(_, id) return MOBS[id] end,
  Spawns = function() return nil end,
  Near = function(_, _, x, y, dx, dy)
    local out = {}
    for _, s in ipairs(SPAWNS) do
      if math.abs(s[2] - x) <= dx and math.abs(s[3] - y) <= dy then out[#out + 1] = { npcId = s[1], x = s[2], y = s[3] } end
    end
    return out
  end,
}
local QUESTS = {
  [STEELSNAP] = { name = "Steelsnap", objectives = { { kind = "item", npcs = { 1 }, points = { { uiMapId = MAP, x = 0.2, y = 0.2 } } } } },
  [GALAK] = { name = "Galak Raid", objectives = { { kind = "creature", npcs = { 3 }, points = { { uiMapId = MAP, x = 0.6, y = 0.6 } } } } },
  [DONE] = { name = "Done Quest", objectives = {} },
}
ns.Sources = { Ask = function(_, port, method, q)
  if port == "QuestSource" and method == "Quest" and QUESTS[q] then return { value = QUESTS[q] } end
end }

TauracleJournal, TauracleCharacter = nil, nil
ns.Journal:Init()
ns.Settings:Use(ns.SettingsAdapters.Memory.New())
local H = ns.ThreatHolds

describe("Threat holds for the quests in the log", function()
  it("holds Steelsnap's 3-mob pull until 32, not the lone Galak, and names it on the Later line", function()
    H:Forget()
    expect({ H:Held(STEELSNAP), H:Held(GALAK) or "none" }).to_equal({ 32, "none" })
    local later = H:Later()
    expect({ later.questId, later.held, later.text }).to_equal({ STEELSNAP, true, "Later: Steelsnap at level 32 (a 3-mob pull now)" })
    local e = TauracleJournal.entries[#TauracleJournal.entries]
    expect({ e.kind, e.subject, e.data.back, e.data.pull }).to_equal({ "threat-hold", STEELSNAP, 32, 3 })
  end)

  it("lets go once the log shows the kill objective finished, with no event needed", function()
    api.QuestObjectives = function() return { { required = 1, finished = true } } end
    expect(H:Held(STEELSNAP) or "none").to_equal("none")
    api.QuestObjectives = function() return { { required = 1, finished = false } } end
    expect(H:Held(STEELSNAP)).to_equal(32)
  end)

  it("holds nothing with the setting off", function()
    H:Forget()
    ns.Settings:Set("threatHold", false)
    expect({ H:Held(STEELSNAP) or "none", H:Later() or "none" }).to_equal({ "none", "none" })
    ns.Settings:Set("threatHold", true)
  end)

  it("lets go of a quest the player chose to do now, and journals the choice", function()
    H:Forget()
    H:Override(STEELSNAP)
    local e = TauracleJournal.entries[#TauracleJournal.entries]
    expect({ e.kind, e.subject, H:Held(STEELSNAP) or "none" }).to_equal({ "threat-override", STEELSNAP, "none" })
  end)
end)

describe("Threat holds for a class that can tank", function()
  local function steelsnapAs(who, spells)
    class, known = who, spells
    TauracleCharacter.route.threatOverride = {}
    H:Forget()
    local back = H:Held(STEELSNAP)
    class, known = "DRUID", {}
    H:Forget()
    return back
  end

  it("lets a druid who knows Bear Form take Steelsnap's 3-mob pull (score 6.84 x 1.2^(2*(29-level))) at 31, under 1.2 x 3, a level before the solo limit lets go at 32", function()
    expect(steelsnapAs("DRUID", { [5487] = true })).to_equal(31)
  end)

  it("counts Dire Bear Form, which takes Bear Form's place in the spellbook", function()
    expect(steelsnapAs("DRUID", { [9634] = true })).to_equal(31)
  end)

  it("keeps the solo limit for a druid without Bear Form and for a class with no tanking row", function()
    expect({ steelsnapAs("DRUID", {}), steelsnapAs("WARRIOR", { [5487] = true }), steelsnapAs("MAGE", {}) }).to_equal({ 32, 32, 32 })
  end)
end)
