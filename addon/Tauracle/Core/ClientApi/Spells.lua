local _, ns = ...
local ClientApi = ns.ClientApi
local plain = ClientApi.plain

function ClientApi.KnownSpell(spellId)
  return plain(C_SpellBook.IsSpellKnown(spellId, Enum.SpellBookSpellBank.Player)) == true
end

function ClientApi.SpellInBook(spellId)
  return plain(C_SpellBook.IsSpellInSpellBook(spellId, Enum.SpellBookSpellBank.Player, false)) == true
end

function ClientApi.PetSpellInBook(spellId)
  return plain(C_SpellBook.IsSpellInSpellBook(spellId, Enum.SpellBookSpellBank.Pet, false)) == true
end

local SKILL_LINE = { herbalism = 182, mining = 186, fishing = 356 }

function ClientApi.GatheringSkill(skill)
  local info = SKILL_LINE[skill] and C_SkillInfo.GetSkillLineInfoByID(SKILL_LINE[skill])
  if not info then return 0 end
  return (plain(info.rank) or 0) + (plain(info.modifier) or 0)
end

function ClientApi.SkillRank(skillLineId)
  local info = C_SkillInfo.GetSkillLineInfoByID(skillLineId)
  local rank = info and plain(info.rank)
  if rank and rank > 0 then return rank end
end

function ClientApi.SpellName(spellId)
  local info = C_Spell.GetSpellInfo(spellId)
  return info and plain(info.name)
end

--- The spell's icon (a file id), or nil.
function ClientApi.SpellIcon(spellId)
  return C_Spell.GetSpellTexture and plain(C_Spell.GetSpellTexture(spellId)) or nil
end

--- The spell's subtext, as the spellbook shows it ("Rank 2", "Shapeshift"), or nil when it has none.
function ClientApi.SpellSubtext(spellId)
  local text = C_Spell.GetSpellSubtext and plain(C_Spell.GetSpellSubtext(spellId))
  if text and text ~= "" then return text end
end

--- Shows the game's tooltip for a spell beside `owner`, then each of `lines` (gray) under it. Read only.
function ClientApi.ShowSpellTooltip(owner, spellId, lines)
  if not GameTooltip or (GameTooltip.IsForbidden and GameTooltip:IsForbidden()) then return end
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  GameTooltip:SetSpellByID(spellId)
  for _, line in ipairs(lines or {}) do GameTooltip:AddLine(line, 0.8, 0.8, 0.8, true) end
  GameTooltip:Show()
end

function ClientApi.ShowTextTooltip(owner, lines)
  if not GameTooltip or (GameTooltip.IsForbidden and GameTooltip:IsForbidden()) or not (lines and lines[1]) then return end
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  GameTooltip:SetText(lines[1], 1, 1, 1, 1, true)
  for i = 2, #lines do GameTooltip:AddLine(lines[i], 0.8, 0.8, 0.8, true) end
  GameTooltip:Show()
end

function ClientApi.HideTooltip()
  if GameTooltip and not (GameTooltip.IsForbidden and GameTooltip:IsForbidden()) then GameTooltip:Hide() end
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
  for tab = 1, GetNumTalentTabs() do
    for index = 1, GetNumTalents(tab) do
      local name, _, _, _, rank = GetTalentInfo(tab, index)
      if name then ranks[name] = plain(rank) or 0 end
    end
  end
  return ranks
end

function ClientApi.TalentNode(name)
  local configId, treeId = traitTree()
  if not configId then return nil end
  for _, node in ipairs(C_Traits.GetTreeNodes(treeId) or {}) do
    local info = C_Traits.GetNodeInfo(configId, node)
    if info and info.isVisible and info.entryIDs and info.entryIDs[1] and traitName(configId, info) == name then
      return { configId = configId, nodeId = node, rank = plain(info.currentRank) or 0, maxRanks = plain(info.maxRanks) or 0,
        canPurchase = plain(info.canPurchaseRank) == true }
    end
  end
  return nil
end

function ClientApi.TalentsStaged()
  local configId = traitTree()
  if not (configId and C_Traits.ConfigHasStagedChanges) then return nil end
  return plain(C_Traits.ConfigHasStagedChanges(configId)) == true
end

local TALENT_FRAMES = { "PlayerTalentFrame", "PlayerSpellsFrame", "ClassTalentFrame", "EUI_ClassicTalents" }
local LAZY_FRAMES = { EUI_ClassicTalents = "EUIStandaloneForeverEssentials" }

local function addonLoaded(name)
  local loaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
  return loaded ~= nil and plain(loaded(name)) == true
end

function ClientApi.OnTalentFrameShow(handler)
  local pending = {}
  for _, name in ipairs(TALENT_FRAMES) do pending[name] = true end
  local watcher, ticker = CreateFrame("Frame"), nil
  local function look()
    for name in pairs(pending) do
      local frame = _G[name]
      if frame and frame.HookScript then
        pending[name] = nil
        frame:HookScript("OnShow", handler)
        if frame:IsShown() then handler(frame) end
      end
    end
    if next(pending) == nil then watcher:UnregisterAllEvents() end
    local lazy = false
    for name, addon in pairs(LAZY_FRAMES) do
      if pending[name] and addonLoaded(addon) then lazy = true end
    end
    if not lazy and ticker then
      ticker:Cancel()
      ticker = nil
    elseif lazy and not ticker then
      ticker = C_Timer.NewTicker(1, look)
    end
  end
  watcher:RegisterEvent("ADDON_LOADED")
  watcher:SetScript("OnEvent", look)
  look()
end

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

function ClientApi.FormIndex(spellId)
  local count, name, byName = plain(GetNumShapeshiftForms()) or 0, nil, nil
  for index = 1, count do
    local _, _, _, formSpell = GetShapeshiftFormInfo(index)
    formSpell = plain(formSpell)
    if formSpell == spellId then return index end
    if formSpell and not byName then
      name = name or ClientApi.SpellName(spellId) or false
      if name and ClientApi.SpellName(formSpell) == name then byName = index end
    end
  end
  return byName
end

function ClientApi.InForm()
  return GetShapeshiftForm ~= nil and (plain(GetShapeshiftForm()) or 0) > 0
end

function ClientApi.ComboPoints() return plain(GetComboPoints("player", "target")) end

local function nearby(unit)
  local inRange, checked = UnitInRange(unit)
  inRange, checked = plain(inRange), plain(checked)
  if checked == true then return inRange == true end
  return plain(UnitIsVisible(unit)) ~= false
end

local function buffable(unit)
  return plain(UnitExists(unit)) == true and plain(UnitIsDeadOrGhost(unit)) ~= true and plain(UnitIsConnected(unit)) ~= false
    and plain(UnitCanAssist("player", unit)) == true and nearby(unit)
end

function ClientApi.BuffUnits()
  local list = { "player" }
  for i = 1, 4 do
    if buffable("party" .. i) then list[#list + 1] = "party" .. i end
  end
  if buffable("target") and plain(UnitIsUnit("target", "player")) ~= true and plain(UnitInParty("target")) ~= true then
    list[#list + 1] = "target"
  end
  return list
end

function ClientApi.UnitHasAura(unit, names)
  local byName = C_UnitAuras and C_UnitAuras.GetAuraDataBySpellName
  if not byName then return nil end
  for _, name in ipairs(names or {}) do
    local ok, aura = pcall(byName, unit, name, "HELPFUL")
    if not ok or (issecretvalue and issecretvalue(aura)) then return nil end
    if aura then return true end
  end
  return false
end

ns.Boot:Step("Core\\ClientApi\\Spells.lua")
