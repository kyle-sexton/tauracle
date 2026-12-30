local _, ns = ...

local api = ns.ClientApi

local THRESHOLD, EARLY, MARGIN, BREATH = 20, 35, 10, 20
local SHOWN = 4

local Survival = { armed = true, probed = {}, paths = {} }

function Survival:Threshold() return ns.Features:IsOn("survivalEarlyWarning") and EARLY or THRESHOLD end

local function capitalized(name)
  return (string.gsub(name, "(%a)([%w']*)", function(first, rest) return string.upper(first) .. rest end))
end

local function addBagHelpers(items, seen, itemData)
  for id, count in pairs(api.BagItemCounts()) do
    local listed = itemData[id]
    local name = listed and (api.ItemName(id) or capitalized(listed))
    if name and not seen[name] then
      seen[name] = true
      items[#items + 1] = count > 1 and string.format("%s (%d)", name, count) or name
    end
  end
end

local function addSpellHelpers(spells, seen, spellData)
  for _, key in ipairs({ api.PlayerRaceFile() or "", api.PlayerClass() or "" }) do
    for id, listed in pairs(spellData[key] or {}) do
      local name = api.KnowsSpell(id) and (api.SpellName(id) or capitalized(listed))
      if name and not seen[name] then
        seen[name] = true
        spells[#spells + 1] = name
      end
    end
  end
end

function Survival:Helpers()
  local answer = ns.Sources and ns.Sources:Ask("SurvivalSource", "Emergency")
  local data = answer and answer.value
  if not data then return {} end
  local items, spells, seen = {}, {}, {}
  addBagHelpers(items, seen, data.items)
  addSpellHelpers(spells, seen, data.spells)
  table.sort(items)
  table.sort(spells)
  for _, name in ipairs(spells) do
    items[#items + 1] = name
  end
  return items
end

local function listed(names)
  if #names == 0 then return nil end
  local shown = {}
  for i = 1, math.min(SHOWN, #names) do
    shown[i] = names[i]
  end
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

function Survival:Probe()
  local state = api.InCombat() and "combat" or "out"
  if self.probed[state] then return end
  self.probed[state] = true
  local p = api.HealthProbe()
  ns.Journal:Append(
    "health-probe",
    state,
    { combat = state == "combat", check = p.check, secret = p.secret, alphaPath = p.alphaPath }
  )
end

local function usePath(self, path)
  if self.paths[path] then return path end
  self.paths[path] = true
  ns.Journal:Append("alert-path", path, { path = path })
  return path
end

function Survival:CheckHealth()
  self:Probe()
  if not ns.Features:IsOn("survivalLowHealth") then
    ns.Alert:Unbind()
    return nil
  end
  local health, maximum, secret = api.PlayerHealth()
  if secret and api.PlayerDead() then
    ns.Alert:Unbind()
    return "secret"
  end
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
    alert(
      "low-health",
      string.format(
        "Low health: %d%%. %s",
        percent,
        have and ("You have: " .. have) or "Nothing in your bags or spellbook for it."
      ),
      { health = percent, threshold = threshold, helpers = #helpers, first = helpers[1] }
    )
  elseif not self.armed and health * 100 >= (threshold + MARGIN) * maximum then
    self.armed = true
  end
  return "compare"
end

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

function Survival:CheckBreath()
  local b = self.breath
  if not b or b.warned or b.max <= 0 or not ns.Features:IsOn("survivalDrowning") then return end
  local left = api.BreathLeft()
  if not left or left * 100 >= BREATH * b.max then return end
  b.warned = true
  local seconds = math.floor(left / 1000)
  alert("drowning", string.format("Drowning: %d seconds of breath left. Swim up now.", seconds), { breath = seconds })
end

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
ns.Events:On("UNIT_HEALTH", function(unit)
  if unit == "player" then check() end
end)
ns.Events:On("UNIT_MAXHEALTH", function(unit)
  if unit == "player" then check() end
end)
for _, event in ipairs({
  "PLAYER_ENTERING_WORLD",
  "PLAYER_REGEN_DISABLED",
  "PLAYER_REGEN_ENABLED",
  "PLAYER_DEAD",
  "PLAYER_ALIVE",
  "PLAYER_UNGHOST",
}) do
  ns.Events:On(event, check)
end
ns.Events:On("MIRROR_TIMER_START", function(...) Survival:MirrorStart(...) end)
ns.Events:On("MIRROR_TIMER_STOP", function(timer)
  if timer == "BREATH" then Survival:Surfaced() end
end)
ns.Features:OnChange("survivalLowHealth", check)
ns.Features:OnChange("survivalEarlyWarning", check)

if ns.Facade.Window then ns.Facade.Window:Extend("now", function() return Survival:Sections() end) end

ns.Facade:Register("Survival", Survival)
ns.Boot:Step("Features\\Survival\\Service.lua")
