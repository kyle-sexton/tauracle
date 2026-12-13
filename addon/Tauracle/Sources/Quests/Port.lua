local _, ns = ...

local api = ns.ClientApi

local CELL = 0.5
local MOST = 200

local function onePerCell(points, cell)
  local taken, out = {}, {}
  for _, p in ipairs(points) do
    local key = cell and (math.floor(math.floor(p[1] * 10 + 0.5) / (cell * 10)) * 100000 + math.floor(math.floor(p[2] * 10 + 0.5) / (cell * 10))) or #out + 1
    if (p[1] ~= 0 or p[2] ~= 0) and not taken[key] then
      taken[key] = true
      out[#out + 1] = p
    end
  end
  return out
end

local function addPoints(lib, starts, spawns, cell, maps)
  for areaId, points in pairs(spawns or {}) do
    local uiMapId = lib.UiMap and lib.UiMap(areaId) or (ns.Zones and ns.Zones:UiMap(areaId))
    if uiMapId and uiMapId ~= 0 and (not maps or maps[uiMapId]) then
      local size = cell
      local kept = onePerCell(points, size)
      while size and #kept > MOST do
        size = size * 2
        kept = onePerCell(kept, size)
      end
      for _, p in ipairs(kept) do starts[#starts + 1] = { uiMapId = uiMapId, x = p[1] / 100, y = p[2] / 100 } end
    end
  end
end

-- Elite is cmangos creature_template rank 1-3 (rank 4 is rare without elite):
-- https://github.com/cmangos/issues/wiki/creature_template#rank
local function npcPoints(lib, ids)
  local points, elite = {}, #ids > 0
  for _, npcId in ipairs(ids) do
    addPoints(lib, points, lib.Npc.Get(npcId, "spawns"), CELL)
    local rank = lib.Npc.Get(npcId, "rank") or 0
    if rank < 1 or rank > 3 then elite = false end
  end
  return points, elite
end

local function questMaps(lib, id, field)
  local list = lib.QuestMaps and lib.QuestMaps(id, field)
  if type(list) ~= "table" or #list == 0 then return nil end
  local set = {}
  for _, m in ipairs(list) do set[m] = true end
  return set
end

local ITEM_SOURCES = 3
local function itemDrops(lib, itemId)
  local points, from, rewardOf = {}, {}, nil
  local function add(kind, entity, id)
    if #from >= ITEM_SOURCES then return end
    addPoints(lib, points, entity.Get(id, "spawns"), CELL)
    from[#from + 1] = { kind = kind, name = entity.Get(id, "name") }
  end
  for _, npcId in ipairs(lib.Item.Get(itemId, "npcDrops") or {}) do add("npc", lib.Npc, npcId) end
  for _, objectId in ipairs(lib.Item.Get(itemId, "objectDrops") or {}) do add("object", lib.Object, objectId) end
  if #from == 0 and lib.ItemRewardOf then
    for _, questId in ipairs(lib.ItemRewardOf(itemId) or {}) do
      if #from >= ITEM_SOURCES then break end
      local finishedBy, maps = lib.Quest.Get(questId, "finishedBy") or {}, questMaps(lib, questId, "endMaps")
      for _, npcId in ipairs(finishedBy[1] or {}) do addPoints(lib, points, lib.Npc.Get(npcId, "spawns"), CELL, maps) end
      for _, objectId in ipairs(finishedBy[2] or {}) do addPoints(lib, points, lib.Object.Get(objectId, "spawns"), CELL, maps) end
      from[#from + 1] = { kind = "quest", name = lib.Quest.Get(questId, "name") }
      rewardOf = rewardOf or {}
      rewardOf[#rewardOf + 1] = questId
    end
  end
  return points, from, rewardOf
end

local FACTION_LETTER = { Horde = "H", Alliance = "A" }

local function friendlyNpc(lib, npcId)
  local friendly = lib.Npc.Get(npcId, "friendlyToFaction")
  if friendly ~= "A" and friendly ~= "H" then return true end
  local mine = FACTION_LETTER[api.PlayerFaction() or ""]
  return mine == nil or friendly == mine
end

local function itemSources(lib, itemId)
  local npcs, objects = lib.Item.Get(itemId, "npcDrops") or {}, lib.Item.Get(itemId, "objectDrops") or {}
  if #npcs + #objects > 0 then return npcs, objects, {} end
  local vendors = {}
  for _, id in ipairs(lib.Item.Get(itemId, "vendors") or {}) do
    if friendlyNpc(lib, id) then vendors[#vendors + 1] = id end
  end
  if #vendors > 0 then return {}, {}, vendors end
  npcs, objects = {}, {}
  for _, container in ipairs(lib.Item.Get(itemId, "itemDrops") or {}) do
    for _, id in ipairs(lib.Item.Get(container, "npcDrops") or {}) do npcs[#npcs + 1] = id end
    for _, id in ipairs(lib.Item.Get(container, "objectDrops") or {}) do objects[#objects + 1] = id end
  end
  return npcs, objects, {}
end

local function first(lib, kind, id)
  local hints = lib.ObjectiveFirst and lib.ObjectiveFirst[kind .. "ObjectiveFirst"]
  return hints ~= nil and hints[id] == true
end

-- QuestieDB objectives = { creatures, objects, items, reputation, killCredits, spells } (src/meta/normalize.lua):
-- creatures, objects and items { id, text?, icon }; reputation { factionId, value }; killCredits { npcIds, creditId,
-- text?, icon }; spells { spellId, text?, itemId }; then the event objective (triggerEnd { text, spawns }). The icon is
-- a map-icon enum, not an amount: QuestieDB stores no required amount. Items are found
-- where their drop NPCs and objects spawn, the objects also listed (`objects` = { { id, name, points } }, QuestieDB item objectDrops) when any hold the item. The order is
-- the game's: Questie's QuestieDB.GetQuest builds the same list, and a kind ObjectiveFirst names goes to the front.
local function objectives(lib, id)
  local raw, out = lib.Quest.Get(id, "objectives") or {}, {}
  local counts = (lib.ObjectiveCounts and lib.ObjectiveCounts(id)) or {}
  local function add(hint, kind, objectiveId, name, text, points, elite, npcs, objects, mobs)
    local o = { kind = kind, id = objectiveId, name = name, text = text, points = points, elite = elite, npcs = npcs, objects = objects,
      mobs = mobs, required = objectiveId and counts[kind .. ":" .. objectiveId] }
    if hint and first(lib, hint, id) then table.insert(out, 1, o) else out[#out + 1] = o end
    return o
  end
  for _, o in ipairs(raw[1] or {}) do
    local points, elite = npcPoints(lib, { o[1] })
    add(nil, "creature", o[1], lib.Npc.Get(o[1], "name"), o[2], points, elite, { o[1] })
  end
  for _, o in ipairs(raw[2] or {}) do
    local points = {}
    addPoints(lib, points, lib.Object.Get(o[1], "spawns"), CELL)
    add("object", "object", o[1], lib.Object.Get(o[1], "name"), o[2], points, false)
  end
  for _, o in ipairs(raw[3] or {}) do
    local droppers, objectDrops, vendors = itemSources(lib, o[1])
    local points, elite = npcPoints(lib, droppers)
    if #vendors > 0 then points = npcPoints(lib, vendors) end
    -- Each mob that drops the item, with its own spawns: the mobs a loot objective asks the player to kill.
    local mobs = {}
    for _, npcId in ipairs(droppers) do
      mobs[#mobs + 1] = { name = lib.Npc.Get(npcId, "name"), points = (npcPoints(lib, { npcId })) }
    end
    local objects = {}
    for _, objectId in ipairs(objectDrops) do
      local own = {}
      addPoints(lib, own, lib.Object.Get(objectId, "spawns"), CELL)
      for _, p in ipairs(own) do points[#points + 1] = p end
      objects[#objects + 1] = { id = objectId, name = lib.Object.Get(objectId, "name"), points = own }
      elite = false
    end
    local item = add("item", "item", o[1], lib.Item.Get(o[1], "name"), o[2], points, elite, droppers, #objects > 0 and objects or nil,
      #mobs > 0 and mobs or nil)
    if #vendors > 0 then item.vendors = vendors end
  end
  if raw[4] then add(nil, "reputation", raw[4][1], nil, nil, {}, false) end
  for _, o in ipairs(raw[5] or {}) do
    local points, elite = npcPoints(lib, o[1] or {})
    add("killCredit", "killcredit", o[2], lib.Npc.Get(o[2], "name"), o[3], points, elite, o[1] or {})
  end
  for _, o in ipairs(raw[6] or {}) do add("spell", "spell", o[1], nil, o[2], {}, false) end
  local trigger = lib.Quest.Get(id, "triggerEnd")
  if trigger then
    local points = {}
    addPoints(lib, points, trigger[2], CELL)
    add("event", "event", nil, nil, trigger[1], points, false)
  end
  return out
end

local function extraObjectives(lib, id)
  local out = {}
  for _, o in ipairs(lib.Quest.Get(id, "extraObjectives") or {}) do
    if o[1] then
      local points = {}
      addPoints(lib, points, o[1], CELL)
      out[#out + 1] = { kind = "extra", text = o[3], index = o[4], points = points }
    end
  end
  return out
end

-- The aggregated quest data (ns.GeneratedQuests, Generated/Plan.lua from tools/plan.mjs): per quest the winning value
-- of each field kind, laid over QuestieDB's. It names objectives as tools/consensus.mjs does: `npc` for a kill.
local KIND = { npc = "creature" }
local CONSENSUS_KIND = { creature = "npc", killcredit = "npc" }

local function keyOf(kind, id) return (CONSENSUS_KIND[kind] or kind) .. ":" .. tostring(id) end

local function copyPoints(list)
  local out = {}
  for i, p in ipairs(list or {}) do out[i] = { uiMapId = p.uiMapId, x = p.x, y = p.y } end
  return out
end

-- A start or end: its own spots, else where QuestieDB spawns its NPC or object (none for one QuestieDB lacks), or where
-- QuestieDB has its item come from; the NPC ids that stand there; and for an item, { id, name, from = { { kind, name } } }.
local function endpoint(lib, e)
  local points = copyPoints(e.points)
  if e.kind == "item" then
    local from, rewardOf = {}, nil
    for i, s in ipairs(e.from or {}) do from[i] = { kind = s.kind, name = s.name } end
    if #points == 0 and e.id then points, from, rewardOf = itemDrops(lib, e.id) end
    return points, {}, { id = e.id, name = e.name or lib.Item.Get(e.id, "name"), from = from, rewardOf = rewardOf }
  end
  if #points == 0 and e.id then addPoints(lib, points, (e.kind == "object" and lib.Object or lib.Npc).Get(e.id, "spawns")) end
  return points, (e.kind == "npc" and e.id) and { e.id } or {}
end

local function foreign(lib, e, own)
  if e.kind ~= "npc" or not e.id or #(own or {}) == 0 then return false end
  local friendly = lib.Npc.Get(e.id, "friendlyToFaction")
  if friendly ~= "A" and friendly ~= "H" then return false end
  local mine = FACTION_LETTER[api.PlayerFaction() or ""]
  return mine ~= nil and friendly ~= mine
end

-- Field kind -> how its value replaces QuestieDB's, in ORDER: the objective list first, so the item sources and spots
-- that follow land on the objectives the quest now has. An objective no source places keeps no spots: no pin. One with
-- no id (an event) is QuestieDB's when the override names it by QuestieDB's own text (tools/consensus.mjs copies it).
local APPLY = {
  objectives = function(q, list, lib)
    local known, byText = {}, {}
    for _, o in ipairs(q.objectives or {}) do
      if o.id then known[keyOf(o.kind, o.id)] = o
      elseif o.text then byText[o.kind .. ":" .. o.text] = o end
    end
    local out = {}
    for i, w in ipairs(list) do
      local o
      if w.id then
        o = known[keyOf(w.kind, w.id)]
        if o then o.name, o.count = w.name or o.name, w.count end
      else
        local key = w.kind .. ":" .. tostring(w.name)
        o, byText[key] = byText[key], nil
      end
      if not o then
        o = { kind = KIND[w.kind] or w.kind, id = w.id, name = w.id and w.name or nil, text = not w.id and w.name or nil,
          count = w.count, points = {}, elite = false }
        if o.kind == "creature" and w.id then
          o.points, o.elite = npcPoints(lib, { w.id })
          o.npcs = { w.id }
        end
      end
      out[i] = o
    end
    q.objectives = out
  end,
  itemSource = function(q, byItem, lib)
    for _, o in ipairs(q.objectives or {}) do
      local sources = o.kind == "item" and byItem[o.id]
      if sources then
        local npcIds, objects, mobs = {}, {}, {}
        for _, s in ipairs(sources) do
          if s.kind == "object" then
            local own = {}
            addPoints(lib, own, lib.Object.Get(s.id, "spawns"), CELL)
            objects[#objects + 1] = { id = s.id, name = s.name or lib.Object.Get(s.id, "name"), points = own }
          else
            npcIds[#npcIds + 1] = s.id
            mobs[#mobs + 1] = { name = s.name or lib.Npc.Get(s.id, "name"), points = (npcPoints(lib, { s.id })) }
          end
        end
        o.npcs, o.objects, o.mobs, o.vendors = npcIds, #objects > 0 and objects or nil, #mobs > 0 and mobs or nil, nil
      end
    end
  end,
  location = function(q, byKey)
    for _, o in ipairs(q.objectives or {}) do
      local points = o.id and byKey[keyOf(o.kind, o.id)]
      if points then o.points = copyPoints(points) end
    end
  end,
  start = function(q, e, lib)
    if foreign(lib, e, q.starts) then return end
    q.starts, q.starters, q.startItem = endpoint(lib, e)
    if q.startItem then q.startItems = { q.startItem.id } end
  end,
  ["end"] = function(q, e, lib)
    if foreign(lib, e, q.ends) then return end
    q.ends, q.finishers = endpoint(lib, e)
  end,
}
local ORDER = { "objectives", "itemSource", "location", "start", "end" }

local function everyPlaced(list)
  if not list or #list == 0 then return false end
  for _, o in ipairs(list) do
    if #(o.points or {}) == 0 then return false end
  end
  return true
end

local function applyOverrides(lib, q, kinds)
  local fields = ns.GeneratedQuests and ns.GeneratedQuests[q.id]
  if not fields then return q end
  local own = fields.objectives and everyPlaced(q.objectives) and q.objectives
  for _, kind in ipairs(kinds) do
    if fields[kind] ~= nil then APPLY[kind](q, fields[kind], lib) end
  end
  if own and q.objectives ~= own and not everyPlaced(q.objectives) then
    q.objectives = own
    for _, kind in ipairs({ "itemSource", "location" }) do
      if fields[kind] ~= nil then APPLY[kind](q, fields[kind], lib) end
    end
  end
  return q
end

local function toQuest(lib, id)
  local Q = lib.Quest
  local startedBy = Q.Get(id, "startedBy") or {}
  local starts, maps = {}, questMaps(lib, id, "startMaps")
  for _, npcId in ipairs(startedBy[1] or {}) do addPoints(lib, starts, lib.Npc.Get(npcId, "spawns"), nil, maps) end
  for _, objectId in ipairs(startedBy[2] or {}) do addPoints(lib, starts, lib.Object.Get(objectId, "spawns"), nil, maps) end
  local itemId, startItem = (startedBy[3] or {})[1], nil
  if #starts == 0 and itemId then
    local from, rewardOf
    starts, from, rewardOf = itemDrops(lib, itemId)
    startItem = { id = itemId, name = lib.Item.Get(itemId, "name"), from = from, rewardOf = rewardOf }
  end
  return applyOverrides(lib, {
    id = id,
    name = Q.Get(id, "name"),
    level = Q.Get(id, "questLevel"),
    requiredLevel = Q.Get(id, "requiredLevel"),
    races = Q.Get(id, "requiredRaces"),
    classes = Q.Get(id, "requiredClasses"),
    preQuestSingle = Q.Get(id, "preQuestSingle"),
    preQuestGroup = Q.Get(id, "preQuestGroup"),
    starts = starts,
    startItem = startItem,
  }, { "start" })
end

-- QuestieDB's quest ids, then those only the aggregated quest data has, in id order.
local function allQuestIds(lib)
  local ids, seen = {}, {}
  for _, id in ipairs(lib.Quest.GetAllIds()) do ids[#ids + 1], seen[id] = id, true end
  local extra = {}
  for id in pairs(ns.GeneratedQuests or {}) do
    if not seen[id] then extra[#extra + 1] = id end
  end
  table.sort(extra)
  for _, id in ipairs(extra) do ids[#ids + 1] = id end
  return ids
end

local function buildIndex(lib)
  local byMap = {}
  for _, id in ipairs(allQuestIds(lib)) do
    local q = toQuest(lib, id)
    local perMap = {}
    for _, point in ipairs(q.starts) do
      local list = perMap[point.uiMapId]
      if not list then
        list = {}
        perMap[point.uiMapId] = list
      end
      list[#list + 1] = point
    end
    for uiMapId, points in pairs(perMap) do
      local entry = {}
      for k, v in pairs(q) do entry[k] = v end
      entry.starts = points
      local mapList = byMap[uiMapId] or {}
      byMap[uiMapId] = mapList
      mapList[#mapList + 1] = entry
    end
  end
  return byMap
end

local QuestSource = {}
QuestSource.__index = QuestSource

function QuestSource:QuestsOn(uiMapId)
  local lib = self.lib()
  if not lib then return nil end
  if not self.byMap then self.byMap = buildIndex(lib) end
  return self.byMap[uiMapId]
end

--- One quest with `ends` (MapPoint[]): where its finishers (finishedBy = { npcIds, objectIds }) stand; `starters` and
--- `finishers`, the NPC ids that start and end it (startedBy[1], finishedBy[1]); `startItems`, the items that start it
--- (startedBy[3]); its
--- objectives with their spawns; and its type and flag fields (questFlags, specialFlags, zoneOrSort,
--- requiredSkill, exclusiveTo). Objectives, item sources, objective spots, start and end come from the aggregated
--- quest data where it has them (APPLY).
function QuestSource:Quest(id)
  local lib = self.lib()
  if not lib then return nil end
  local q = toQuest(lib, id)
  local finishedBy = lib.Quest.Get(id, "finishedBy") or {}
  q.ends = {}
  local startedBy = lib.Quest.Get(id, "startedBy") or {}
  q.starters, q.finishers, q.startItems = startedBy[1] or {}, finishedBy[1] or {}, startedBy[3] or {}
  local maps = questMaps(lib, id, "endMaps")
  for _, npcId in ipairs(finishedBy[1] or {}) do addPoints(lib, q.ends, lib.Npc.Get(npcId, "spawns"), nil, maps) end
  for _, objectId in ipairs(finishedBy[2] or {}) do addPoints(lib, q.ends, lib.Object.Get(objectId, "spawns"), nil, maps) end
  q.objectives = objectives(lib, id)
  q.extraObjectives = extraObjectives(lib, id)
  q.flags, q.special = lib.Quest.Get(id, "questFlags"), lib.Quest.Get(id, "specialFlags")
  q.sort, q.skill, q.exclusiveTo = lib.Quest.Get(id, "zoneOrSort"), lib.Quest.Get(id, "requiredSkill"), lib.Quest.Get(id, "exclusiveTo")
  return applyOverrides(lib, q, ORDER)
end

local function parentOf(Q, id)
  local parent = Q.Get(id, "parentQuest")
  if not parent or parent <= 0 then return nil end
  local classOnly = (Q.Get(parent, "requiredClasses") or 0) ~= 0 and (Q.Get(id, "requiredClasses") or 0) == 0
  return not classOnly and parent or nil
end

function QuestSource:Rules(id)
  local rules = self.rules
  if rules[id] then return rules[id] end
  local lib = self.lib()
  if not lib then return nil end
  local Q = lib.Quest
  local factions = {}
  for _, npcId in ipairs((Q.Get(id, "startedBy") or {})[1] or {}) do factions[#factions + 1] = lib.Npc.Get(npcId, "friendlyToFaction") or false end
  local r = {
    maxLevel = Q.Get(id, "requiredMaxLevel"), skill = Q.Get(id, "requiredSkill"), exclusiveTo = Q.Get(id, "exclusiveTo"),
    nextInChain = Q.Get(id, "nextQuestInChain"), parent = parentOf(Q, id), breadcrumbFor = Q.Get(id, "breadcrumbForQuestId"),
    breadcrumbs = Q.Get(id, "breadcrumbs"), flags = Q.Get(id, "questFlags"), special = Q.Get(id, "specialFlags"),
    children = Q.Get(id, "childQuests"), reputation = Q.Get(id, "reputationReward"), starterFactions = factions,
    spell = Q.Get(id, "requiredSpell"), disabledBy = Q.Get(id, "disabledByQuest"), untilDone = Q.Get(id, "availableUntilCompleted"),
  }
  rules[id] = r
  return r
end

function QuestSource:Prerequisites(id)
  local lib = self.lib()
  local Q = lib and lib.Quest
  local name = Q and Q.Get(id, "name")
  if name == nil then return nil end
  return { name = name, single = Q.Get(id, "preQuestSingle") or {}, group = Q.Get(id, "preQuestGroup") or {}, exclusive = Q.Get(id, "exclusiveTo") or {},
    parent = parentOf(Q, id) }
end

function QuestSource:Followers(id)
  local lib = self.lib()
  if not lib then return nil end
  local Q = lib.Quest
  local openedBy = self.openedBy
  if not openedBy then
    openedBy = {}
    self.openedBy = openedBy
    for _, other in ipairs(Q.GetAllIds()) do
      for _, field in ipairs({ "preQuestSingle", "preQuestGroup" }) do
        for _, before in ipairs(Q.Get(other, field) or {}) do
          local list = openedBy[before] or {}
          openedBy[before] = list
          list[#list + 1] = other
        end
      end
    end
  end
  local out, seen = {}, {}
  local function add(f)
    if f and f ~= 0 and not seen[f] then
      seen[f] = true
      out[#out + 1] = f
    end
  end
  add(Q.Get(id, "nextQuestInChain"))
  for _, f in ipairs(openedBy[id] or {}) do add(f) end
  table.sort(out)
  return out
end

function QuestSource:NpcQuests(npcId)
  local lib = self.lib()
  if not lib or lib.Npc.Get(npcId, "name") == nil then return nil end
  return { starts = lib.Npc.Get(npcId, "questStarts") or {}, ends = lib.Npc.Get(npcId, "questEnds") or {} }
end

function QuestSource:NpcsWithFlags(masks)
  local lib = self.lib()
  if not lib then return nil end
  local out = {}
  for key in pairs(masks) do out[key] = {} end
  for _, id in ipairs(lib.Npc.GetAllIds()) do
    local flags = lib.Npc.Get(id, "npcFlags")
    if flags and flags > 0 then
      for key, mask in pairs(masks) do
        local name = api.HasBit(flags, mask) and lib.Npc.Get(id, "name")
        if name and string.sub(name, 1, 5) ~= "[DND]" then
          local points = {}
          addPoints(lib, points, lib.Npc.Get(id, "spawns"), CELL)
          table.insert(out[key], { id = id, name = name, subName = lib.Npc.Get(id, "subName"), friendly = lib.Npc.Get(id, "friendlyToFaction"), points = points })
        end
      end
    end
  end
  return out
end

--- The objects whose name is one of `names` ({ [name] = true }), in one pass over every object:
--- { [name] = { { id, name, points (every spawn) } } } (a mailbox is the object named "Mailbox").
function QuestSource:ObjectsNamed(names)
  local lib = self.lib()
  if not lib then return nil end
  local out = {}
  for name in pairs(names) do out[name] = {} end
  for _, id in ipairs(lib.Object.GetAllIds()) do
    local name = lib.Object.Get(id, "name")
    if name and out[name] then
      -- Every spawn: one mailbox object stands in many towns.
      local points = {}
      addPoints(lib, points, lib.Object.Get(id, "spawns"))
      table.insert(out[name], { id = id, name = name, points = points })
    end
  end
  return out
end

--- One item's name, vendors and required level: { name, vendors = { npcId }, requiredLevel }.
function QuestSource:ItemVendors(itemId)
  local lib = self.lib()
  if not lib then return nil end
  return { name = lib.Item.Get(itemId, "name"), vendors = lib.Item.Get(itemId, "vendors") or {},
    requiredLevel = lib.Item.Get(itemId, "requiredLevel") }
end

function QuestSource:NpcFlags()
  local lib = self.lib()
  return lib and lib.Enum and lib.Enum.npcFlags
end

local function paths(lib, waypoints)
  local out = {}
  for areaId, list in pairs(waypoints or {}) do
    local uiMapId = lib.UiMap and lib.UiMap(areaId) or (ns.Zones and ns.Zones:UiMap(areaId))
    if uiMapId and uiMapId ~= 0 then
      for _, path in ipairs(list) do
        local points = {}
        for _, p in ipairs(path) do points[#points + 1] = { p[1] / 100, p[2] / 100 } end
        if #points > 1 then out[#out + 1] = { uiMapId = uiMapId, points = points } end
      end
    end
  end
  return #out > 0 and out or nil
end

function QuestSource:Npc(id)
  local lib = self.lib()
  if not lib then return nil end
  local N = lib.Npc
  local name = N.Get(id, "name")
  if name == nil then return nil end
  local points = {}
  addPoints(lib, points, N.Get(id, "spawns"), CELL)
  return {
    id = id, name = name, minLevel = N.Get(id, "minLevel"), maxLevel = N.Get(id, "maxLevel"), rank = N.Get(id, "rank"),
    friendly = N.Get(id, "friendlyToFaction"), points = points, paths = paths(lib, N.Get(id, "waypoints")),
  }
end

function QuestSource:NpcIds()
  local lib = self.lib()
  return lib and lib.Npc.GetAllIds() or nil
end

--- The items a quest hands the player or asks for: { { itemId, role } }, role "source" for the quest's sourceItemId and
--- requiredSourceItems (what the quest gives you to use or carry), "objective" for an item objective, "spell" for the
--- item a spell objective casts with (objectives[6] = { spellId, text, itemId }, src/meta/normalize.lua). Each once.
function QuestSource:QuestItems(id)
  local lib = self.lib()
  if not lib then return nil end
  local out, seen = {}, {}
  local function add(itemId, role)
    if type(itemId) == "number" and itemId > 0 and not seen[itemId] then
      seen[itemId] = true
      out[#out + 1] = { itemId = itemId, role = role }
    end
  end
  add(lib.Quest.Get(id, "sourceItemId"), "source")
  for _, itemId in ipairs(lib.Quest.Get(id, "requiredSourceItems") or {}) do add(itemId, "source") end
  local raw = lib.Quest.Get(id, "objectives") or {}
  for _, o in ipairs(raw[3] or {}) do add(o[1], "objective") end
  for _, o in ipairs(raw[6] or {}) do add(o[3], "spell") end
  return out
end

--- The quest an item starts (QuestieDB item startQuest), or nil.
function QuestSource:ItemStartsQuest(itemId)
  local lib = self.lib()
  local questId = lib and lib.Item.Get(itemId, "startQuest")
  return type(questId) == "number" and questId > 0 and questId or nil
end

--- A quest's name, or nil.
function QuestSource:QuestName(id)
  local lib = self.lib()
  return lib and lib.Quest.Get(id, "name") or nil
end

local QuestPort = {}

function QuestPort.New(lib)
  return setmetatable({ lib = lib, rules = {} }, QuestSource)
end

ns.QuestPort = QuestPort
ns.Boot:Step("Sources\\Quests\\Port.lua")
