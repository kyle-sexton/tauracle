local _, ns = ...
local ClientApi = ns.ClientApi
local plain = ClientApi.plain

local optionsCategoryId

function ClientApi.RegisterOptionsPanel(frame, name)
  if not (Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory) then return false end
  local category = Settings.RegisterCanvasLayoutCategory(frame, name)
  category.ID = name
  Settings.RegisterAddOnCategory(category)
  optionsCategoryId = category:GetID()
  return true
end

function ClientApi.UseOptionsCategory(id) optionsCategoryId = id end

function ClientApi.OpenOptions()
  if optionsCategoryId and Settings.OpenToCategory then Settings.OpenToCategory(optionsCategoryId) end
end

function ClientApi.CloseOptions()
  if ClientApi.InCombat() then return false end
  if SettingsPanel and SettingsPanel:IsShown() then SettingsPanel:Hide() end
  return true
end

function ClientApi.LoadAddOn(name)
  local load = (C_AddOns and C_AddOns.LoadAddOn) or LoadAddOn
  if not load then return false, "NO_LOADADDON" end
  local loaded, reason = load(name)
  return loaded and true or false, plain(reason)
end

function ClientApi.AddOnMemoryKB(name)
  local update = (C_AddOns and C_AddOns.UpdateAddOnMemoryUsage) or UpdateAddOnMemoryUsage
  local usage = (C_AddOns and C_AddOns.GetAddOnMemoryUsage) or GetAddOnMemoryUsage
  if not (update and usage) then return nil end
  update()
  return plain(usage(name))
end

local function addonLoaded(name)
  local isLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
  return isLoaded ~= nil and isLoaded(name) == true
end

function ClientApi.OtherAddonAutomation()
  local found = {}
  if addonLoaded("EnhanceQoL") and type(EnhanceQoLDB) == "table" and type(EnhanceQoLDB.profiles) == "table" then
    local keys = type(EnhanceQoLDB.profileKeys) == "table" and EnhanceQoLDB.profileKeys or {}
    local profile = EnhanceQoLDB.profiles[keys[plain(UnitGUID("player")) or ""] or ""]
    if type(profile) ~= "table" then profile = EnhanceQoLDB.profiles[EnhanceQoLDB.profileGlobal or ""] end
    found.EnhanceQoL = { sellAllJunk = type(profile) == "table" and profile.sellAllJunk == true }
  end
  if addonLoaded("DialogueUI") and type(DialogueUI_DB) == "table" then
    found.DialogueUI = { AutoCompleteQuest = DialogueUI_DB.AutoCompleteQuest == true, AutoSelectGossip = DialogueUI_DB.AutoSelectGossip == true }
  end
  return found
end

function ClientApi.GetCVar(name) return C_CVar.GetCVar(name) end

function ClientApi.SetCVar(name, value)
  if ClientApi.InCombat() then return false end
  C_CVar.SetCVar(name, value)
  return true
end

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

function ClientApi.CreateMacro(name, body, icon)
  if ClientApi.InCombat() then return false end
  local ok, index = pcall(CreateMacro, name, icon or "INV_MISC_QUESTIONMARK", body, true)
  return ok and index ~= nil
end

function ClientApi.EditMacro(name, body, icon)
  if ClientApi.InCombat() then return false end
  local index = plain(GetMacroIndexByName(name))
  if not index or index == 0 then return false end
  EditMacro(index, nil, icon, body)
  return true
end

function ClientApi.RenameMacro(name, newName)
  if ClientApi.InCombat() then return false end
  local index = plain(GetMacroIndexByName(name))
  local taken = plain(GetMacroIndexByName(newName))
  if not index or index == 0 or (taken and taken ~= 0) then return false end
  local _, _, body = GetMacroInfo(index)
  EditMacro(index, newName, nil, body)
  local renamed = plain(GetMacroIndexByName(newName))
  return renamed ~= nil and renamed ~= 0
end

function ClientApi.DeleteMacro(name)
  if ClientApi.InCombat() then return false end
  local index = plain(GetMacroIndexByName(name))
  if not index or index == 0 then return false end
  DeleteMacro(index)
  return true
end

function ClientApi.HasAction(slot)
  local has = plain(HasAction(slot))
  return has ~= nil and has ~= false
end

function ClientApi.ActionAt(slot)
  local kind, id = GetActionInfo(slot)
  kind, id = plain(kind), plain(id)
  if not kind then return nil end
  if kind == "macro" then return { kind = kind, name = plain(GetActionText(slot)) or "macro" } end
  if kind == "spell" then return { kind = kind, id = id, name = ClientApi.SpellName(id) or ("spell " .. tostring(id)) } end
  if kind == "item" then
    local itemSpell = (C_Item and C_Item.GetItemSpell) or GetItemSpell
    return { kind = kind, id = id, name = plain((C_Item.GetItemInfo(id))) or ("item " .. tostring(id)),
      spell = itemSpell and plain((itemSpell(id))) or nil }
  end
  if kind == "summonmount" then
    local journal = C_MountJournal
    local name = journal and journal.GetMountInfoByID and plain((journal.GetMountInfoByID(id)))
    return { kind = kind, id = id, name = name or "mount" }
  end
  return { kind = kind, id = id, name = kind }
end

function ClientApi.MacroSlot(name, slots)
  for _, slot in ipairs(slots or {}) do
    if plain(GetActionInfo(slot)) == "macro" and plain(GetActionText(slot)) == name then return slot end
  end
  return nil
end

local function cursorFree() return not ClientApi.InCombat() and not GetCursorInfo() end

function ClientApi.MoveAction(from, to)
  if not cursorFree() or ClientApi.HasAction(to) or not ClientApi.HasAction(from) then return false end
  PickupAction(from)
  PlaceAction(to)
  ClearCursor()
  return ClientApi.HasAction(to) and not ClientApi.HasAction(from)
end

function ClientApi.ClearAction(slot)
  if not cursorFree() then return false end
  PickupAction(slot)
  ClearCursor()
  return not ClientApi.HasAction(slot)
end

function ClientApi.PlaceMacro(name, slot)
  if ClientApi.InCombat() or ClientApi.HasAction(slot) or GetCursorInfo() then return false end
  PickupMacro(name)
  PlaceAction(slot)
  ClearCursor()
  return ClientApi.HasAction(slot)
end

-- C_MountJournal.Pickup takes a displayed-list index, not a mount id: https://warcraft.wiki.gg/wiki/API_C_MountJournal.Pickup
local function pickupMount(mountId)
  local journal = C_MountJournal
  for i = 1, plain(journal.GetNumDisplayedMounts()) or 0 do
    if plain((select(12, journal.GetDisplayedMountInfo(i)))) == mountId then return journal.Pickup(i) end
  end
end

function ClientApi.PlaceSaved(action, slot)
  if ClientApi.InCombat() or ClientApi.HasAction(slot) or GetCursorInfo() then return false end
  local pickup, what
  if action.kind == "macro" then
    pickup, what = PickupMacro, action.name
  elseif action.kind == "spell" then
    pickup, what = (C_Spell and C_Spell.PickupSpell) or PickupSpell, action.id
  elseif action.kind == "item" then
    pickup, what = (C_Item and C_Item.PickupItem) or PickupItem, action.id
  elseif action.kind == "summonmount" and C_MountJournal then
    pickup, what = pickupMount, action.id
  end
  if not pickup or what == nil or not ClientApi.Protect("PlaceSaved", function() pickup(what) return true end)() then return false end
  if not GetCursorInfo() then return false end
  PlaceAction(slot)
  ClearCursor()
  return ClientApi.HasAction(slot)
end

function ClientApi.BindingAction(key) return plain(GetBindingAction(key)) or "" end

function ClientApi.SetBinding(key, command)
  if ClientApi.InCombat() then return false end
  local macro = string.match(command, "^MACRO (.+)$")
  local ok
  if macro and SetBindingMacro then ok = SetBindingMacro(key, macro) else ok = SetBinding(key, command) end
  return (ok ~= nil and ok ~= false) or ClientApi.BindingAction(key) == command
end

--- The keys bound to a command ("MACRO TAUR_Heal"), in the game's order; {} when none.
function ClientApi.BindingKeys(command)
  local keys = {}
  for _, key in ipairs({ GetBindingKey(command) }) do
    if plain(key) then keys[#keys + 1] = key end
  end
  return keys
end

--- Unbinds a key; true when it holds nothing after. False in combat.
function ClientApi.ClearBinding(key)
  if ClientApi.InCombat() then return false end
  SetBinding(key)
  return ClientApi.BindingAction(key) == ""
end

--- True when the key bindings in use are the account-wide set (ACCOUNT_BINDINGS = 1).
function ClientApi.AccountBindings() return GetCurrentBindingSet() == 1 end

function ClientApi.SaveBindings()
  if ClientApi.InCombat() then return false end
  SaveBindings(GetCurrentBindingSet())
  return true
end

ns.Boot:Step("Core\\ClientApi\\Settings.lua")
