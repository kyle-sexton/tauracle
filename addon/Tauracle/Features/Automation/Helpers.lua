-- Route helpers the player presses (Q7, T18): a quest item button for the route step's `.use` item, else the
-- hearthstone on a `.hs` step (RestedXP's ActiveItemFrame), and the TAUR_Target macro that targets the step's
-- `.target` names (RestedXP's Targeting.lua RXPTargeting), else the mob or NPC the arrow aims at. Tauracle never uses the item or runs the macro: the button
-- is a secure item button and the macro is the player's to press. Both change only out of combat (CombatQueue; the
-- macro calls refuse in combat too). Switches: questItemButton, targetMacro. Rebuilt when the route, the bags or
-- combat change.
local _, ns = ...

local api = ns.ClientApi

local Helpers = {}

Helpers.MACRO = "TAUR_Target"
-- A crosshair: /targetexact lines give #showtooltip nothing to show, so the macro's own icon is the button's.
Helpers.ICON = "Ability_Hunter_SniperShot"
-- The game's macro body limit.
Helpers.MACRO_LIMIT = 255
-- RestedXP's .hs steps put the hearthstone (item 6948) on the item button.
local HEARTHSTONE = 6948

--- The item the button shows for a route window: the first `.use` item of the current part the bags hold, else
--- the hearthstone on a `.hs` step when the bags hold one; nil for none. `count(itemId)` reads the bags.
function Helpers.ButtonItem(window, ctx, count)
  local hearth = false
  for _, item in ipairs(window or {}) do
    if item.part == 1 then
      for _, element in ipairs(item.step.elements) do
        if ns.RouteFilter.Applies(element.filter, ctx) then
          if element.kind == "use" and count(element.itemId) > 0 then return element.itemId end
          if element.kind == "hs" then hearth = true end
        end
      end
    end
  end
  if hearth and count(HEARTHSTONE) > 0 then return HEARTHSTONE end
  return nil
end

--- The TAUR_Target body for a route window: one /targetexact line per `.target` name of the current part, the
--- first name last so a press ends on it when it is near, cut by whole lines to the macro limit (first names kept).
--- With no `.target` name, the mob or NPC the arrow aims at in each current-part step (`aimOf(step)`, Route:Aim: an
--- objective's spawn or a quest's NPC), never a guide waypoint (mode loop).
function Helpers.MacroBody(window, ctx, aimOf)
  local names, seen = {}, {}
  for _, item in ipairs(window or {}) do
    if item.part == 1 then
      for _, element in ipairs(item.step.elements) do
        if element.kind == "target" and element.name and not seen[element.name] and ns.RouteFilter.Applies(element.filter, ctx) then
          seen[element.name] = true
          names[#names + 1] = element.name
        end
      end
    end
  end
  if #names == 0 and aimOf then
    for _, item in ipairs(window or {}) do
      local aim = item.part == 1 and aimOf(item.step) or nil
      if aim and aim.name and aim.mode ~= "loop" and not seen[aim.name] then
        seen[aim.name] = true
        names[#names + 1] = aim.name
      end
    end
  end
  local lines, size = {}, 0
  for _, name in ipairs(names) do
    local line = "/targetexact " .. name
    local grown = size + #line + (#lines > 0 and 1 or 0)
    if grown > Helpers.MACRO_LIMIT then break end
    table.insert(lines, 1, line)
    size = grown
  end
  return table.concat(lines, "\n")
end

local function button()
  if Helpers.button then return Helpers.button end
  local b = api.CreateFrame("Button", "TauracleQuestItemButton", api.Global("UIParent"), "SecureActionButtonTemplate")
  b:SetSize(36, 36)
  if not b:IsUserPlaced() then b:SetPoint("TOP", api.Global("UIParent"), "TOP", 0, -140) end
  b:RegisterForClicks("AnyUp", "AnyDown")
  b:SetMovable(true)
  b:SetClampedToScreen(true)
  b:RegisterForDrag("LeftButton")
  b:SetScript("OnDragStart", function(f) if not api.InCombat() then f:StartMoving() end end)
  b:SetScript("OnDragStop", function(f) f:StopMovingOrSizing() end)
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetAllPoints()
  b:Hide()
  Helpers.button = b
  return b
end

-- Shows the button for `itemId`, or hides it for nil. Secure attributes cannot change in combat: the caller queues it.
function Helpers:ShowItem(itemId)
  if api.InCombat() then return false end
  local b = button()
  if itemId then
    b:SetAttribute("type", "item")
    b:SetAttribute("item", "item:" .. itemId)
    b.icon:SetTexture(api.ItemIcon(itemId))
    b:Show()
  else
    b:Hide()
  end
  self.item = itemId
  ns.Journal:Append("helper", "item-button", { item = itemId or 0 })
  return true
end

-- Writes the macro body when it changed: edits TAUR_Target, or creates it in a free character slot.
function Helpers:WriteMacro(body)
  if api.InCombat() then return false end
  local macros, existing = api.Macros(), nil
  for _, m in ipairs(macros.list) do
    if m.name == self.MACRO then existing = m end
  end
  if existing and existing.body == body then
    self.body = body
    return true
  end
  local ok
  if existing then ok = api.EditMacro(self.MACRO, body, self.ICON) elseif macros.free > 0 and body ~= "" then ok = api.CreateMacro(self.MACRO, body, self.ICON) end
  if ok then
    self.body = body
    local count = body == "" and 0 or select(2, string.gsub(body, "\n", "")) + 1
    ns.Journal:Append("helper", "target-macro", { targets = count, created = existing == nil })
  end
  return ok == true
end

--- Recomputes both helpers from the route and applies what changed, out of combat.
function Helpers:Refresh()
  local window, ctx
  if ns.Facade.Route then window, ctx = ns.Facade.Route:Window() end
  local itemId = ns.Features:IsOn("questItemButton") and Helpers.ButtonItem(window, ctx, api.ItemCount) or nil
  local route = ns.Facade.Route
  local aimOf = route and route.Aim and api.Protect("TargetMacroAim", function(step) return route:Aim(step, ctx) end) or nil
  local body = ns.Features:IsOn("targetMacro") and Helpers.MacroBody(window, ctx, aimOf) or nil
  ns.CombatQueue:Run(function()
    if itemId ~= Helpers.item or (itemId == nil and Helpers.button and Helpers.button:IsShown()) then Helpers:ShowItem(itemId) end
    -- A step with nobody to target keeps the last body, so the macro stays useful until the next name.
    if body and body ~= "" and body ~= Helpers.body then Helpers:WriteMacro(body) end
  end)
end

function Helpers:Schedule()
  if self.scheduled then return end
  self.scheduled = true
  api.After(0.3, function()
    Helpers.scheduled = false
    Helpers:Refresh()
  end)
end

local function schedule() Helpers:Schedule() end
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN",
  "QUEST_LOG_UPDATE", "PLAYER_LEVEL_UP", "PLAYER_XP_UPDATE", "BAG_UPDATE_DELAYED", "PLAYER_REGEN_ENABLED", "HEARTHSTONE_BOUND" }) do
  ns.Events:On(event, schedule)
end
ns.Features:OnChange("questItemButton", schedule)
ns.Features:OnChange("targetMacro", schedule)

ns.Facade:Register("Helpers", Helpers)
ns.Boot:Step("Features\\Automation\\Helpers.lua")
