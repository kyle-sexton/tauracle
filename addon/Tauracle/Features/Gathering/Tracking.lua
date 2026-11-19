-- Two Gathering helpers on the game's own minimap tracking. A text-only notice, once a session, when the character has
-- Mining or Herbalism trained but no tracking on (GatherLite's tracking.lua offers a click that turns tracking on;
-- that click is an acting call, left out). And "Requires <profession> (n)" in its skill-up colour on the tooltip of a
-- minimap tracking dot or a node in the world, as GatherLite's main.lua adds it.
local _, ns = ...

local api = ns.ClientApi

local Tracking = {}

local SKILL_NAME = { mining = "Mining", herbalism = "Herbalism" }

--- The notice for a tracking state and the trained gathering skills, or nil when nothing needs saying.
function Tracking.Notice(state, skills)
  if not state or state.active then return nil end
  local off = {}
  for _, kind in ipairs({ "mining", "herbalism" }) do
    if (skills[kind] or 0) > 0 and state.kinds[kind] then off[#off + 1] = state.kinds[kind] end
  end
  if #off == 0 then return nil end
  return "Tauracle: no minimap tracking is on. " .. table.concat(off, " or ") .. " shows nodes as minimap dots (minimap tracking menu)."
end

function Tracking:Check()
  if self.told or not ns.Features:IsOn("gatheringTrackingNotice") or api.InInstance() or api.InCombat() then return end
  local text = Tracking.Notice(api.GatheringTracking(), { mining = api.GatheringSkill("mining"), herbalism = api.GatheringSkill("herbalism") })
  if not text then return end
  self.told = true
  ns.Notices:Say(text)
  ns.Journal:Append("gather-tracking-off", "session", { text = text })
end

--- The requirement line for a node named `title`, its colour, or nil when the name is no known resource.
function Tracking.Line(title)
  local objectId = ns.GatherLearn and ns.GatherLearn.ObjectFor(title)
  local object = objectId and ns.GatherObjects[objectId]
  if not object then return nil end
  return ns.Facade.Gathering:Requirement({ kind = object.kind, minSkill = object.minSkill, levels = object.levels })
end

api.OnObjectTooltip(function(tooltip, title)
  if not ns.Features:IsOn("gatheringPins") then return end
  local text, colour = Tracking.Line(title)
  if not text then return end
  tooltip:AddLine(text, colour[1], colour[2], colour[3])
  tooltip:Show()
end)

local function check() api.After(5, function() Tracking:Check() end) end
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "SKILL_LINES_CHANGED" }) do ns.Events:On(event, check) end

ns.GatherTracking = Tracking
ns.Boot:Step("Features\\Gathering\\Tracking.lua")
