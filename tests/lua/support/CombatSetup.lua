local _, ns = ...
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
local real = {
  CreateMacro = api.CreateMacro,
  EditMacro = api.EditMacro,
  PlaceMacro = api.PlaceMacro,
  SetBinding = api.SetBinding,
  ClearBinding = api.ClearBinding,
  DeleteMacro = api.DeleteMacro,
  MoveAction = api.MoveAction,
  ClearAction = api.ClearAction,
  SaveBindings = api.SaveBindings,
  SetCVar = api.SetCVar,
  InCombat = api.InCombat,
  PlaceSaved = api.PlaceSaved,
  HasAction = api.HasAction,
}

local game = {}
local function reset()
  for k in pairs(game) do
    game[k] = nil
  end
  for k, v in pairs({
    macros = {},
    icons = {},
    free = 18,
    slots = {},
    bindings = {},
    cvars = { autoLootDefault = "0", SoftTargetInteract = "1" },
    known = { [1082] = true, [5221] = true, [1079] = true, [768] = true },
    level = 22,
    inCombat = false,
    writes = 0,
    saved = 0,
    accountBindings = true,
  }) do
    game[k] = v
  end
end
reset()
local NAMES = {
  [1082] = "Claw",
  [5221] = "Shred",
  [1079] = "Rip",
  [768] = "Cat Form",
  [1850] = "Dash",
  [1328618] = "Ferocious Bite",
  [1822] = "Rake",
  [6603] = "Attack",
  [5176] = "Wrath",
}

api.Now = function() return 1 end
api.After = function(_, fn) fn() end
api.InCombat = function() return game.inCombat end
api.PlayerLevel = function() return game.level end
api.PlayerClassId = function() return 11 end
api.PlayerClass = function() return "DRUID" end
api.KnowsSpell = function(id) return game.known[id] == true end
api.SpellName = function(id) return NAMES[id] end
api.FormIndex = function(id) return id == 768 and 2 or nil end
api.Macros = function()
  local list = {}
  for name, body in pairs(game.macros) do
    list[#list + 1] = { name = name, body = body }
  end
  return { list = list, free = game.free }
end
local function write() game.writes = game.writes + 1 end
api.CreateMacro = function(name, body, icon)
  if game.inCombat or game.free < 1 then return false end
  write()
  game.macros[name], game.icons[name], game.free = body, icon, game.free - 1
  return true
end
api.EditMacro = function(name, body, icon)
  if game.inCombat or not game.macros[name] then return false end
  write()
  game.macros[name] = body
  if icon then game.icons[name] = icon end
  return true
end
api.RenameMacro = function(name, newName)
  if game.inCombat or not game.macros[name] or game.macros[newName] then return false end
  write()
  game.macros[newName], game.macros[name] = game.macros[name], nil
  game.icons[newName], game.icons[name] = game.icons[name], nil
  for slot, what in pairs(game.slots) do
    if what == name then game.slots[slot] = newName end
  end
  return true
end
api.DeleteMacro = function(name)
  if game.inCombat or not game.macros[name] then return false end
  write()
  game.macros[name], game.free = nil, game.free + 1
  for slot, what in pairs(game.slots) do
    if what == name then game.slots[slot] = nil end
  end
  return true
end
api.ActionAt = function(slot)
  local what = game.slots[slot]
  if not what then return nil end
  return { kind = game.macros[what] and "macro" or "spell", name = what }
end
api.MoveAction = function(from, to)
  if game.inCombat or game.slots[to] or not game.slots[from] then return false end
  write()
  game.slots[to], game.slots[from] = game.slots[from], nil
  return true
end
api.ClearAction = function(slot)
  if game.inCombat then return false end
  write()
  game.slots[slot] = nil
  return true
end
api.PlaceMacro = function(name, slot)
  if game.inCombat or game.slots[slot] then return false end
  write()
  game.slots[slot] = name
  return true
end
api.BagConsumables = function() return game.bags or {} end
api.ItemIcon = function(id) return (game.itemIcons or {})[id] or 134400 end
api.SpellIcon = function(id) return (game.spellIcons or {})[id] end
api.PlayerHealth = function()
  if game.healthHidden then return nil, nil, true end
  return game.health or 50, 100, false
end
api.PlayerMana = function() return game.mana or 50, game.maxMana or 100, false end
api.BindingAction = function(key) return game.bindings[key] or "" end
api.BindingKeys = function(command)
  local keys = {}
  for key, what in pairs(game.bindings) do
    if what == command then keys[#keys + 1] = key end
  end
  table.sort(keys)
  return keys
end
api.ClearBinding = function(key)
  if game.inCombat then return false end
  write()
  game.bindings[key] = nil
  return true
end
api.AccountBindings = function() return game.accountBindings end
api.SetBinding = function(key, command)
  if game.inCombat then return false end
  write()
  game.bindings[key] = command
  return true
end
api.SaveBindings = function()
  if game.inCombat then return false end
  game.saved = game.saved + 1
  return true
end
api.GetCVar = function(name) return game.cvars[name] end
api.SetCVar = function(name, value)
  if game.inCombat then return false end
  write()
  game.cvars[name] = value
  return true
end

local function fake()
  local object = { shown = false, scripts = {} }
  object.SetText = function(self, text) self.text = text end
  object.Show = function(self) self.shown = true end
  object.Hide = function(self) self.shown = false end
  object.IsShown = function(self) return self.shown end
  object.SetScript = function(self, name, fn) self.scripts[name] = fn end
  object.CreateFontString = function() return fake() end
  return setmetatable(object, {
    __index = function()
      return function() end
    end,
  })
end
local buttons, frames = {}, {}
api.CreateFrame = function(kind, name, parent)
  local frame = fake()
  frame.parent = parent
  if kind == "Button" then buttons[#buttons + 1] = frame end
  if name then frames[name] = frame end
  return frame
end
api.Global = function() return fake() end

local MACROS = {
  {
    name = "TAUR_Builder",
    role = "builder",
    learnedAt = 20,
    bar = 1,
    pages = { "caster", "cat", "prowl" },
    body = "#showtooltip\n/startattack\n/cast [stealth] {5221}; {1082}",
  },
  {
    name = "TAUR_Finisher",
    role = "finisher",
    learnedAt = 20,
    bar = 2,
    key = "BUTTON5",
    body = "#showtooltip\n/startattack\n/cast {1079}",
  },
  {
    name = "TAUR_Bite",
    role = "finisher",
    learnedAt = 24,
    bar = 3,
    body = "#showtooltip\n/startattack\n/cast {1328618}",
  },
  {
    name = "TAUR_CatDash",
    role = "utility",
    learnedAt = 26,
    icon = "Ability_Druid_Dash",
    body = "/cast [noform:{form:768}] !{768}\n/cast [form:{form:768}] {1850}",
  },
}
local function usePlan(macros, buffs)
  ns.Plan:Use({ sourcePriority = {}, macros = macros or MACROS, buffs = buffs, comboPoints = { finisherAt = 5 } })
end
local function withMacro(extra) return { MACROS[1], MACROS[2], MACROS[3], MACROS[4], extra } end
local PANIC = {
  name = "TAUR_Panic",
  role = "utility",
  learnedAt = 1,
  bar = false,
  key = "BUTTON5",
  icon = "INV_Potion_54",
  doneIcon = "INV_Misc_Coin_02",
  body = "/use [mod:shift] {?mpotion:3385|2455}\n/use [nomod:shift] {?hpotion:929|858|118}",
}
local HEAL = { id = 118, name = "Minor Healing Potion", minLevel = 1, text = "Use: Restores 70 to 90 health." }
local MANA = { id = 2455, name = "Minor Mana Potion", minLevel = 1, text = "Use: Restores 140 to 180 mana." }
usePlan()
TauracleJournal, TauracleCharacter = nil, { wizardDone = true, spec = 2 }
ns.Journal:Init()
local function last(kind)
  for i = #TauracleJournal.entries, 1, -1 do
    local e = TauracleJournal.entries[i]
    if e.kind == kind then return e end
  end
end
local function countOf(kind)
  local n = 0
  for _, e in ipairs(TauracleJournal.entries) do
    if e.kind == kind then n = n + 1 end
  end
  return n
end
local function setupDialog() return frames.TauracleCombatSetup end
local function lootDialog() return frames.TauracleLootSettings end
local function click(dialogName, which)
  for _, b in ipairs(buttons) do
    if b.parent == frames[dialogName] and b.text == which then return b.scripts.OnClick() end
  end
  error("no button " .. which .. " on " .. dialogName)
end
local function confirmSetup()
  click("TauracleCombatSetup", "Set up")
  lootDialog():Hide()
end
local function hideDialogs()
  setupDialog():Hide()
  lootDialog():Hide()
end
local function text() return ns.CombatSetupConfirm.body.text end
local function has(body, line) return string.find(body, line, 1, true) ~= nil end

ns.TestCombatSetup = {
  real = real,
  game = game,
  reset = reset,
  write = write,
  MACROS = MACROS,
  usePlan = usePlan,
  withMacro = withMacro,
  PANIC = PANIC,
  HEAL = HEAL,
  MANA = MANA,
  last = last,
  countOf = countOf,
  setupDialog = setupDialog,
  lootDialog = lootDialog,
  click = click,
  confirmSetup = confirmSetup,
  hideDialogs = hideDialogs,
  text = text,
  has = has,
}
