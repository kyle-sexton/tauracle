-- Survival slice. Each time health drops below the threshold: one alert on screen (Display/Alert.lua) with a sound, a
-- notice in the Now tab and an `alert` Journal entry, naming what the bags and spellbook hold for it from RestedXP's
-- lists; it re-arms once health is back above the threshold plus a margin. Each time the player goes under water: one
-- alert when the breath runs low. While the game hides health from Lua (in combat on Forever, possibly), the alert is
-- the screen glow bound to the health value instead, with no sound, notice or entry, since Lua cannot tell health
-- dropped. A `health-probe` entry records once per session, in and out of combat, whether health is secret.
local _, ns = ...

local api = ns.ClientApi

-- RestedXP's defaults (SettingsPanel.lua:226, 232): alert below 20% health and below 20% breath. The earlier warning
-- and the re-arm margin are this addon's choice. Percentages stay whole numbers so the comparisons are exact.
local THRESHOLD, EARLY, MARGIN, BREATH = 20, 35, 10, 20
local SHOWN = 4

local Survival = { armed = true, probed = {}, paths = {} }

--- The health percentage the low-health alert fires below.
function Survival:Threshold() return ns.Features:IsOn("survivalEarlyWarning") and EARLY or THRESHOLD end

-- RestedXP names its rows in lower case; the game's own name is used when it has one.
local function capitalised(name)
  return (string.gsub(name, "(%a)([%w']*)", function(first, rest) return string.upper(first) .. rest end))
end

--- What the player has for a low-health moment, by name: RestedXP's emergency items in the bags (with their count when
--- more than one), then the racial and class spells the player knows from its lists; each sorted, one row per name.
function Survival:Helpers()
  local answer = ns.Sources and ns.Sources:Ask("SurvivalSource", "Emergency")
  local data = answer and answer.value
  if not data then return {} end
  local items, spells, seen = {}, {}, {}
  for id, count in pairs(api.BagItemCounts()) do
    local listed = data.items[id]
    local name = listed and (api.ItemName(id) or capitalised(listed))
    if name and not seen[name] then
      seen[name] = true
      items[#items + 1] = count > 1 and string.format("%s (%d)", name, count) or name
    end
  end
  for _, key in ipairs({ api.PlayerRaceFile() or "", api.PlayerClass() or "" }) do
    for id, listed in pairs(data.spells[key] or {}) do
      local name = api.KnownSpell(id) and (api.SpellName(id) or capitalised(listed))
      if name and not seen[name] then
        seen[name] = true
        spells[#spells + 1] = name
      end
    end
  end
  table.sort(items)
  table.sort(spells)
  for _, name in ipairs(spells) do items[#items + 1] = name end
  return items
end

--- "A, B, C, D, +2 more", or nil for none.
local function listed(names)
  if #names == 0 then return nil end
  local shown = {}
  for i = 1, math.min(SHOWN, #names) do shown[i] = names[i] end
  local text = table.concat(shown, ", ")
  if #names > SHOWN then text = text .. string.format(", +%d more", #names - SHOWN) end
  return text
end

local function alert(kind, text, data)
  ns.Alert:Show(text)
  api.AlertSound()
  ns.Notices:Say("Tauracle: " .. text)
  data.kind = kind
  ns.Journal:Append("alert", kind, data)
end

--- Journals `health-probe` once per session for each combat state: whether issecretvalue exists, whether health is
--- secret now, and whether the alpha path's calls exist.
function Survival:Probe()
  local state = api.InCombat() and "combat" or "out"
  if self.probed[state] then return end
  self.probed[state] = true
  local p = api.HealthProbe()
  ns.Journal:Append("health-probe", state, { combat = state == "combat", check = p.check, secret = p.secret, alphaPath = p.alphaPath })
end

local function usePath(self, path)
  if self.paths[path] then return path end
  self.paths[path] = true
  ns.Journal:Append("alert-path", path, { path = path })
  return path
end

--- Reads health once and alerts on a drop below the threshold. Returns the path taken: "compare" (health readable),
--- "secret" (the glow bound to the hidden value), "none" (hidden and this client cannot bind it), or nil (switched off).
function Survival:CheckHealth()
  self:Probe()
  if not ns.Features:IsOn("survivalLowHealth") then
    ns.Alert:Unbind()
    return nil
  end
  local health, maximum, secret = api.PlayerHealth()
  if secret then return usePath(self, ns.Alert:BindHealth(self:Threshold() / 100) and "secret" or "none") end
  ns.Alert:Unbind()
  usePath(self, "compare")
  if api.PlayerDead() or not (health and maximum) or maximum <= 0 or health <= 0 then return "compare" end
  local threshold = self:Threshold()
  if self.armed and health * 100 < threshold * maximum then
    self.armed = false
    local helpers = self:Helpers()
    local percent = math.floor(health * 100 / maximum)
    local have = listed(helpers)
    alert("low-health", string.format("Low health: %d%%. %s", percent, have and ("You have: " .. have) or "Nothing in your bags or spellbook for it."),
      { health = percent, threshold = threshold, helpers = #helpers, first = helpers[1] })
  elseif not self.armed and health * 100 >= (threshold + MARGIN) * maximum then
    self.armed = true
  end
  return "compare"
end

--- MIRROR_TIMER_START: the breath timer draining (scale below 0) starts a submersion; one filling ends it.
function Survival:MirrorStart(timer, _, maximum, scale)
  if timer ~= "BREATH" then return end
  if (api.plain(scale) or 0) >= 0 then return self:Surfaced() end
  if self.breath then return end
  self.breath = { max = api.plain(maximum) or 0, warned = false }
  self.breath.ticker = api.Ticker(0.5, api.Protect("breath", function() Survival:CheckBreath() end))
end

function Survival:Surfaced()
  if self.breath and self.breath.ticker then self.breath.ticker:Cancel() end
  self.breath = nil
end

--- Alerts once per submersion when the breath left falls below BREATH of the whole.
function Survival:CheckBreath()
  local b = self.breath
  if not b or b.warned or b.max <= 0 or not ns.Features:IsOn("survivalDrowning") then return end
  local left = api.BreathLeft()
  if not left or left * 100 >= BREATH * b.max then return end
  b.warned = true
  local seconds = math.floor(left / 1000)
  alert("drowning", string.format("Drowning: %d seconds of breath left. Swim up now.", seconds), { breath = seconds })
end

--- The Now tab's Survival section.
function Survival:Sections()
  local lines = {}
  if ns.Features:IsOn("survivalLowHealth") then
    lines[1] = string.format("Low-health alert below %d%% health.", self:Threshold())
    local have = listed(self:Helpers())
    lines[2] = have and ("You have: " .. have) or "Nothing in your bags or spellbook for a low-health moment."
  else
    lines[1] = "Low-health alert is off."
  end
  local dangers = ns.DangerPins and ns.DangerPins.count
  if dangers then lines[#lines + 1] = string.format("Dangerous mobs marked on this map: %d", dangers) end
  return { { title = "Survival", lines = lines } }
end

local function check() Survival:CheckHealth() end
ns.Events:On("UNIT_HEALTH", function(unit) if unit == "player" then check() end end)
ns.Events:On("UNIT_MAXHEALTH", function(unit) if unit == "player" then check() end end)
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" }) do ns.Events:On(event, check) end
ns.Events:On("MIRROR_TIMER_START", function(...) Survival:MirrorStart(...) end)
ns.Events:On("MIRROR_TIMER_STOP", function(timer) if timer == "BREATH" then Survival:Surfaced() end end)
ns.Features:OnChange("survivalLowHealth", check)
ns.Features:OnChange("survivalEarlyWarning", check)

if ns.Facade.Window then ns.Facade.Window:Extend("now", function() return Survival:Sections() end) end

ns.Facade:Register("Survival", Survival)
ns.Boot:Step("Features\\Survival\\Service.lua")
