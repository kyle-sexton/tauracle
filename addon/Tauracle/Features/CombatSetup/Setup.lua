-- Combat setup slice, the game side (AC23): after the wizard, it offers the plan's TAUR_ macros, empty bar slots
-- for them and the mouse buttons (BUTTON4 builder, BUTTON5 finisher, BUTTON3 Interact) in one confirm, then the
-- loot settings in a second. Nothing is written before the click, and every write runs out of combat through
-- CombatQueue (ClientApi refuses it in combat as well). After the first confirm, Tauracle keeps its own macros'
-- bodies current at each login, level, learned spell and bag change; a macro a newly learned spell or a new item allows
-- waits for the same confirm.
local _, ns = ...

local api = ns.ClientApi
local CS = ns.Facade.CombatSetup

local PREFIX = "TAUR_"

local function state()
  local c = ns.Plan:Character()
  if type(c.combatSetup) ~= "table" then c.combatSetup = {} end
  return c.combatSetup
end

local function env()
  return { level = api.PlayerLevel() or 1, known = api.KnownSpell, spellName = api.SpellName, formIndex = api.FormIndex,
    itemCount = api.ItemCount, itemName = function(id) return api.ItemName("item:" .. id) end }
end

local function join(list, fn)
  local parts = {}
  for i, item in ipairs(list) do parts[i] = fn and fn(item) or item end
  return table.concat(parts, ",")
end

--- What the plan wants now and what the game has: { wanted, skipped, current (name -> body), diff }.
function CS:Read()
  local wanted, skipped = self.Wanted(ns.Plan:Get().macros, env())
  local macros = api.Macros()
  local current = {}
  for _, m in ipairs(macros.list) do
    if m.name and string.sub(m.name, 1, #PREFIX) == PREFIX then current[m.name] = m.body end
  end
  return { wanted = wanted, skipped = skipped, current = current, diff = self.Diff(wanted, current, macros.free) }
end

local function exists(read, name, created)
  return read.current[name] ~= nil or (created and created[name])
end

-- Empty slots for the offered macros that are not on a bar yet.
local function placementsFor(list, isMacro)
  local onBars, names = api.PlacedMacros(), {}
  for _, name in ipairs(list) do
    if isMacro(name) and not onBars[name] then names[#names + 1] = name end
  end
  return CS.Slots(names, function(slot) return not api.HasAction(slot) end)
end

-- The offer: the macros to create (and, the first time or asked again, every wanted one), their slots and keys.
-- editsPending: the edits wait for this confirm (a character that never confirmed); after it, sync makes them.
local function offerFor(read, first, editsPending)
  local names, list = {}, {}
  local function add(name)
    if names[name] then return end
    names[name] = true
    list[#list + 1] = name
  end
  for _, m in ipairs(read.diff.create) do add(m.name) end
  if first then
    for _, m in ipairs(read.wanted) do if read.current[m.name] then add(m.name) end end
  end
  local isNew = {}
  for _, m in ipairs(read.diff.create) do isNew[m.name] = true end
  local placements, unplaced = placementsFor(list, function(name) return names[name] end)
  local bindings = CS.Bindings(read.wanted, names, first, api.BindingAction)
  local key = join(list) .. "|" .. join(bindings, function(b) return b.key .. "=" .. b.command end)
  -- Nothing to write: no new macro, no edit waiting, no slot to fill, no key to bind.
  local empty = #read.diff.create == 0 and not (editsPending and #read.diff.edit > 0) and #placements == 0 and #bindings == 0
  return { names = names, list = list, isNew = isNew, placements = placements, unplaced = unplaced, bindings = bindings,
    key = key, empty = empty }
end

local function setupText(offer, read)
  local lines = {}
  local macros = {}
  for i, name in ipairs(offer.list) do macros[i] = name .. (offer.isNew[name] and " (new)" or "") end
  if #macros > 0 then lines[#lines + 1] = "Macros: " .. table.concat(macros, ", ") end
  for _, p in ipairs(offer.placements) do lines[#lines + 1] = "  " .. p.name .. " on bar slot " .. p.slot end
  if #offer.unplaced > 0 then lines[#lines + 1] = "No empty bar slot for: " .. table.concat(offer.unplaced, ", ") end
  if #read.diff.full > 0 then lines[#lines + 1] = "No free character macro slot for: " .. table.concat(read.diff.full, ", ") end
  if #offer.bindings > 0 then lines[#lines + 1] = "Mouse buttons:" end
  for _, b in ipairs(offer.bindings) do
    lines[#lines + 1] = "  " .. b.key .. ": " .. b.label .. (b.was ~= "" and (" (now " .. b.was .. ")") or "")
  end
  if #offer.bindings > 0 and api.AccountBindings() then
    lines[#lines + 1] = "Your key bindings are account-wide: the mouse buttons change on every character."
  end
  return table.concat(lines, "\n")
end

local function applyEdits(read)
  local edits = 0
  for _, m in ipairs(read.diff.edit) do
    if api.EditMacro(m.name, m.body) then edits = edits + 1 end
  end
  return edits
end

local function skippedText(read) return join(read.skipped, function(s) return s.name .. ":" .. s.reason end) end

--- Writes what the offer listed, read again now (the queue may run after the click): edits, new macros, empty
--- slots, the listed keys. Returns the journal entry.
function CS:Apply(offer)
  local read = self:Read()
  local edits = applyEdits(read)
  local created, createdSet = {}, {}
  for _, m in ipairs(read.diff.create) do
    if offer.names[m.name] and api.CreateMacro(m.name, m.body) then
      created[#created + 1] = m.name
      createdSet[m.name] = true
    end
  end
  local placed = {}
  local placements = placementsFor(offer.list, function(name) return exists(read, name, createdSet) end)
  for _, p in ipairs(placements) do
    if api.PlaceMacro(p.name, p.slot) then placed[#placed + 1] = p.name .. "@" .. p.slot end
  end
  local bound = {}
  for _, b in ipairs(offer.bindings) do
    local macro = string.match(b.command, "^MACRO (.+)$")
    if (not macro or exists(read, macro, createdSet)) and api.SetBinding(b.key, b.command) then
      bound[#bound + 1] = b.key .. "=" .. b.command
    end
  end
  if #bound > 0 then api.SaveBindings() end
  local s = state()
  s.confirmed, s.declined = true, nil
  return { subject = "setup", data = {
    created = join(created), edits = edits, placed = table.concat(placed, ","), bindings = table.concat(bound, ","),
    skipped = skippedText(read), full = join(read.diff.full),
  } }
end

local function lootText(changes)
  local lines = {}
  for _, c in ipairs(changes) do
    local what = c.name == "autoLootDefault" and "Auto loot on" or "Interact key on mouse and keyboard"
    lines[#lines + 1] = string.format("%s (%s %s, now %s)", what, c.name, c.value, tostring(c.was))
  end
  return table.concat(lines, "\n")
end

-- After the setup answer: offers the loot settings when they are still undecided, then journals the entry with
-- the loot settings as they are.
local function finish(entry)
  local s = state()
  local function journal()
    if not entry then return end
    entry.data.autoLootDefault = api.GetCVar("autoLootDefault")
    entry.data.SoftTargetInteract = api.GetCVar("SoftTargetInteract")
    ns.Journal:Append("combat-setup", entry.subject, entry.data)
  end
  local changes = CS.LootChanges(api.GetCVar)
  if not ns.Features:IsOn("lootSettings") or s.loot ~= nil or #changes == 0 then return journal() end
  ns.CombatSetupConfirm:ShowLoot(lootText(changes), function(yes)
    s.loot = yes and "yes" or "no"
    entry = entry or { subject = "loot", data = {} }
    if not yes then return journal() end
    ns.CombatQueue:Run(function()
      for _, c in ipairs(CS.LootChanges(api.GetCVar)) do api.SetCVar(c.name, c.value) end
      journal()
    end)
  end)
end

-- "Set up combat again" always answers: the confirm, or a line in the window's Tools tab saying why there is none.
local function tell(reason, line)
  if reason ~= "again" then return end
  local window = ns.Facade.Window
  if window then ns.ClientApi.Protect("CombatSetupReport", function() window:Report("tools", "Combat setup", { line }) end)() end
end

--- Keeps Tauracle's macros current and offers what is new, out of combat. reason: "login" journals the sync;
--- "again" (Options, the Tools tab) offers the whole setup once more, every macro, slot and key that differs,
--- loot settings included.
function CS:Offer(reason)
  if not ns.Features:IsOn("combatSetup") then return tell(reason, "Combat setup is off: turn it on in Settings, Combat.") end
  if not ns.Plan:WizardDone() then return tell(reason, "Finish the Tauracle setup first (/taur setup).") end
  ns.CombatQueue:Run(function()
    if not ns.Features:IsOn("combatSetup") then return end
    if ns.CombatSetupConfirm:IsShown() then return ns.CombatSetupConfirm:Raise() end
    local s = state()
    if reason == "again" then s.declined, s.loot = nil, nil end
    local read = CS:Read()
    if s.confirmed then
      local edits = applyEdits(read)
      if reason == "login" or edits > 0 then
        ns.Journal:Append("combat-setup", "sync", { edits = edits, pending = join(read.diff.create, function(m) return m.name end), skipped = skippedText(read) })
      end
    end
    local offer = offerFor(read, reason == "again" or not s.confirmed, not s.confirmed)
    if offer.empty or offer.key == s.declined then
      tell(reason, "Combat setup is up to date.")
      return finish(nil)
    end
    ns.CombatSetupConfirm:ShowSetup(setupText(offer, read), function(yes)
      if yes then
        ns.CombatQueue:Run(function() finish(CS:Apply(offer)) end)
      else
        s.declined = offer.key
        finish({ subject = "declined", data = { offered = join(offer.list) } })
      end
    end)
  end)
end

--- The Options and Tools "Set up combat again": closes the game's settings window (a failure there cannot stop
--- the offer), then offers the whole setup.
function CS:Again()
  api.Protect("CombatSetupClose", function() api.CloseOptions() end)()
  CS:Offer("again")
end

ns.Events:On("PLAYER_ENTERING_WORLD", function(isLogin, isReload)
  if isLogin or isReload then api.After(3, function() CS:Offer("login") end) end
end)
ns.Events:On("LEARNED_SPELL_IN_SKILL_LINE", function() CS:Offer("learned") end)
ns.Events:On("PLAYER_LEVEL_UP", function() CS:Offer("level") end)
-- The potion, bandage and food a macro names follow the bags: one sync a second after a burst of bag changes.
local bagsQueued = false
ns.Events:On("BAG_UPDATE_DELAYED", function()
  if bagsQueued then return end
  bagsQueued = true
  api.After(1, function()
    bagsQueued = false
    CS:Offer("bags")
  end)
end)
ns.Features:OnChange("combatSetup", function() CS:Offer("switch") end)

ns.Boot:Step("Features\\CombatSetup\\Setup.lua")
