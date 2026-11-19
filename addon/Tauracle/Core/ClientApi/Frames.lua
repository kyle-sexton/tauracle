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

ns.Boot:Step("Core\\ClientApi\\Frames.lua")
