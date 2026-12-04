-- Frames, the chat frame, libraries, slash commands and named globals.
local _, ns = ...
local ClientApi = ns.ClientApi
local plain = ClientApi.plain

function ClientApi.RewardButton(index)
  local frame = QuestInfoRewardsFrame
  return frame and frame.RewardButtons and frame.RewardButtons[index] or _G["QuestInfoRewardsFrameQuestInfoItem" .. index]
end

--- A dropdown with one radio entry per { label, value }, the template installed Baganator and Auctionator use
--- (WowStyle1DropdownTemplate, MenuUtil.CreateRadioMenu as Baganator's CustomiseDialog/Components.lua does).
function ClientApi.RadioDropdown(parent, entries, isSelected, onSelect)
  local dropdown = CreateFrame("DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
  local args = {}
  for i, entry in ipairs(entries) do args[i] = { entry.label, entry.value } end
  MenuUtil.CreateRadioMenu(dropdown, isSelected, onSelect, unpack(args))
  return dropdown
end

--- A context menu at the cursor over `owner`: an optional title, then one button per { text, run } (MenuUtil's
--- context menu, UNVERIFIED on 1.60.1). False when this client has no MenuUtil context menu.
function ClientApi.ContextMenu(owner, title, items)
  if not (MenuUtil and MenuUtil.CreateContextMenu) then return false end
  MenuUtil.CreateContextMenu(owner, function(_, root)
    if title then root:CreateTitle(title) end
    for _, item in ipairs(items) do root:CreateButton(item.text, function() item.run() end) end
  end)
  return true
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

--- The nameplate frame of a unit and the NPC id behind it, or nil (a player, a secret GUID, no plate).
function ClientApi.NameplateFor(unit)
  local plate = C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit(unit)
  if not plate then return nil end
  local npcId = ClientApi.NpcIdFromGuid(plain(UnitGUID(unit)))
  if not npcId then return nil end
  return plate, npcId
end

--- The NPC id behind `unit` ("mouseover", "target", "nameplate3"), or nil (no unit, a player, a hidden GUID). Read only.
function ClientApi.UnitNpcId(unit)
  local guid = UnitGUID(unit)
  if issecretvalue and issecretvalue(guid) then return nil end
  return ClientApi.NpcIdFromGuid(plain(guid))
end

--- The NPC ids behind the nameplates shown now (friendly ones only while the game shows friendly nameplates).
function ClientApi.NameplateNpcIds()
  local out = {}
  for _, plate in ipairs(C_NamePlate and C_NamePlate.GetNamePlates and C_NamePlate.GetNamePlates() or {}) do
    local unit = plate.namePlateUnitToken or (plate.UnitFrame and plate.UnitFrame.unit)
    local id = unit and ClientApi.UnitNpcId(unit)
    if id then out[#out + 1] = id end
  end
  return out
end

function ClientApi.CreateFrame(...) return CreateFrame(...) end
function ClientApi.Print(text) DEFAULT_CHAT_FRAME:AddMessage(text) end
function ClientApi.Library(name) return LibStub and LibStub(name, true) end

--- The screen's height in UIParent units, or nil without UIParent.
function ClientApi.ScreenHeight() return UIParent and UIParent:GetHeight() or nil end

-- The named globals a slice may read: frames to parent and anchor to, and the QuestieDB copy's table. Any
-- other name returns nil, so ClientApi.Global cannot hand out a game function (tools/addon-scan.mjs).
local GLOBALS = { UIParent = true, GameTooltip = true, WorldMapFrame = true, Minimap = true, TauracleQuestieDB = true }

function ClientApi.Global(name)
  if GLOBALS[name] then return _G[name] end
  return nil
end

function ClientApi.RegisterSlash(key, command, handler)
  _G["SLASH_" .. key .. "1"] = command
  SlashCmdList[key] = handler
end

--- Lets Escape close the named frame, as the game's own windows close.
function ClientApi.CloseOnEscape(frameName) table.insert(UISpecialFrames, frameName) end

--- Names a binding Bindings.xml declares in the game's key bindings list (its category is the list's heading, as
--- the installed ForeverDungeonJournal's Bindings.xml and BINDING_NAME_ line do it).
function ClientApi.NameBinding(name, label) _G["BINDING_NAME_" .. name] = label end

--- Whether the game writes its chat log (Logs\WoWChatLog.txt), after turning it on or off when `on` is given; nil
--- when this client has no LoggingChat (UNVERIFIED on 1.60.1: no installed addon calls it).
function ClientApi.ChatLogging(on)
  if not LoggingChat then return nil end
  if on ~= nil then LoggingChat(on) end
  return plain(LoggingChat()) == true
end

--- Whether a Shift key is held now; false without the call.
function ClientApi.ShiftDown() return IsShiftKeyDown ~= nil and plain(IsShiftKeyDown()) == true end

--- Puts the spell's link in the chat box being typed in, as a Shift-click on a spell does; false when no box is open
--- or the spell has no link.
function ClientApi.LinkSpell(spellId)
  local link = spellId and C_Spell and C_Spell.GetSpellLink and C_Spell.GetSpellLink(spellId)
  if not link or not ChatEdit_InsertLink then return false end
  return ChatEdit_InsertLink(link) == true
end

--- The time of day of a time() value, "20:31:05".
function ClientApi.Clock(t) return date("%H:%M:%S", t) end

--- The cursor's position, the minimap's centre and its radius, all in the minimap's units (as LibDBIcon reads them).
function ClientApi.CursorOnMinimap()
  local scale = Minimap:GetEffectiveScale()
  local x, y = GetCursorPosition()
  local cx, cy = Minimap:GetCenter()
  return x / scale, y / scale, cx, cy, Minimap:GetWidth() / 2
end

ns.Boot:Step("Core\\ClientApi\\Frames.lua")
