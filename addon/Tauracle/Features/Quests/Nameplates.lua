-- A small quest icon over the nameplate of each mob an open objective in the log needs (killed, or dropping the
-- item), as Questie's QuestieNameplate.lua draws it; never in an instance, where Forever hides unit data, and at most
-- MAX icons at once (Questie's cap).
local _, ns = ...

local api = ns.ClientApi
local ICON = "Interface\\GossipFrame\\AvailableQuestIcon"
local MAX = 300

local Nameplates = { icons = {}, pool = {}, count = 0, units = {} }

--- Whether a plate for `npcId` gets the icon now.
function Nameplates:Wants(npcId)
  return ns.Features:IsOn("questNameplates") and not api.InInstance() and ns.QuestObjectives:Needing(npcId) ~= nil
end

local function icon(self, plate)
  local frame = table.remove(self.pool)
  if not frame then
    frame = api.CreateFrame("Frame", nil, plate)
    frame:SetSize(16, 16)
    frame.texture = frame:CreateTexture(nil, "OVERLAY")
    frame.texture:SetAllPoints()
    frame.texture:SetTexture(ICON)
  end
  frame:SetParent(plate)
  frame:ClearAllPoints()
  frame:SetPoint("LEFT", plate, "RIGHT", -8, 0)
  frame:Show()
  return frame
end

function Nameplates:Added(unit)
  self:Removed(unit)
  self.units[unit] = true
  local plate, npcId = api.NameplateFor(unit)
  if not plate or self.count >= MAX or not self:Wants(npcId) then return end
  self.icons[unit] = icon(self, plate)
  self.count = self.count + 1
end

function Nameplates:Removed(unit)
  self.units[unit] = nil
  local frame = self.icons[unit]
  if not frame then return end
  frame:Hide()
  self.icons[unit] = nil
  self.pool[#self.pool + 1] = frame
  self.count = self.count - 1
end

--- Re-checks every shown plate (an objective was finished, or the switch changed).
function Nameplates:Refresh()
  local units = {}
  for unit in pairs(self.units) do units[#units + 1] = unit end
  for _, unit in ipairs(units) do self:Added(unit) end
end

ns.Events:On("NAME_PLATE_UNIT_ADDED", api.Protect("nameplate icon", function(unit) Nameplates:Added(unit) end))
ns.Events:On("NAME_PLATE_UNIT_REMOVED", function(unit) Nameplates:Removed(unit) end)
ns.Events:On("QUEST_LOG_UPDATE", function()
  if Nameplates.queued then return end
  Nameplates.queued = true
  api.After(0.6, function()
    Nameplates.queued = false
    Nameplates:Refresh()
  end)
end)
ns.Features:OnChange("questNameplates", function() Nameplates:Refresh() end)

ns.QuestNameplates = Nameplates
ns.Boot:Step("Features\\Quests\\Nameplates.lua")
