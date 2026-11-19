-- A summary line over the class trainer window: how many spells are left to train there, their cost against the
-- player's money, and which of the listed spells the ignore list holds back. It never buys anything.
local _, ns = ...

local api = ns.ClientApi

local Overlay = {}

local function label(s) return s.rank and s.rank ~= "" and (s.name .. " (" .. s.rank .. ")") or s.name end

--- The summary for the open trainer's services (ClientApi.TrainerServices), or nil when nothing is available.
--- Spells RestedXP's list leaves out still count; they are named so the player can skip them.
function Overlay.Text(services, training, money)
  local count, cost, ignored, skipped = 0, 0, {}, {}
  for _, s in ipairs(services) do
    if s.kind == "available" then
      if training:IsIgnored(s.spellId, s.name) then
        ignored[#ignored + 1] = label(s)
      else
        count, cost = count + 1, cost + (s.cost or 0)
        if s.spellId and not training:Curated(s.spellId) then skipped[#skipped + 1] = label(s) end
      end
    end
  end
  if count == 0 and #ignored == 0 then return nil end
  local text = string.format("Tauracle: %d to train here, %s", count, training.Money(cost))
  if money < cost then text = string.format("%s (you have %s)", text, training.Money(money)) end
  if #skipped > 0 then text = string.format("%s. RestedXP skips: %s", text, table.concat(skipped, ", ")) end
  if #ignored > 0 then text = string.format("%s. Ignored: %s", text, table.concat(ignored, ", ")) end
  return text
end

function Overlay:Refresh()
  local frame = api.Global("ClassTrainerFrame")
  if not frame then return end
  local text = ns.Features:IsOn("trainerOverlay") and api.IsClassTrainer()
    and Overlay.Text(api.TrainerServices(), ns.Facade.Training, api.Money())
  ns.CombatQueue:Run(function()
    if not self.line then
      self.line = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      self.line:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", 4, 4)
      self.line:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", -4, 4)
      self.line:SetJustifyH("LEFT")
    end
    self.line:SetText(text or "")
    if text then self.line:Show() else self.line:Hide() end
  end)
  if text and text ~= self.lastText then
    self.lastText = text
    ns.Journal:Append("trainer-overlay", "trainer", { text = text })
  end
end

local function refresh() Overlay:Refresh() end
ns.Events:On("TRAINER_SHOW", refresh)
ns.Events:On("TRAINER_UPDATE", refresh)
ns.Features:OnChange("trainerOverlay", refresh)
ns.Features:OnChange("training.ignored", refresh)

ns.TrainerOverlay = Overlay
ns.Boot:Step("Features\\Training\\Overlay.lua")
