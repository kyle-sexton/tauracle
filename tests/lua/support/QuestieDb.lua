local _, ns = ...

local function entity(rows)
  return {
    Get = function(id, key) return rows[id] and rows[id][key] end,
    GetAllIds = function()
      local ids = {}
      for id in pairs(rows) do
        ids[#ids + 1] = id
      end
      table.sort(ids)
      return ids
    end,
  }
end

function ns.TestQuestieDb(quests, npcs, objects, items)
  return { Quest = entity(quests), Npc = entity(npcs), Object = entity(objects), Item = entity(items) }
end
