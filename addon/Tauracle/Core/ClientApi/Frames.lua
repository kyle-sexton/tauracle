local _, ns = ...
local ClientApi = ns.ClientApi
local plain = ClientApi.plain

function ClientApi.RewardButton(index)
  local frame = QuestInfoRewardsFrame
  return frame and frame.RewardButtons and frame.RewardButtons[index] or _G["QuestInfoRewardsFrameQuestInfoItem" .. index]
end

function ClientApi.RadioDropdown(parent, entries, isSelected, onSelect)
  local dropdown = CreateFrame("DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
  local args = {}
  for i, entry in ipairs(entries) do args[i] = { entry.label, entry.value } end
  MenuUtil.CreateRadioMenu(dropdown, isSelected, onSelect, unpack(args))
  return dropdown
end

function ClientApi.ContextMenu(owner, title, items)
  if not (MenuUtil and MenuUtil.CreateContextMenu) then return false end
  MenuUtil.CreateContextMenu(owner, function(_, root)
    if title then root:CreateTitle(title) end
    for _, item in ipairs(items) do root:CreateButton(item.text, function() item.run() end) end
  end)
  return true
end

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

function ClientApi.NameplateFor(unit)
  local plate = C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit(unit)
  if not plate then return nil end
  local npcId = ClientApi.NpcIdFromGuid(plain(UnitGUID(unit)))
  if not npcId then return nil end
  return plate, npcId
end

function ClientApi.CreateFrame(...) return CreateFrame(...) end
function ClientApi.Print(text) DEFAULT_CHAT_FRAME:AddMessage(text) end
function ClientApi.Library(name) return LibStub and LibStub(name, true) end

function ClientApi.ScreenHeight() return UIParent and UIParent:GetHeight() or nil end

local GLOBALS = { UIParent = true, GameTooltip = true, WorldMapFrame = true, Minimap = true, TauracleQuestieDB = true }

function ClientApi.Global(name)
  if GLOBALS[name] then return _G[name] end
  return nil
end

function ClientApi.RegisterSlash(key, command, handler)
  _G["SLASH_" .. key .. "1"] = command
  SlashCmdList[key] = handler
end

function ClientApi.CloseOnEscape(frameName) table.insert(UISpecialFrames, frameName) end

function ClientApi.NameBinding(name, label) _G["BINDING_NAME_" .. name] = label end

function ClientApi.ChatLogging(on)
  if not LoggingChat then return nil end
  if on ~= nil then LoggingChat(on) end
  return plain(LoggingChat()) == true
end

function ClientApi.Clock(t) return date("%H:%M:%S", t) end

function ClientApi.CursorOnMinimap()
  local scale = Minimap:GetEffectiveScale()
  local x, y = GetCursorPosition()
  local cx, cy = Minimap:GetCenter()
  return x / scale, y / scale, cx, cy, Minimap:GetWidth() / 2
end

ns.Boot:Step("Core\\ClientApi\\Frames.lua")
