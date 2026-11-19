-- Learns gathering nodes from the player's own gathers, as GatherLite's methods.lua does: a gathering cast sent at a
-- target whose name is a known resource, then that cast succeeding, saves the player's position (within interact
-- range of the node) unless a node of the same resource is already known within the merge radius. Nothing is learned
-- in an instance. Saved per character in TauracleCharacter.gathered = { { objectId, uiMapId, x, y, date } };
-- Sources/Gathered/Adapter.lua serves them as a NodeSource beside the shipped data.
local _, ns = ...

local api = ns.ClientApi
local plain = api.plain

-- Mining, Herb Gathering, Opening and Pick Lock (GatherLite methods.lua), and the kind each gathers.
local SPELLS = { [2575] = "ore", [2366] = "herb", [3365] = "container", [1804] = "container" }

local Learn = { RADIUS = 0.0065 }

--- The kind a gathering cast gathers: by its spell id, else (a higher rank) by the base spell's name, as GatherLite's
--- findSpellType does.
function Learn.KindOf(spellId)
  if SPELLS[spellId] then return SPELLS[spellId] end
  local name = spellId and api.SpellName(spellId)
  if not name then return nil end
  for id, kind in pairs(SPELLS) do
    if api.SpellName(id) == name then return kind end
  end
  return nil
end
local tracker = {}

-- Lowercased resource label -> the lowest object id carrying it, for each label and alias of the shipped catalog.
local byName
local function names()
  if byName then return byName end
  byName = {}
  local ids = {}
  for id in pairs(ns.GatherObjects or {}) do ids[#ids + 1] = id end
  table.sort(ids)
  for _, id in ipairs(ids) do
    local object = ns.GatherObjects[id]
    local labels = { object.label or object.name }
    for _, alias in ipairs(object.aliases or {}) do labels[#labels + 1] = alias end
    for _, label in ipairs(labels) do
      local key = string.lower(label)
      if not byName[key] then byName[key] = id end
    end
  end
  return byName
end

--- The object id of a resource named `target` (the tooltip name the cast was sent at), or nil.
function Learn.ObjectFor(target)
  if type(target) ~= "string" then return nil end
  return names()[string.lower(target)]
end

local function store()
  local c = ns.Plan:Character()
  c.gathered = c.gathered or {}
  return c.gathered
end

local function known(objectId, uiMapId, x, y)
  local label = ns.GatherObjects and ns.GatherObjects[objectId] and ns.GatherObjects[objectId].label
  local near = Learn.RADIUS * Learn.RADIUS
  for _, n in ipairs(store()) do
    if n.objectId == objectId and n.uiMapId == uiMapId and (n.x - x) ^ 2 + (n.y - y) ^ 2 <= near then return true end
  end
  for id, maps in pairs(ns.GatherNodes or {}) do
    local object = ns.GatherObjects and ns.GatherObjects[id]
    local coords = maps[uiMapId]
    if coords and (id == objectId or (object and object.label == label)) then
      for i = 1, #coords - 1, 2 do
        if (coords[i] - x) ^ 2 + (coords[i + 1] - y) ^ 2 <= near then return true end
      end
    end
  end
  return false
end

--- Saves a gathered node unless one of the same resource is known within the radius. Returns whether it was new.
function Learn:Register(objectId, uiMapId, x, y)
  if known(objectId, uiMapId, x, y) then return false end
  local list = store()
  list[#list + 1] = { objectId = objectId, uiMapId = uiMapId, x = x, y = y, date = api.Now() }
  ns.Journal:Append("gather-learned", "object:" .. objectId, { objectId = objectId, uiMapId = uiMapId, x = x, y = y, total = #list })
  return true
end

function Learn:Sent(unit, target, castGUID, spellId)
  tracker = {}
  if unit ~= "player" or not ns.Features:IsOn("gatheringLearn") or not Learn.KindOf(spellId) or api.InInstance() then return end
  local objectId = Learn.ObjectFor(target)
  local uiMapId, x, y = api.PlayerMapPosition()
  if objectId and uiMapId and x then tracker = { objectId = objectId, cast = castGUID, spell = spellId, uiMapId = uiMapId, x = x, y = y } end
end

function Learn:Finished(unit, castGUID, spellId, succeeded)
  if unit ~= "player" or not tracker.cast or castGUID ~= tracker.cast or spellId ~= tracker.spell then return end
  local t = tracker
  tracker = {}
  if succeeded and self:Register(t.objectId, t.uiMapId, t.x, t.y) and ns.GatheringPins then ns.GatheringPins:Refresh() end
end

ns.Events:On("UNIT_SPELLCAST_SENT", function(unit, target, castGUID, spellId)
  Learn:Sent(plain(unit), plain(target), plain(castGUID), plain(spellId))
end)
ns.Events:On("UNIT_SPELLCAST_SUCCEEDED", function(unit, castGUID, spellId) Learn:Finished(plain(unit), plain(castGUID), plain(spellId), true) end)
for _, event in ipairs({ "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED" }) do
  ns.Events:On(event, function(unit, castGUID, spellId) Learn:Finished(plain(unit), plain(castGUID), plain(spellId), false) end)
end

ns.GatherLearn = Learn
ns.Boot:Step("Features\\Gathering\\Learn.lua")
