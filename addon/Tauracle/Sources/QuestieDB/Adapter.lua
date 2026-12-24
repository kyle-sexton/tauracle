local _, ns = ...

local api = ns.ClientApi

local function db() return api.Global("TauracleQuestieDB") end

local QuestSource = ns.QuestPort.New(db)

function QuestSource:Xp(id)
  local lib = self.lib()
  local support = lib and lib.Support and lib.Support.Get and lib.Support.Get("QuestXP")
  local row = support and support.db and support.db[id]
  if row then return { level = row[1], xp = row[2] } end
  return nil
end

local drops

local function dropTables(lib)
  if drops then return drops end
  drops = {}
  local support = lib.Support and lib.Support.Get and lib.Support.Get("QuestieClassicItemDrops")
  for _, field in ipairs({ "wowheadData", "cmangosData" }) do
    local chunk = support and type(support[field]) == "string" and (loadstring or load)(support[field])
    local ok, data = false, nil
    if chunk then
      ok, data = pcall(chunk)
    end
    if ok and type(data) == "table" then drops[#drops + 1] = data end
  end
  return drops
end

function QuestSource:DropRate(itemId, npcId)
  local lib = self.lib()
  if not lib then return nil end
  for _, data in ipairs(dropTables(lib)) do
    local rate = data[itemId] and data[itemId][npcId]
    if rate then return rate end
  end
  return nil
end

ns.SourceAdapters = ns.SourceAdapters or {}
ns.SourceAdapters.QuestieDB = {
  id = "QuestieDB",
  trust = "verified",
  provides = { QuestSource = QuestSource },
  probe = function()
    local lib = db()
    if not lib or not lib.Quest then return false, "LibQuestieDB not loaded" end
    local name = lib.Quest.Get(2, "name")
    if type(name) ~= "string" or name == "" then return false, "quest:2 has no name" end
    return true, "quest:2 name=" .. name
  end,
}
ns.Boot:Step("Sources\\QuestieDB\\Adapter.lua")
