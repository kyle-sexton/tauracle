-- Flights, the taxi map, death and played time (Features/Travel, Features/Leveling). Read only: taking a flight is the
-- automation in ClientApi/Automation.lua.
local _, ns = ...
local ClientApi = ns.ClientApi
local plain = ClientApi.plain

--- Seconds since the client started, with fractions, for timers.
function ClientApi.Uptime() return GetTime() end

local HEARTHSTONE = 6948

--- Whether the bags hold the hearthstone and its cooldown is over (C_Container.GetItemCooldown, else
--- GetItemCooldown); nil when the cooldown cannot be read.
function ClientApi.HearthReady()
  if ClientApi.ItemCount(HEARTHSTONE) == 0 then return false end
  local cooldown = (C_Container and C_Container.GetItemCooldown) or GetItemCooldown
  if not cooldown then return nil end
  local start, duration = cooldown(HEARTHSTONE)
  start, duration = plain(start), plain(duration)
  if not (start and duration) then return nil end
  return start == 0 or duration == 0 or GetTime() >= start + duration
end

--- The open taxi map's nodes with their spots on it: { index, name, kind, x, y } (kind "CURRENT", "REACHABLE", "NONE").
function ClientApi.TaxiMapNodes()
  local nodes = ClientApi.TaxiNodes()
  for _, node in ipairs(nodes) do
    local x, y = TaxiNodePosition(node.index)
    node.x, node.y = plain(x), plain(y)
  end
  return nodes
end

--- The stops of the flight to node `index`, in order (the last is the destination), each { slot } when the game names
--- the node, else { x, y } where the leg ends on the taxi map (as RXPGuides Timers.lua GetFlightHash reads them).
function ClientApi.TaxiLegs(index)
  local legs = {}
  for leg = 1, (GetNumRoutes and plain(GetNumRoutes(index))) or 0 do
    local slot = TaxiGetNodeSlot and plain(TaxiGetNodeSlot(index, leg, false))
    if slot and slot > 0 then
      legs[#legs + 1] = { slot = slot }
    else
      legs[#legs + 1] = { x = plain(TaxiGetDestX(index, leg)), y = plain(TaxiGetDestY(index, leg)) }
    end
  end
  return legs
end

local taxiHooked = false

--- Calls fn(index) each time the pointer enters a node of the open taxi map, after the game has filled its tooltip
--- (TaxiFrame's TaxiNodeOnButtonEnter, observed with hooksecurefunc as RXPGuides Timers.lua:296 does). Returns whether
--- the hook is in place; the game defines the function with its taxi frame, so a caller retries on TAXIMAP_OPENED.
function ClientApi.OnTaxiNodeEnter(fn)
  if taxiHooked then return true end
  if not (hooksecurefunc and TaxiNodeOnButtonEnter) then return false end
  hooksecurefunc("TaxiNodeOnButtonEnter", ClientApi.Protect("taxi tooltip", function(button) fn(button:GetID()) end))
  taxiHooked = true
  return true
end

--- Adds a line to the game tooltip on show and redraws it.
function ClientApi.TooltipLine(text, r, g, b)
  if not GameTooltip or (GameTooltip.IsForbidden and GameTooltip:IsForbidden()) then return end
  GameTooltip:AddLine(text, r or 1, g or 1, b or 1)
  GameTooltip:Show()
end

function ClientApi.OnTaxi() return plain(UnitOnTaxi("player")) == true end

--- The game's message when the player learns a flight path (UI_INFO_MESSAGE's text), or nil.
function ClientApi.NewFlightPathText() return ERR_NEWTAXIPATH end

--- Whether the player has released and walks as a ghost.
function ClientApi.PlayerGhost() return plain(UnitIsGhost("player")) == true end

--- Where the corpse lies, as { uiMapId, x, y } on the player's zone map, else on its continent (a corpse in another
--- zone); nil when the game gives no spot.
function ClientApi.CorpsePoint()
  if not (C_DeathInfo and C_DeathInfo.GetCorpseMapPosition) then return nil end
  local map = ClientApi.PlayerMapId()
  local maps = { map, map and ClientApi.MapContinent(map) or nil }
  for i = 1, 2 do
    local position = maps[i] and C_DeathInfo.GetCorpseMapPosition(maps[i])
    if position then
      local x, y = position:GetXY()
      x, y = plain(x), plain(y)
      if x and y and (x > 0 or y > 0) then return { uiMapId = maps[i], x = x, y = y } end
    end
  end
  return nil
end

ns.Boot:Step("Core\\ClientApi\\Travel.lua")
