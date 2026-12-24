local _, ns = ...

function ns.QuestieDBEntity(rows)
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
