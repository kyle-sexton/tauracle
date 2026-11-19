-- Adds the Gear verdict to every item tooltip (green border on an upgrade), and journals each item once a session:
-- its verdict (item-verdict), the raw stats the game reports for it (item-stats), and, while Pawn is loaded,
-- Pawn's own verdict beside Tauracle's (pawn-compare, Sources/Pawn/Live.lua).
local _, ns = ...

local api = ns.ClientApi

local GREEN, GREY, RED = { 0.2, 1, 0.2 }, { 0.6, 0.6, 0.6 }, { 1, 0.3, 0.3 }

local GearTooltip = { logged = {}, statsLogged = {} }

--- text, color for a verdict.
function GearTooltip.Line(v)
  if v.pending then return "Tauracle: reading item data, hover again", GREY end
  if not v.usable then return "Tauracle: you can't use this", RED end
  if not v.score then return "Tauracle: no scale in your plan yet", GREY end
  local mark = v.provenance and v.provenance.trust == "unverified" and " (unverified)" or ""
  local scale = v.scale or "?"
  if v.trinket then return string.format("Tauracle: trinkets get no verdict (%s)%s", scale, mark), GREY end
  if v.equipped then return string.format("Tauracle: equipped (%s)%s", scale, mark), GREY end
  if v.isUpgrade then
    if v.emptySlot then return string.format("Tauracle: upgrade, fills an empty slot (%s)%s", scale, mark), GREEN end
    if v.percent then
      return string.format("Tauracle: upgrade +%.1f%% vs %s (%s)%s", 100 * v.percent, v.versus or "?", scale, mark), GREEN
    end
    return string.format("Tauracle: upgrade vs %s (%s)%s", v.versus or "?", scale, mark), GREEN
  end
  return string.format("Tauracle: not an upgrade (%s)%s", scale, mark), GREY
end

local function journalStats(v, link)
  if GearTooltip.statsLogged[v.itemId] then return end
  local stats = api.ItemStats(link)
  if not stats then return end
  GearTooltip.statsLogged[v.itemId] = true
  ns.Journal:Append("item-stats", "item:" .. v.itemId, { stats = stats })
end

-- Reading Pawn's verdict can fill a tooltip inside this handler; that nested call adds nothing.
local busy = false

function GearTooltip.Handle(tooltip, link)
  if busy or not ns.Features:IsOn("gearVerdicts") then return end
  busy = true
  local ok, err = pcall(GearTooltip.Annotate, tooltip, link)
  busy = false
  if not ok then error(err, 0) end
end

function GearTooltip.Annotate(tooltip, link)
  local v = ns.Facade.Gear:EvaluateItem(link)
  if not v then return end
  local text, color = GearTooltip.Line(v)
  tooltip:AddLine(" ")
  tooltip:AddLine((text:gsub("^Tauracle:", "|cff33ccffTauracle|r:")), color[1], color[2], color[3])
  if v.isUpgrade then api.TooltipBorder(tooltip, 0, 1, 0) else api.TooltipBorder(tooltip, 1, 1, 1) end
  if v.pending or GearTooltip.logged[v.itemId] then return end
  GearTooltip.logged[v.itemId] = true
  journalStats(v, link)
  ns.Journal:Append("item-verdict", "item:" .. v.itemId, {
    scale = v.scale, score = v.score, equippedScore = v.equippedScore, isUpgrade = v.isUpgrade, usable = v.usable,
    percent = v.percent, source = v.provenance and v.provenance.sourceId,
  })
  if ns.PawnLive then ns.PawnLive:Compare(link, v) end
end

ns.Events:On("PLAYER_LOGIN", function() api.OnItemTooltip(GearTooltip.Handle) end)
-- A new choice (spec) or switch: each item's next verdict is journalled again, on the scale now in use.
ns.Features:OnChange("gearVerdicts", function() GearTooltip.logged = {} end)
ns.Features:OnChange("gearLevelingWeights", function() GearTooltip.logged = {} end)

ns.GearTooltip = GearTooltip
ns.Boot:Step("Features\\Gear\\Tooltip.lua")
