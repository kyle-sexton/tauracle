-- CVars, the options panel, other addons' automation switches, loading Tauracle's own data addons, and combat
-- setup (macros, bars, bindings).
local _, ns = ...
local ClientApi = ns.ClientApi
local plain = ClientApi.plain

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

--- The category OpenOptions opens, when another view (the AceConfig dialog) registered the panel.
function ClientApi.UseOptionsCategory(id) optionsCategoryId = id end

function ClientApi.OpenOptions()
  if optionsCategoryId and Settings.OpenToCategory then Settings.OpenToCategory(optionsCategoryId) end
end

function ClientApi.CloseOptions()
  if SettingsPanel and SettingsPanel:IsShown() then SettingsPanel:Hide() end
end

--- Loads a LoadOnDemand addon of Tauracle's own (the faction's route data). True, or false and the game's reason
--- ("DISABLED", "MISSING", ...).
function ClientApi.LoadAddOn(name)
  local load = (C_AddOns and C_AddOns.LoadAddOn) or LoadAddOn
  if not load then return false, "NO_LOADADDON" end
  local loaded, reason = load(name)
  return loaded and true or false, plain(reason)
end

local function addonLoaded(name)
  local isLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
  return isLoaded ~= nil and isLoaded(name) == true
end

--- The switches of other addons' automations that Tauracle also has, read from their saved settings, for each of
--- those addons the game loaded: EnhanceQoL's sellAllJunk (in EnhanceQoLDB.profiles under the profile its
--- profileKeys names for this character's GUID, else its profileGlobal, as EnhanceQoL picks it) and DialogueUI's AutoCompleteQuest and
--- AutoSelectGossip (DialogueUI_DB). Nothing else of theirs is read.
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

ns.Boot:Step("Core\\ClientApi\\Settings.lua")
