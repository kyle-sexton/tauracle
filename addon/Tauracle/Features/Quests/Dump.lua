-- /taur dump quests all: every quest QuestieDB starts on a map (with turn-ins, objectives and flags) and every
-- NPC not friendly to both factions, into the account-wide TauracleDump save, never the Journal. One batch
-- of work per frame, so the client never stalls. tools/snapshot.mjs --all turns it into data/quests/*.json
-- (for tools/route.mjs --aggregate) and acknowledges it; the next login clears an acknowledged dump.
-- TauracleDump = { schema, state ("running" | "done"), quests = { [id] = QuestInfo }, npcs = { [id] = NpcRow },
--   maps = { [uiMapId] = { quests = ids, npcs = ids } }, rows, points, bytes, errors }
local addonName, ns = ...

local api = ns.ClientApi

local NPC_BATCH = 200

local function ask(method, ...)
  local answer = ns.Sources and ns.Sources:Ask("QuestSource", method, ...)
  return answer and answer.value
end

local function mapIds()
  local seen, out = {}, {}
  for _, uiMapId in pairs(ns.AreaToUiMap or {}) do
    if uiMapId ~= 0 and not seen[uiMapId] then
      seen[uiMapId] = true
      out[#out + 1] = uiMapId
    end
  end
  table.sort(out)
  return out
end

local function mapEntry(dump, uiMapId)
  local entry = dump.maps[uiMapId]
  if not entry then
    entry = { quests = {}, npcs = {} }
    dump.maps[uiMapId] = entry
  end
  return entry
end

local function npcBatch(dump, ids, first)
  for i = first, math.min(first + NPC_BATCH - 1, #ids) do
    local row = ask("Npc", ids[i])
    if row and row.friendly ~= "AH" and #row.points > 0 then
      dump.npcs[row.id] = row
      local seen = {}
      for _, p in ipairs(row.points) do
        if not seen[p.uiMapId] then
          seen[p.uiMapId] = true
          local list = mapEntry(dump, p.uiMapId).npcs
          list[#list + 1] = row.id
        end
      end
    end
  end
end

local function mapQuests(dump, uiMapId)
  local list = ask("QuestsOn", uiMapId)
  if not list then return end
  local ids = mapEntry(dump, uiMapId).quests
  for _, q in ipairs(list) do
    if not dump.quests[q.id] then dump.quests[q.id] = ask("Quest", q.id) end
    ids[#ids + 1] = q.id
  end
end

local function count(t)
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  return n
end

local function pointCount(row)
  local n = #(row.starts or {}) + #(row.ends or {}) + #(row.points or {})
  for _, o in ipairs(row.objectives or {}) do n = n + #o.points end
  return n
end

local function finish(dump, errorsBefore)
  local quests, npcs, points = count(dump.quests), count(dump.npcs), 0
  for _, row in pairs(dump.quests) do points = points + pointCount(row) end
  for _, row in pairs(dump.npcs) do points = points + pointCount(row) end
  dump.state, dump.finished, dump.rows, dump.points = "done", api.Now(), quests + npcs, points
  -- About 150 bytes a row and 40 a point as the game writes the save file.
  dump.bytes = (quests + npcs) * 150 + points * 40
  dump.errors = api.ErrorCount() - errorsBefore
  ns.QuestDump.running = false
  ns.Notices:Say(string.format("Tauracle: dump done: %d quests, %d NPCs on %d maps, %d points, about %.1f MB, %d errors. "
    .. "/reload to write it, then close the game and run node tools/snapshot.mjs --all.", quests, npcs, count(dump.maps), points,
    dump.bytes / 1048576, dump.errors))
end

local Dump = {}

function Dump:Start()
  if self.running then return ns.Notices:Say("Tauracle: a quest dump is already running.") end
  local npcIds = ask("NpcIds")
  if not npcIds then return ns.Notices:Say("Tauracle: QuestieDB is not loaded, so there is nothing to dump.") end
  local maps, tasks = mapIds(), {}
  for first = 1, #npcIds, NPC_BATCH do tasks[#tasks + 1] = function(dump) npcBatch(dump, npcIds, first) end end
  for _, uiMapId in ipairs(maps) do tasks[#tasks + 1] = function(dump) mapQuests(dump, uiMapId) end end
  local dump = { schema = 1, state = "running", started = api.Now(), quests = {}, npcs = {}, maps = {} }
  TauracleDump = dump
  self.running = true
  local errorsBefore, i = api.ErrorCount(), 0
  local run = api.Protect("quest-dump", function(task) task(dump) end)
  local function tick()
    i = i + 1
    if not tasks[i] then return finish(dump, errorsBefore) end
    run(tasks[i])
    api.After(0, tick)
  end
  ns.Notices:Say(string.format("Tauracle: dumping %d NPCs and %d maps, one batch per frame (%d frames).", #npcIds, #maps, #tasks))
  api.After(0, tick)
end

ns.Events:On("ADDON_LOADED", function(name)
  if name == addonName and type(TauracleDump) == "table" and TauracleDump.ack then TauracleDump = nil end
end)

ns.QuestDump = Dump
ns.Boot:Step("Features\\Quests\\Dump.lua")
