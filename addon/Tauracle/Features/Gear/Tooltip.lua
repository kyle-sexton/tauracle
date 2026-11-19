-- Adds the Gear verdict to every item tooltip, and logs each item's first verdict this session.
local _, ns = ...

local GREEN, GREY, RED = { 0.2, 1, 0.2 }, { 0.6, 0.6, 0.6 }, { 1, 0.3, 0.3 }

local GearTooltip = { logged = {} }

--- text, color for a verdict.
function GearTooltip.Line(v)
  if not v.usable then return "Tauracle: you can't use this", RED end
  if not v.score then return "Tauracle: no scale in your plan yet", GREY end
  local mark = v.provenance and v.provenance.trust == "unverified" and " (unverified)" or ""
  if v.isUpgrade then
    return string.format("Tauracle: upgrade +%.1f (%s)%s", v.score - v.equippedScore, v.scale or "?", mark), GREEN
  end
  return string.format("Tauracle: not an upgrade (%s)%s", v.scale or "?", mark), GREY
end

function GearTooltip.Handle(tooltip, link)
  if not ns.Features:IsOn("gearVerdicts") then return end
  local v = ns.Facade.Gear:EvaluateItem(link)
  if not v then return end
  local text, color = GearTooltip.Line(v)
  tooltip:AddLine(" ")
  tooltip:AddLine((text:gsub("^Tauracle:", "|cff33ccffTauracle|r:")), color[1], color[2], color[3])
  if not GearTooltip.logged[v.itemId] then
    GearTooltip.logged[v.itemId] = true
    ns.Journal:Append("item-verdict", "item:" .. v.itemId, {
      scale = v.scale, score = v.score, equippedScore = v.equippedScore, isUpgrade = v.isUpgrade, usable = v.usable,
    })
  end
end

ns.Events:On("PLAYER_LOGIN", function() ns.ClientApi.OnItemTooltip(GearTooltip.Handle) end)
-- A new choice (spec) or switch: each item's next verdict is journalled again, on the scale now in use.
ns.Features:OnChange("gearVerdicts", function() GearTooltip.logged = {} end)

ns.GearTooltip = GearTooltip
ns.Boot:Step("Features\\Gear\\Tooltip.lua")
