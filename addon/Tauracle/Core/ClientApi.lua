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

--- Whether a quest in the log has every objective done (ready to turn in).
function ClientApi.IsQuestComplete(questId)
  if C_QuestLog.IsComplete then return plain(C_QuestLog.IsComplete(questId)) == true end
  if IsQuestComplete then return plain(IsQuestComplete(questId)) == true end
  return false
end

--- Whether objective `index` of a quest in the log is finished.
function ClientApi.QuestObjectiveDone(questId, index)
  local objectives = C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(questId)
  local objective = objectives and objectives[index]
  return objective ~= nil and plain(objective.finished) == true
end

--- The ids of the quests in the player's log, headers left out.
function ClientApi.QuestLogIds()
  local ids = {}
  local count = C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetNumQuestLogEntries() or GetNumQuestLogEntries()
  for i = 1, plain(count) or 0 do
    local questId, isHeader
    if C_QuestLog.GetInfo then
      local info = C_QuestLog.GetInfo(i)
      questId, isHeader = info and info.questID, info and info.isHeader
    else
      local _, _, _, header, _, _, _, id = GetQuestLogTitle(i)
      questId, isHeader = id, header
    end
    questId = plain(questId)
    if questId and questId ~= 0 and not isHeader then ids[#ids + 1] = questId end
  end
  return ids
end

--- The race the game names in filters ("Tauren", "Scourge", "NightElf"), not the localized name.
function ClientApi.PlayerRaceFile()
  local _, raceFile = UnitRace("player")
  return plain(raceFile)
end

function ClientApi.PlayerGender()
  local sex = plain(UnitSex("player"))
  return (sex == 2 and "MALE") or (sex == 3 and "FEMALE") or nil
end

function ClientApi.Locale() return GetLocale() end

--- Experience into the current level, and the experience the level needs.
function ClientApi.PlayerXP() return plain(UnitXP("player")) or 0, plain(UnitXPMax("player")) or 1 end

--- uiMapId, x, y (0..1) of the player on their current map, or nil (instances hide the position).
function ClientApi.PlayerMapPosition()
  local uiMapId = ClientApi.PlayerMapId()
  local position = uiMapId and C_Map.GetPlayerMapPosition(uiMapId, "player")
  if not position then return nil end
  local x, y = position:GetXY()
  return uiMapId, plain(x), plain(y)
end

function ClientApi.MapName(uiMapId)
  local info = uiMapId and C_Map.GetMapInfo(uiMapId)
  return info and plain(info.name)
end

--- The uiMapId of the continent a map lies on (Enum.UIMapType.Continent = 2), or nil.
function ClientApi.MapContinent(uiMapId)
  local info = uiMapId and C_Map.GetMapInfo(uiMapId)
  for _ = 1, 8 do
    if not info then return nil end
    local mapType, parent = plain(info.mapType), plain(info.parentMapID)
    if mapType == 2 then return plain(info.mapID) end
    if not parent or parent == 0 or mapType == nil or mapType < 2 then return nil end
    info = C_Map.GetMapInfo(parent)
  end
  return nil
end

--- A world point (x, y as RestedXP and HereBeDragons write them, on world `instance`) as 0..1 on uiMapId.
--- Through the vendored HereBeDragons when it loaded; else C_Map.GetMapPosFromWorldPos, whose vector is
--- (y, x) in that convention. nil when the point is not on the map.
function ClientApi.MapPosFromWorld(instance, x, y, uiMapId)
  local hbd = ClientApi.Library("HereBeDragonsTauracle-2.0")
  if hbd then return hbd:GetZoneCoordinatesFromWorld(x, y, uiMapId) end
  if not (C_Map.GetMapPosFromWorldPos and CreateVector2D) then return nil end
  local _, position = C_Map.GetMapPosFromWorldPos(instance, CreateVector2D(y, x), uiMapId)
  if not position then return nil end
  local mx, my = position:GetXY()
  return plain(mx), plain(my)
end

--- The direction to a point (0..1 on uiMapId) turned by the player's facing, in radians for
--- Texture:SetRotation, and the distance in yards, as RestedXP's arrow (RXPGuides map.lua:123-139). nil without
--- a facing (instances) or when the point is on another world.
function ClientApi.WorldVector(uiMapId, x, y)
  local hbd = ClientApi.Library("HereBeDragonsTauracle-2.0")
  if not hbd then return nil end
  local wx, wy, instance = hbd:GetWorldCoordinatesFromZone(x, y, uiMapId)
  local px, py, playerInstance = hbd:GetPlayerWorldPosition()
  if not (wx and px) or instance ~= playerInstance then return nil end
  local angle, yards = hbd:GetWorldVector(instance, px, py, wx, wy)
  local facing = plain(GetPlayerFacing())
  if not (angle and yards and facing) then return nil end
  return angle - facing, yards
end

-- Quest automation (Features/Automation): the only acting calls Tauracle makes, listed under "automation" in
-- tools/acting-apis.json; npm test allows them in this file only.
function ClientApi.ModifierHeld() return IsControlKeyDown() == true end
function ClientApi.AcceptQuest() AcceptQuest() end
function ClientApi.QuestCompletable() return IsQuestCompletable() == true end
function ClientApi.CompleteQuest() CompleteQuest() end
function ClientApi.QuestChoices() return plain(GetNumQuestChoices()) or 0 end
function ClientApi.TakeReward(choice) GetQuestReward(choice) end

--- The quests in an open gossip: active { id, complete } and available { id }.
function ClientApi.GossipQuests()
  local active, available = {}, {}
  for _, q in ipairs(C_GossipInfo.GetActiveQuests() or {}) do
    active[#active + 1] = { id = plain(q.questID), complete = plain(q.isComplete) == true }
  end
  for _, q in ipairs(C_GossipInfo.GetAvailableQuests() or {}) do available[#available + 1] = { id = plain(q.questID) } end
  return active, available
end
function ClientApi.SelectGossipActiveQuest(id) C_GossipInfo.SelectActiveQuest(id) end
function ClientApi.SelectGossipAvailableQuest(id) C_GossipInfo.SelectAvailableQuest(id) end

--- The quests in an open quest greeting (older NPCs): active { index, complete } and available { index }.
function ClientApi.GreetingQuests()
  local active, available = {}, {}
  for i = 1, plain(GetNumActiveQuests()) or 0 do
    local _, complete = GetActiveTitle(i)
    active[#active + 1] = { index = i, complete = plain(complete) == true }
  end
  for i = 1, plain(GetNumAvailableQuests()) or 0 do available[#available + 1] = { index = i } end
  return active, available
end
function ClientApi.SelectActiveQuest(index) SelectActiveQuest(index) end
function ClientApi.SelectAvailableQuest(index) SelectAvailableQuest(index) end

--- Runs fn once after `seconds`.
function ClientApi.After(seconds, fn) C_Timer.After(seconds, fn) end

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

-- Forever keeps the class's three trees as trait groups of the active config's one trait tree, as installed
-- EllesmereUI_SharedHelpers.lua (ForeverTalentTrees) reads them. Returns the config and tree ids, or nil.
local function traitTree()
  if not (C_ClassTalents and C_Traits) then return nil end
  local configId = plain(C_ClassTalents.GetActiveConfigID())
  local config = configId and C_Traits.GetConfigInfo(configId)
  local treeId = config and config.treeIDs and plain(config.treeIDs[1])
  if treeId then return configId, treeId end
end

local function traitName(configId, info)
  local entryId = info.activeEntry and info.activeEntry.entryID or info.entryIDs[1]
  local entry = entryId and C_Traits.GetEntryInfo(configId, entryId)
  local def = entry and entry.definitionID and C_Traits.GetDefinitionInfo(entry.definitionID)
  local spell = def and def.spellID and C_Spell.GetSpellInfo(def.spellID)
  return plain(def and def.overrideName) or plain(spell and spell.name)
end

--- { [talentName] = rank } over every talent tab.
function ClientApi.TalentRanks()
  local ranks = {}
  local configId, treeId = traitTree()
  if configId then
    for _, node in ipairs(C_Traits.GetTreeNodes(treeId) or {}) do
      local info = C_Traits.GetNodeInfo(configId, node)
      if info and info.isVisible and info.entryIDs and info.entryIDs[1] then
        local name = traitName(configId, info)
        if name then ranks[name] = plain(info.currentRank) or 0 end
      end
    end
    return ranks
  end
  if not GetNumTalentTabs then return ranks end
  -- Classic: GetTalentInfo returns name, icon, tier, column, rank.
  for tab = 1, GetNumTalentTabs() do
    for index = 1, GetNumTalents(tab) do
      local name, _, _, _, rank = GetTalentInfo(tab, index)
      if name then ranks[name] = plain(rank) or 0 end
    end
  end
  return ranks
end

--- { name, points, raw } per talent tab. Two return shapes exist: (id, name, description, icon, pointsSpent)
--- as installed Details core/gears.lua reads it, and (name, icon, pointsSpent, ...) where the third return
--- is a number, as installed RXPGuides ItemUpgrades.lua tells them apart. `raw` keeps the first five returns.
local function talentTabs()
  local tabs = {}
  local configId, treeId = traitTree()
  if configId then
    local groups = C_Traits.GetGroupDisplayInfoByTreeID(treeId) or {}
    table.sort(groups, function(a, b) return a.orderIndex < b.orderIndex end)
    for i, g in ipairs(groups) do
      local currency = (C_Traits.GetGroupCurrencyInfo(configId, { g.groupID }) or {})[1]
      local info = currency and currency.currencyInfos and currency.currencyInfos[1]
      local points = plain(info and info.spent) or 0
      tabs[i] = { name = plain(g.displayName), points = points, raw = "traits|" .. tostring(g.groupID) .. "|" .. tostring(points) }
    end
    return tabs
  end
  if not GetNumTalentTabs then return tabs end
  for tab = 1, plain(GetNumTalentTabs()) or 0 do
    local a, b, c, d, e = GetTalentTabInfo(tab)
    a, b, c, d, e = plain(a), plain(b), plain(c), plain(d), plain(e)
    local raw = table.concat({ tostring(a), tostring(b), type(c) == "number" and tostring(c) or type(c), tostring(d), tostring(e) }, "|")
    if type(c) == "number" then
      tabs[tab] = { name = a, points = c, raw = raw }
    else
      tabs[tab] = { name = b, points = tonumber(e) or 0, raw = raw }
    end
  end
  return tabs
end
ClientApi.TalentTabs = talentTabs

--- The class name in the game's language ("Druid").
function ClientApi.PlayerClassName() return plain((UnitClass("player"))) end

--- A dropdown with one radio entry per { label, value }, the template installed Baganator and Auctionator use
--- (WowStyle1DropdownTemplate, MenuUtil.CreateRadioMenu as Baganator's CustomiseDialog/Components.lua does).
function ClientApi.RadioDropdown(parent, entries, isSelected, onSelect)
  local dropdown = CreateFrame("DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
  local args = {}
  for i, entry in ipairs(entries) do args[i] = { entry.label, entry.value } end
  MenuUtil.CreateRadioMenu(dropdown, isSelected, onSelect, unpack(args))
  return dropdown
end

local optionsCategoryId

--- Lists a canvas frame under the game's AddOns settings (Settings.RegisterCanvasLayoutCategory and
--- RegisterAddOnCategory, as installed Baganator and Auctionator do). False when the game has no such API.
function ClientApi.RegisterOptionsPanel(frame, name)
  if not (Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory) then return false end
  local category = Settings.RegisterCanvasLayoutCategory(frame, name)
  category.ID = name
  Settings.RegisterAddOnCategory(category)
  optionsCategoryId = category:GetID()
  return true
end

function ClientApi.OpenOptions()
  if optionsCategoryId and Settings.OpenToCategory then Settings.OpenToCategory(optionsCategoryId) end
end

function ClientApi.CloseOptions()
  if SettingsPanel and SettingsPanel:IsShown() then SettingsPanel:Hide() end
end

--- Unspent talent points: Forever's trait tree currency; else the classic calls; else one point a level
--- from 10 (level - 9) minus the points in the tabs.
function ClientApi.UnspentTalentPoints()
  local configId, treeId = traitTree()
  if configId then
    local currency = (C_Traits.GetTreeCurrencyInfo(configId, treeId, false) or {})[1]
    return plain(currency and currency.quantity) or 0
  end
  if GetUnspentTalentPoints then return plain(GetUnspentTalentPoints()) end
  if UnitCharacterPoints then return plain(UnitCharacterPoints("player")) end
  local unspent = math.max(0, (plain(UnitLevel("player")) or 0) - 9)
  for _, tab in ipairs(talentTabs()) do unspent = unspent - tab.points end
  return math.max(0, unspent)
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

--- Sets a CVar out of combat; false in combat.
function ClientApi.SetCVar(name, value)
  if ClientApi.InCombat() then return false end
  C_CVar.SetCVar(name, value)
  return true
end

-- Combat setup (AC23): macros, bar slots and bindings change only out of combat, after the player's confirm
-- (Features/CombatSetup). Each write below refuses in combat itself, besides being queued by its caller.

--- Every macro { name, body }, account-wide then this character's, and the character's free macro slots.
--- Character macros follow the account ones (MAX_ACCOUNT_MACROS, 120).
function ClientApi.Macros()
  local numAccount, numCharacter = GetNumMacros()
  numAccount, numCharacter = plain(numAccount) or 0, plain(numCharacter) or 0
  local list = {}
  local function add(index)
    local name, _, body = GetMacroInfo(index)
    if plain(name) then list[#list + 1] = { name = plain(name), body = plain(body) } end
  end
  for index = 1, numAccount do add(index) end
  local first = MAX_ACCOUNT_MACROS or 120
  for index = first + 1, first + numCharacter do add(index) end
  return { list = list, free = (MAX_CHARACTER_MACROS or 18) - numCharacter }
end

--- Creates a per-character macro whose icon follows its #showtooltip spell; false in combat or when it fails.
function ClientApi.CreateMacro(name, body)
  if ClientApi.InCombat() then return false end
  local ok, index = pcall(CreateMacro, name, "INV_MISC_QUESTIONMARK", body, true)
  return ok and index ~= nil
end

--- Replaces the body of the macro called `name`; false in combat or when there is none.
function ClientApi.EditMacro(name, body)
  if ClientApi.InCombat() then return false end
  local index = plain(GetMacroIndexByName(name))
  if not index or index == 0 then return false end
  EditMacro(index, nil, nil, body)
  return true
end

function ClientApi.HasAction(slot)
  local has = plain(HasAction(slot))
  return has ~= nil and has ~= false
end

--- { [macroName] = slot } for each macro on an action slot (1-120). The name comes from GetActionText, as
--- installed EllesmereUIActionBars reads it: for a macro showing a spell, GetActionInfo's id is the spell's.
function ClientApi.PlacedMacros()
  local placed = {}
  for slot = 1, 120 do
    if plain((GetActionInfo(slot))) == "macro" then
      local name = plain(GetActionText(slot))
      if name then placed[name] = slot end
    end
  end
  return placed
end

--- Puts the macro on an empty action slot. False in combat, on a slot holding something, or while the cursor
--- holds something of the player's.
function ClientApi.PlaceMacro(name, slot)
  if ClientApi.InCombat() or ClientApi.HasAction(slot) or GetCursorInfo() then return false end
  PickupMacro(name)
  PlaceAction(slot)
  ClearCursor()
  return ClientApi.HasAction(slot)
end

--- The binding command on a key ("" when none), e.g. "MACRO TAUR_Builder" or "INTERACTTARGET".
function ClientApi.BindingAction(key) return plain(GetBindingAction(key)) or "" end

--- Binds a key to a command ("MACRO <name>" binds a macro); true when the game took it. False in combat.
function ClientApi.SetBinding(key, command)
  if ClientApi.InCombat() then return false end
  local macro = string.match(command, "^MACRO (.+)$")
  local ok
  if macro and SetBindingMacro then ok = SetBindingMacro(key, macro) else ok = SetBinding(key, command) end
  return (ok ~= nil and ok ~= false) or ClientApi.BindingAction(key) == command
end

--- True when the key bindings in use are the account-wide set (ACCOUNT_BINDINGS = 1).
function ClientApi.AccountBindings() return GetCurrentBindingSet() == 1 end

--- Saves the bindings to the set in use (account or character); false in combat.
function ClientApi.SaveBindings()
  if ClientApi.InCombat() then return false end
  SaveBindings(GetCurrentBindingSet())
  return true
end

--- The stance-bar index of the form a spell id gives (Cat Form 768), or nil when the character lacks it.
function ClientApi.FormIndex(spellId)
  for index = 1, plain(GetNumShapeshiftForms()) or 0 do
    local _, _, _, formSpell = GetShapeshiftFormInfo(index)
    if plain(formSpell) == spellId then return index end
  end
  return nil
end

--- The player's combo points on the target (GetComboPoints; never energy), or nil when the game hides the count.
function ClientApi.ComboPoints() return plain(GetComboPoints("player", "target")) end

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
