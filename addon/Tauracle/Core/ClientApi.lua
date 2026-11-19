-- The only file that calls game APIs. Everything else asks this table, so tests swap in a stub.
-- A value the game marks secret (Midnight-era restriction) comes back as nil.
local _, ns = ...

local function plain(value)
  if issecretvalue and issecretvalue(value) then return nil end
  return value
end

local ClientApi = {}

function ClientApi.Now() return time() end
function ClientApi.InCombat() return plain(InCombatLockdown()) == true end
function ClientApi.PlayerMapId() return plain(C_Map.GetBestMapForUnit("player")) end
function ClientApi.PlayerLevel() return plain(UnitLevel("player")) end
function ClientApi.PlayerName() return plain(UnitName("player")) end

function ClientApi.PlayerClass()
  local _, classFile = UnitClass("player")
  return plain(classFile)
end

function ClientApi.PlayerFaction() return plain(UnitFactionGroup("player")) end

function ClientApi.PlayerRaceId()
  local _, _, raceId = UnitRace("player")
  return plain(raceId)
end

function ClientApi.PlayerClassId()
  local _, _, classId = UnitClass("player")
  return plain(classId)
end

function ClientApi.IsQuestCompleted(questId)
  return plain(C_QuestLog.IsQuestFlaggedCompleted(questId)) == true
end

function ClientApi.IsQuestInLog(questId)
  return plain(C_QuestLog.GetLogIndexForQuestID(questId)) ~= nil
end

--- { itemId, equipLoc, classId, subclassId } for an item link, or nil.
function ClientApi.ItemInfo(link)
  local itemId, _, _, equipLoc, _, classId, subclassId = C_Item.GetItemInfoInstant(link)
  if not itemId then return nil end
  return { itemId = itemId, equipLoc = equipLoc, classId = classId, subclassId = subclassId }
end

--- The item's stats, without any the game marks secret.
function ClientApi.ItemStats(link)
  local stats = {}
  for key, value in pairs(C_Item.GetItemStats(link) or {}) do
    if plain(key) ~= nil and plain(value) ~= nil then stats[key] = value end
  end
  return stats
end
function ClientApi.EquippedLink(slot) return GetInventoryItemLink("player", slot) end
function ClientApi.ItemName(link) return (C_Item.GetItemInfo(link)) end

function ClientApi.QuestChoiceLinks()
  local links = {}
  for i = 1, GetNumQuestChoices() do links[i] = GetQuestItemLink("choice", i) end
  return links
end

function ClientApi.QuestId() return GetQuestID() end

function ClientApi.RewardButton(index)
  local frame = QuestInfoRewardsFrame
  return frame and frame.RewardButtons and frame.RewardButtons[index] or _G["QuestInfoRewardsFrameQuestInfoItem" .. index]
end

--- Calls handler(tooltip, itemLink) after the game fills any item tooltip.
function ClientApi.OnItemTooltip(handler)
  local safe = ClientApi.Protect("item tooltip", handler)
  TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip)
    local ok, _, link = pcall(tooltip.GetItem, tooltip)
    link = ok and plain(link) or nil
    if link then safe(tooltip, link) end
  end)
end

function ClientApi.BagLinks()
  local links = {}
  for bag = 0, 4 do
    for slot = 1, C_Container.GetContainerNumSlots(bag) do
      local link = C_Container.GetContainerItemLink(bag, slot)
      if link then links[#links + 1] = link end
    end
  end
  return links
end

function ClientApi.KnownSpell(spellId)
  return plain(C_SpellBook.IsSpellKnown(spellId, Enum.SpellBookSpellBank.Player)) == true
end

-- Skill line ids, read by id so the game's language does not matter (as GatherLite's compat.lua does).
local SKILL_LINE = { herbalism = 182, mining = 186 }

--- The character's skill in a gathering profession (rank plus bonuses), or 0 when it is not trained.
function ClientApi.GatheringSkill(skill)
  local info = SKILL_LINE[skill] and C_SkillInfo.GetSkillLineInfoByID(SKILL_LINE[skill])
  if not info then return 0 end
  return (plain(info.rank) or 0) + (plain(info.modifier) or 0)
end

function ClientApi.SpellName(spellId)
  local info = C_Spell.GetSpellInfo(spellId)
  return info and plain(info.name)
end

--- { [talentName] = rank } over every talent tab (Forever returns name, icon, tier, column, rank).
function ClientApi.TalentRanks()
  local ranks = {}
  for tab = 1, GetNumTalentTabs() do
    for index = 1, GetNumTalents(tab) do
      local name, _, _, _, rank = GetTalentInfo(tab, index)
      if name then ranks[name] = plain(rank) or 0 end
    end
  end
  return ranks
end

function ClientApi.UnspentTalentPoints()
  if GetUnspentTalentPoints then return plain(GetUnspentTalentPoints()) end
  return plain(UnitCharacterPoints("player"))
end

--- Calls handler(frame) each time the named frame shows; waits for the frame if its addon loads later.
function ClientApi.OnFrameShow(frameName, handler)
  local function hook()
    local frame = _G[frameName]
    if not frame then return false end
    frame:HookScript("OnShow", handler)
    return true
  end
  if hook() then return end
  local watcher = CreateFrame("Frame")
  watcher:RegisterEvent("ADDON_LOADED")
  watcher:SetScript("OnEvent", function(self) if hook() then self:UnregisterAllEvents() end end)
end

-- Tauracle's own failures are caught here so none reaches the game's error handler (which, replaced or
-- reached in combat, can taint Blizzard code). ClientApi.OnError(where, message) hears the first per place.
local errorCount, reportedAt = 0, {}

--- fn wrapped so a failure returns nil, is counted, and is reported once for `where`.
function ClientApi.Protect(where, fn)
  local function finish(ok, ...)
    if ok then return ... end
    errorCount = errorCount + 1
    if not reportedAt[where] and ClientApi.OnError then
      reportedAt[where] = true
      ClientApi.OnError(where, tostring((...)))
    end
    return nil
  end
  return function(...) return finish(pcall(fn, ...)) end
end

function ClientApi.ErrorCount() return errorCount end

function ClientApi.GetCVar(name) return C_CVar.GetCVar(name) end
function ClientApi.SetCVar(name, value) C_CVar.SetCVar(name, value) end

function ClientApi.HasBit(mask, bitValue) return bit.band(mask, bitValue) ~= 0 end

--- Whether this client has the event; registering one it does not have raises an error.
function ClientApi.IsEventKnown(event)
  if C_EventUtils and C_EventUtils.IsEventValid then return C_EventUtils.IsEventValid(event) == true end
  return true
end

function ClientApi.CreateFrame(...) return CreateFrame(...) end
function ClientApi.Print(text) DEFAULT_CHAT_FRAME:AddMessage(text) end
function ClientApi.Library(name) return LibStub and LibStub(name, true) end
function ClientApi.Global(name) return _G[name] end

function ClientApi.RegisterSlash(key, command, handler)
  _G["SLASH_" .. key .. "1"] = command
  SlashCmdList[key] = handler
end

ns.ClientApi = ClientApi
ns.Boot:Step("Core\\ClientApi.lua")
