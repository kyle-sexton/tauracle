-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Automation.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Quests/Options.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Display/MapPins.lua
-- loads: addon/Tauracle/Features/Quests/Rules.lua
-- loads: addon/Tauracle/Features/Quests/Objectives.lua
-- loads: addon/Tauracle/Sources/Quests/Port.lua
-- loads: addon/Tauracle/Sources/QuestieDB/Adapter.lua
-- loads: addon/Tauracle/Sources/TauracleData/Adapter.lua

-- QuestieDB stores no required amount for any objective: the number after an objective's text is a map-icon enum
-- (src/corrections/enum/icons.lua: 3 EVENT, 5 TALK, 17 INTERACT; normalize.lua pads a missing one with 0), or for a
-- spell objective the item it needs. Every kind with every such value must give no count and no " xN" text.

local ns = __addon_ns

-- Each QuestieDB objective kind: its slot in `objectives`, the entry for a given icon value (QuestieDB's own layout,
-- src/meta/normalize.lua padObjectives), and the text the player is shown when the entry has no text of its own.
local KINDS = {
  { kind = "creature", slot = 1, entry = function(icon) return { 300, nil, icon } end, shown = "Kill Sunscale Raptor" },
  { kind = "object", slot = 2, entry = function(icon) return { 200, nil, icon } end, shown = "Use Water Pool" },
  { kind = "item", slot = 3, entry = function(icon) return { 400, nil, icon } end, shown = "Collect Raptor Horn" },
  { kind = "killcredit", slot = 5, entry = function(icon) return { { 300 }, 301, nil, icon } end, shown = "Kill Deviate Ravager" },
  { kind = "spell", slot = 6, entry = function(item) return { 133, "Cast the totem", item } end, shown = "Cast the totem" },
}
-- nil stands for a slot QuestieDB leaves out.
local ICONS = { 0, 3, 5, 17, nil }
local ICON_CASES = 5

local quests, cases = {}, {}
for k, spec in ipairs(KINDS) do
  for i = 1, ICON_CASES do
    local id = k * 100 + i
    local objectives = {}
    objectives[spec.slot] = { spec.entry(ICONS[i]) }
    quests[id] = { name = "Quest " .. id, objectives = objectives }
    cases[#cases + 1] = { id = id, kind = spec.kind, icon = ICONS[i], shown = spec.shown }
  end
end
quests[900] = { name = "Reputation", objectives = { nil, nil, nil, { 76, 3000 } } }
quests[901] = { name = "Event", objectives = {}, triggerEnd = { "Find the camp", { [141] = { { 60, 60 } } } } }

local npcs = {
  [300] = { name = "Sunscale Raptor", rank = 0, spawns = { [141] = { { 40, 40 } } } },
  [301] = { name = "Deviate Ravager", rank = 0 },
}
local objects = { [200] = { name = "Water Pool", spawns = { [141] = { { 20, 80 } } } } }
local items = { [400] = { name = "Raptor Horn", npcDrops = { 300 }, objectDrops = {} } }
local function entity(rows)
  return {
    Get = function(id, key) return rows[id] and rows[id][key] end,
    GetAllIds = function() local ids = {} for id in pairs(rows) do ids[#ids + 1] = id end table.sort(ids) return ids end,
  }
end
TauracleQuestieDB = { Quest = entity(quests), Npc = entity(npcs), Object = entity(objects), Item = entity(items) }
ns.ClientApi.Global = function(name) return _G[name] end
TauracleData = { zones = { [141] = { 1438 } } }

local source = ns.SourceAdapters.QuestieDB.provides.QuestSource

describe("QuestieDB objective amounts", function()
  for _, c in ipairs(cases) do
    it(string.format("%s objective, icon %s: no count, shown as %q", c.kind, tostring(c.icon), c.shown), function()
      local o = source:Quest(c.id).objectives
      expect({ #o, o[1].kind, o[1].count }).to_equal({ 1, c.kind, nil })
      expect(ns.QuestObjectives.Text(o[1])).to_equal(c.shown)
    end)
  end

  it("reputation and event objectives carry no count either", function()
    local rep, event = source:Quest(900).objectives[1], source:Quest(901).objectives[1]
    expect({ rep.kind, rep.id, rep.count, event.kind, event.text, event.count }).to_equal({ "reputation", 76, nil, "event", "Find the camp", nil })
  end)

  it("shows no amount for an objective that still carries one, as older quest data does", function()
    local stale = { kind = "creature", id = 300, name = "Sunscale Raptor", count = 3 }
    expect(ns.QuestObjectives.Text(stale)).to_equal("Kill Sunscale Raptor")
  end)

  it("asks for no nameless target", function()
    expect(ns.QuestObjectives.Text({ kind = "creature", id = 255013 })).to_equal("Quest objective")
  end)
end)
