-- The two combat setup confirms (Display/Dialog.lua): "Set up your combat buttons?" with the macros, bar slots and
-- mouse buttons it will change, and "Turn on the loot settings?". Each shows what Setup.lua hands it and calls
-- onAnswer(true) on the confirm button, onAnswer(false) on "Not now"; it changes nothing itself.
local _, ns = ...

local Confirm = {}

local function dialog(key, name, title, yes)
  if Confirm[key] then return Confirm[key] end
  local d = ns.Dialog.New(name, title, 460)
  -- A failure in the answer is caught here, like every Tauracle handler, never left to the game's error handler.
  local answer = ns.ClientApi.Protect(name, function(yes)
    d:Hide()
    if d.onAnswer then d.onAnswer(yes) end
  end)
  d.body = d:Text("")
  d:Text("Nothing changes in combat.")
  d:Button(yes, function() answer(true) end)
  d:Button("Not now", function() answer(false) end)
  Confirm[key] = d
  return d
end

local function show(d, text, onAnswer)
  d.body:SetText(text)
  d.onAnswer = onAnswer
  d:Show()
end

--- Lists the offer (Setup.lua's Offer model) and asks.
function Confirm:ShowSetup(text, onAnswer)
  local d = dialog("setup", "TauracleCombatSetup", "Set up your combat buttons?", "Set up")
  self.body = d.body
  show(d, text, onAnswer)
end

function Confirm:ShowLoot(text, onAnswer)
  show(dialog("loot", "TauracleLootSettings", "Turn on the loot settings?", "Turn on"), text, onAnswer)
end

--- Brings the confirm that is open to the front.
function Confirm:Raise()
  for _, key in ipairs({ "setup", "loot" }) do
    if self[key] and self[key]:IsShown() then self[key]:Show() end
  end
end

function Confirm:IsShown()
  return (self.setup ~= nil and self.setup:IsShown()) or (self.loot ~= nil and self.loot:IsShown())
end

ns.CombatSetupConfirm = Confirm
ns.Boot:Step("Features\\CombatSetup\\Confirm.lua")
