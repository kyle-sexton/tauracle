-- The route line: one movable line on screen with the next route step, where it is, and the step's
-- warnings before it. Changes wait for combat to end, and only the latest is drawn then.
-- View = { text, where?, careful? = string[], travel? = the leg before the step }; nil hides the line. The named frame is made at login, hidden,
-- so the game can restore a dragged position (not yet seen in game).
local _, ns = ...

local api = ns.ClientApi

local RouteLine = {}

--- The line's text for a view.
function RouteLine.Text(view)
  local lines = {}
  for _, warning in ipairs(view.careful or {}) do lines[#lines + 1] = "Careful: " .. warning end
  if view.travel then lines[#lines + 1] = "First: " .. view.travel end
  lines[#lines + 1] = "Route: " .. view.text .. (view.where and (" (" .. view.where .. ")") or "")
  return table.concat(lines, "\n")
end

local function build()
  local frame = api.CreateFrame("Frame", "TauracleRouteLine", api.Global("UIParent"), "BackdropTemplate")
  frame:SetSize(460, 24)
  if not frame:IsUserPlaced() then frame:SetPoint("TOP", api.Global("UIParent"), "TOP", 0, -110) end
  frame:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
  frame:SetBackdropColor(0, 0, 0, 0.7)
  frame:SetMovable(true)
  frame:SetClampedToScreen(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", function(f) f:StartMoving() end)
  frame:SetScript("OnDragStop", function(f) f:StopMovingOrSizing() end)
  frame.text = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  frame.text:SetPoint("CENTER")
  frame.text:SetWidth(440)
  frame.text:SetJustifyH("CENTER")
  return frame
end

function RouteLine:Render()
  self.queued = false
  local view = self.view
  if not view then
    if self.frame then self.frame:Hide() end
    return
  end
  self.frame = self.frame or build()
  self.frame.text:SetText(RouteLine.Text(view))
  self.frame:SetHeight((self.frame.text:GetStringHeight() or 14) + 12)
  self.frame:Show()
end

--- Shows a view (nil hides the line); in combat the latest view waits for combat to end.
function RouteLine:Show(view)
  self.view = view
  if self.queued then return end
  self.queued = true
  ns.CombatQueue:Run(function() RouteLine:Render() end)
end

ns.Events:On("PLAYER_LOGIN", function()
  RouteLine.frame = RouteLine.frame or build()
  if not RouteLine.view then RouteLine.frame:Hide() end
end)

ns.RouteLine = RouteLine
ns.Boot:Step("Display\\RouteLine.lua")
