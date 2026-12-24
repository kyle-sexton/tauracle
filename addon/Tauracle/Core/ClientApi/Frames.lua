local _, ns = ...
local ClientApi = ns.ClientApi
local plain = ClientApi.plain

function ClientApi.RewardButton(index)
  local frame = QuestInfoRewardsFrame
  return frame and frame.RewardButtons and frame.RewardButtons[index]
    or ClientApi.NumberedFrame("QuestInfoRewardsFrameQuestInfoItem", index)
end

function ClientApi.RadioDropdown(parent, entries, isSelected, onSelect)
  local dropdown = CreateFrame("DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
  local args = {}
  for i, entry in ipairs(entries) do
    args[i] = { entry.label, entry.value }
  end
  MenuUtil.CreateRadioMenu(dropdown, isSelected, onSelect, unpack(args))
  return dropdown
end

function ClientApi.ContextMenu(owner, title, items)
  if not (MenuUtil and MenuUtil.CreateContextMenu) then return false end
  MenuUtil.CreateContextMenu(owner, function(_, root)
    if title then root:CreateTitle(title) end
    for _, item in ipairs(items) do
      root:CreateButton(item.text, function() item.run() end)
    end
  end)
  return true
end

function ClientApi.NameplateFor(unit)
  local plate = C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit(unit)
  if not plate then return nil end
  local npcId = ClientApi.UnitNpcId(unit)
  if not npcId then return nil end
  return plate, npcId
end

--- The NPC id behind `unit` ("mouseover", "target", "nameplate3"), or nil (no unit, a player, a hidden GUID). Read only.
function ClientApi.UnitNpcId(unit) return ClientApi.NpcIdFromGuid(plain(UnitGUID(unit))) end

--- The NPC ids behind the nameplates shown now (friendly ones only while the game shows friendly nameplates).
function ClientApi.NameplateNpcIds()
  local out = {}
  for _, unit in ipairs(ClientApi.NameplateUnits()) do
    out[#out + 1] = ClientApi.UnitNpcId(unit)
  end
  return out
end

function ClientApi.CreateFrame(...) return CreateFrame(...) end
function ClientApi.Print(text) DEFAULT_CHAT_FRAME:AddMessage(text) end
function ClientApi.Library(name) return LibStub and LibStub(name, true) end

function ClientApi.FramePosition(frame)
  local point, _, relativePoint, x, y = frame:GetPoint()
  return { point = point, relativePoint = relativePoint, x = x, y = y }
end

function ClientApi.RestorePosition(frame, saved)
  if type(saved) ~= "table" or not saved.point then return false end
  frame:ClearAllPoints()
  frame:SetPoint(
    saved.point,
    ClientApi.Global("UIParent"),
    saved.relativePoint or saved.point,
    saved.x or 0,
    saved.y or 0
  )
  return true
end

function ClientApi.ScreenHeight() return UIParent and UIParent:GetHeight() or nil end

local GLOBALS = {
  UIParent = function() return UIParent end,
  GameTooltip = function() return GameTooltip end,
  WorldMapFrame = function() return WorldMapFrame end,
  Minimap = function() return Minimap end,
  TauracleQuestieDB = function() return TauracleQuestieDB end,
  TauracleData = function() return TauracleData end,
}

function ClientApi.Global(name)
  local read = GLOBALS[name]
  return read and read()
end

function ClientApi.RegisterSlash(command, handler)
  SLASH_TAURACLE1 = command
  SlashCmdList.TAURACLE = handler
end

function ClientApi.CloseOnEscape(frameName) table.insert(UISpecialFrames, frameName) end

function ClientApi.NameWindowBinding(label) BINDING_NAME_TAURACLE_WINDOW = label end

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
function ClientApi.Day(t) return date("%Y-%m-%d", t) end

function ClientApi.CursorOnMinimap()
  local scale = Minimap:GetEffectiveScale()
  local x, y = GetCursorPosition()
  local cx, cy = Minimap:GetCenter()
  return x / scale, y / scale, cx, cy, Minimap:GetWidth() / 2
end

ns.Boot:Step("Core\\ClientApi\\Frames.lua")
