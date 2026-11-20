-- Combat setup slice, the game side (AC23): after the wizard, it offers the plan's TAUR_ macros, the bar slots the
-- plan gives them (Service.lua Layout) and their mouse buttons (BUTTON3 Interact), in one confirm, then the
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

-- TAUR_EatDrink eats only while health is below this share and drinks only while mana is: macro conditions cannot
-- read either, so the body is rewritten as they change (SyncVitals).
local HIGH = 0.95
-- Forever hides the player's health from Lua out of combat too (its health-probe journal entries say secret). Then
-- health counts as full once it has held still this many seconds: below full it regenerates, and each change is a
-- UNIT_HEALTH event (the same for mana and UNIT_POWER_UPDATE, which also waits out the five seconds after a cast).
local QUIET = 8
local changedAt = {}

local function still(kind)
  return changedAt[kind] == nil or api.Now() - changedAt[kind] >= QUIET
end

-- Which of food and drink there is no need for now: health or mana at HIGH or more, or no mana at all (drink); a
-- value the game hides counts as full once it holds still (QUIET). `path` says which way each was decided.
local function sated()
  local health, maxHealth, healthHidden = api.PlayerHealth()
  local mana, maxMana, manaHidden = api.PlayerMana()
  local s, path = {}, {}
  if not healthHidden and health and maxHealth and maxHealth > 0 then
    s.food, path.health = health >= HIGH * maxHealth, "read"
  else
    s.food, path.health = still("health"), "events"
  end
  if not manaHidden and mana and maxMana then
    s.drink, path.mana = maxMana <= 0 or mana >= HIGH * maxMana, "read"
  else
    s.drink, path.mana = still("mana"), "events"
  end
  return s, path
end

-- The plan's buffs as TAUR_Buff's {buff} resolves them: { line, why } (Service.lua NextBuff).
local function nextBuff()
  local line, why = CS.NextBuff(ns.Plan:Get().buffs, { known = api.KnownSpell, spellName = api.SpellName,
    units = api.BuffUnits, hasAura = api.UnitHasAura })
  return { line = line, why = why }
end

local function env()
  return { level = api.PlayerLevel() or 1, known = api.KnownSpell, spellName = api.SpellName, formIndex = api.FormIndex,
    itemCount = api.ItemCount, itemName = function(id) return api.ItemName("item:" .. id) end, consumables = api.BagConsumables,
    sated = sated(), buff = nextBuff() }
end

local function join(list, fn)
  local parts = {}
  for i, item in ipairs(list) do parts[i] = fn and fn(item) or item end
  return table.concat(parts, ",")
end

--- What the plan wants now and what the game has: { wanted, skipped, current (name -> body), obsolete (Tauracle
--- macros the plan no longer names, KEPT ones aside), diff }. The obsolete ones' slots count as free: the offer
--- deletes them first.
function CS:Read()
  local planned = ns.Plan:Get().macros
  local wanted, skipped = self.Wanted(planned, env())
  local macros = api.Macros()
  local named, current, obsolete = {}, {}, {}
  for _, m in ipairs(planned or {}) do
    named[m.name] = true
    if m.was then named[m.was] = true end
  end
  for _, m in ipairs(macros.list) do
    if m.name and string.sub(m.name, 1, #PREFIX) == PREFIX then
      current[m.name] = m.body
      if not named[m.name] and not self.KEPT[m.name] then obsolete[#obsolete + 1] = m.name end
    end
  end
  table.sort(obsolete)
  return { wanted = wanted, skipped = skipped, current = current, obsolete = obsolete,
    diff = self.Diff(wanted, current, macros.free + #obsolete, state().icons) }
end

-- The bars as Layout reads them: each slot's action, each macro's slots, the spells the plan's macros cover and the
-- form pages this character has.
local function bars()
  local actions, slots = {}, {}
  for slot = 1, 120 do
    local a = api.ActionAt(slot)
    actions[slot] = a
    if a and a.kind == "macro" then
      slots[a.name] = slots[a.name] or {}
      table.insert(slots[a.name], slot)
    end
  end
  local pages = {}
  for _, f in ipairs(CS.FORM_PAGES) do
    if api.KnownSpell(f.spell) then pages[#pages + 1] = f.page end
  end
  return { actionAt = function(slot) return actions[slot] end, slotsOf = function(name) return slots[name] or {} end,
    covered = CS.Covered(ns.Plan:Get().macros, api.SpellName), formPages = pages }
end

-- The macros the offer lays out: the offered plan macros, then (the whole setup) the KEPT ones that exist, each on
-- a free main-bar slot.
local function layoutFor(read, names, whole)
  local list = {}
  for _, m in ipairs(read.wanted) do
    if names[m.name] then list[#list + 1] = m end
  end
  if whole then
    for name in pairs(CS.KEPT) do
      if read.current[name] then list[#list + 1] = { name = name, bar = "free" } end
    end
  end
  return CS.Layout(list, bars())
end

-- The offer: the macros to create (and, the whole setup the first time or asked again, every wanted one), the
-- unused ones to delete, their slots and keys. editsPending: the edits wait for this confirm (a character that
-- never confirmed); after it, sync makes them.
local function offerFor(read, whole, editsPending)
  local names, list = {}, {}
  local function add(name)
    if names[name] then return end
    names[name] = true
    list[#list + 1] = name
  end
  for _, m in ipairs(read.diff.create) do add(m.name) end
  if whole then
    for _, m in ipairs(read.wanted) do if read.current[m.name] then add(m.name) end end
  end
  local isNew, isEdit = {}, {}
  for _, m in ipairs(read.diff.create) do isNew[m.name] = true end
  for _, m in ipairs(read.diff.edit) do isEdit[m.name] = true end
  -- Only a new macro, an unused one or the whole setup moves anything on the bars: else no slot is read.
  if not whole and #read.diff.create == 0 and #read.obsolete == 0 then
    return { names = names, list = list, isNew = isNew, isEdit = isEdit, obsolete = read.obsolete, whole = whole, empty = true }
  end
  local layout = layoutFor(read, names, whole)
  local bindings = CS.Bindings(read.wanted, names, whole, api.BindingAction)
  local key = table.concat({ join(list), join(bindings, function(b) return b.key .. "=" .. b.command end),
    join(read.obsolete), join(layout.places, function(p) return p.name .. "@" .. p.slot end) }, "|")
  -- Nothing to write: no new macro, no edit waiting, nothing to delete, no slot to fill or empty, no key to bind.
  local empty = #read.diff.create == 0 and not (editsPending and #read.diff.edit > 0) and #read.obsolete == 0
    and #layout.places == 0 and #layout.clears == 0 and #bindings == 0
  return { names = names, list = list, isNew = isNew, isEdit = isEdit, layout = layout, bindings = bindings,
    obsolete = read.obsolete, whole = whole, key = key, empty = empty }
end

local function bindingName(command) return (string.gsub(command, "^MACRO ", "")) end

local function setupText(offer, read)
  local lines = {}
  local macros = {}
  for i, name in ipairs(offer.list) do
    macros[i] = name .. (offer.isNew[name] and " (new)" or offer.isEdit[name] and " (updated)" or "")
  end
  if #macros > 0 then lines[#lines + 1] = "Macros: " .. table.concat(macros, ", ") end
  if #offer.obsolete > 0 then lines[#lines + 1] = "Delete unused macros: " .. table.concat(offer.obsolete, ", ") end
  local layout = offer.layout
  if #layout.places > 0 then lines[#lines + 1] = "Buttons:" end
  for _, p in ipairs(layout.places) do
    local line = "  " .. CS.SlotLabel(p.slot) .. ": " .. (p.was or "empty") .. " -> " .. p.name
    if p.move then line = line .. " (" .. p.was .. " moves to " .. CS.SlotLabel(p.move) .. ")" end
    if p.drop then line = line .. " (" .. p.name .. " does what " .. p.was .. " did)" end
    lines[#lines + 1] = line
  end
  for _, c in ipairs(layout.clears) do lines[#lines + 1] = "  " .. CS.SlotLabel(c.slot) .. ": " .. c.name .. " -> empty" end
  for _, u in ipairs(layout.unplaced) do
    lines[#lines + 1] = u.slot and string.format("Not placed: %s (%s holds %s and the other bars have no empty slot)", u.name,
      CS.SlotLabel(u.slot), u.was) or ("No empty bar slot for: " .. u.name)
  end
  if #read.diff.full > 0 then lines[#lines + 1] = "No free character macro slot for: " .. table.concat(read.diff.full, ", ") end
  if #offer.bindings > 0 then lines[#lines + 1] = "Mouse buttons:" end
  for _, b in ipairs(offer.bindings) do
    lines[#lines + 1] = "  " .. CS.KeyLabel(b.key) .. ": " .. b.label .. (b.was ~= "" and (" (was " .. bindingName(b.was) .. ")") or "")
  end
  if #offer.bindings > 0 and api.AccountBindings() then
    lines[#lines + 1] = "Your key bindings are account-wide: the mouse buttons change on every character."
  end
  return table.concat(lines, "\n")
end

-- A macro's icon is set with its body; the icon given is kept so a changed icon is written once.
local function remember(m)
  if not m.icon then return end
  local s = state()
  s.icons = s.icons or {}
  s.icons[m.name] = m.icon
end

-- A plan macro's former name (`was`) is renamed to its name in place, so its bar slots stay; the read before the
-- rename counts the former one as planned, never as unused.
local function renameFormer()
  local current = {}
  for _, m in ipairs(api.Macros().list) do if m.name then current[m.name] = true end end
  for _, m in ipairs(ns.Plan:Get().macros or {}) do
    if m.was and current[m.was] and not current[m.name] and api.RenameMacro(m.was, m.name) then
      local icons = state().icons
      if icons then icons[m.name], icons[m.was] = icons[m.was], nil end
    end
  end
end

-- Any sync forgets the vitals SyncVitals last wrote for, so its next one reads the macros again.
-- Returns the count and the names ("A,B") of the macros edited.
local function applyEdits(read)
  CS.vitalsKey = nil
  local edited = {}
  for _, m in ipairs(read.diff.edit) do
    if api.EditMacro(m.name, m.body, m.icon) then
      edited[#edited + 1] = m.name
      remember(m)
    end
  end
  return #edited, table.concat(edited, ",")
end

local function skippedText(read) return join(read.skipped, function(s) return s.name .. ":" .. s.reason end) end

--- Writes what the offer listed, read again now (the queue may run after the click): deletes the unused macros,
--- edits, new macros, the slots (moving what they held), the listed keys. Returns the journal entry.
function CS:Apply(offer)
  renameFormer()
  local deleted = {}
  for _, name in ipairs(offer.obsolete) do
    if api.DeleteMacro(name) then deleted[#deleted + 1] = name end
  end
  local read = self:Read()
  local edits = applyEdits(read)
  local created = {}
  for _, m in ipairs(read.diff.create) do
    if offer.names[m.name] and api.CreateMacro(m.name, m.body, m.icon) then
      created[#created + 1] = m.name
      read.current[m.name] = m.body
      remember(m)
    end
  end
  local layout = layoutFor(read, offer.names, offer.whole)
  for _, c in ipairs(layout.clears) do api.ClearAction(c.slot) end
  local placed, moved = {}, {}
  for _, p in ipairs(layout.places) do
    local ok = true
    if read.current[p.name] == nil then
      ok = false
    elseif p.move then
      ok = api.MoveAction(p.slot, p.move)
      if ok then moved[#moved + 1] = p.slot .. ">" .. p.move end
    elseif p.drop then
      ok = api.ClearAction(p.slot)
    end
    if ok and api.PlaceMacro(p.name, p.slot) then placed[#placed + 1] = p.name .. "@" .. p.slot end
  end
  local bound = {}
  for _, b in ipairs(offer.bindings) do
    local macro = string.match(b.command, "^MACRO (.+)$")
    if (not macro or read.current[macro] ~= nil) and api.SetBinding(b.key, b.command) then
      bound[#bound + 1] = b.key .. "=" .. b.command
    end
  end
  if #bound > 0 then api.SaveBindings() end
  local s = state()
  s.confirmed, s.declined = true, nil
  return { subject = "setup", data = {
    created = join(created), edits = edits, placed = table.concat(placed, ","), moved = table.concat(moved, ","),
    deleted = join(deleted), bindings = table.concat(bound, ","), skipped = skippedText(read), full = join(read.diff.full),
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
    if s.confirmed then renameFormer() end
    local read = CS:Read()
    if s.confirmed then
      local edits, edited = applyEdits(read)
      if reason == "login" or edits > 0 then
        ns.Journal:Append("combat-setup", "sync", { edits = edits, edited = edited, pending = join(read.diff.create, function(m) return m.name end), skipped = skippedText(read) })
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

--- Rewrites the confirmed macros whose body follows health and mana (TAUR_EatDrink) or who lacks a buff (TAUR_Buff),
--- out of combat only: a change in combat waits for the next change, or for combat's end. Reads the macros only when
--- what is needed (food, drink, the next buff) changed since the last sync. The journal entry says how health and
--- mana were read (sated's path).
function CS:SyncVitals()
  if not ns.Features:IsOn("combatSetup") or api.InCombat() or not state().confirmed then return end
  local s, path = sated()
  local buff = nextBuff()
  local key = table.concat({ tostring(s.food), tostring(s.drink), tostring(buff.line), tostring(buff.why) }, ",")
  if key == self.vitalsKey then return end
  local edits, edited = applyEdits(self:Read())
  self.vitalsKey = key
  if edits > 0 then ns.Journal:Append("combat-setup", "vitals", { edits = edits, edited = edited, health = path.health, mana = path.mana }) end
end

--- The Options and Tools "Set up combat again": closes the game's settings window (a failure there cannot stop
--- the offer), then offers the whole setup.
function CS:Again()
  api.Protect("CombatSetupClose", function() api.CloseOptions() end)()
  CS:Offer("again")
end

-- The login sync runs once the game has loaded the macros (UPDATE_MACROS) and the spellbook (SPELLS_CHANGED) after
-- a login or reload, so no body compares different only because its text or a spell name is not there yet; at most
-- LOGIN_WAIT seconds after entering the world when an event never comes.
local LOGIN_WAIT = 15
local login = { pending = false, macros = false, spells = false }
local function loginSync()
  if not login.pending then return end
  login.pending = false
  CS:Offer("login")
end
local function loaded(what)
  login[what] = true
  if login.pending and login.macros and login.spells then api.After(1, loginSync) end
end
ns.Events:On("PLAYER_ENTERING_WORLD", function(isLogin, isReload)
  if not (isLogin or isReload) then return end
  login.pending, login.macros, login.spells = true, false, false
  api.After(LOGIN_WAIT, loginSync)
end)
ns.Events:On("UPDATE_MACROS", function() loaded("macros") end)
ns.Events:On("SPELLS_CHANGED", function() loaded("spells") end)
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
-- Health and mana: one sync a second after a change (energy and rage aside), one when combat ends, and one when a
-- changed value has held still QUIET seconds (the way a hidden one counts as full).
local vitalsQueued, quietQueued = false, false
local function queueVitals()
  if vitalsQueued then return end
  vitalsQueued = true
  api.After(1, function()
    vitalsQueued = false
    CS:SyncVitals()
  end)
end
-- When the first changed value will have held still QUIET seconds, or nil.
local function quietAt()
  local at
  for _, kind in ipairs({ "health", "mana" }) do
    if not still(kind) and (not at or changedAt[kind] + QUIET < at) then at = changedAt[kind] + QUIET end
  end
  return at
end
local function queueQuiet(after)
  local at = quietAt()
  if quietQueued or not at or (after and at <= after) then return end
  quietQueued = true
  api.After(math.max(1, at - api.Now()), function()
    quietQueued = false
    CS:SyncVitals()
    queueQuiet(at)
  end)
end
local function changed(kind)
  changedAt[kind] = api.Now()
  queueVitals()
  queueQuiet()
end
ns.Events:On("UNIT_HEALTH", function(unit) if unit == "player" then changed("health") end end)
ns.Events:On("UNIT_POWER_UPDATE", function(unit, powerType) if unit == "player" and powerType == "MANA" then changed("mana") end end)
ns.Events:On("PLAYER_REGEN_ENABLED", queueVitals)
-- Who lacks a buff: one sync a second after a change on you, your party or your target, or in who they are.
local BUFF_UNITS = { player = true, party1 = true, party2 = true, party3 = true, party4 = true, target = true }
ns.Events:On("UNIT_AURA", function(unit) if BUFF_UNITS[unit] then queueVitals() end end)
ns.Events:On("GROUP_ROSTER_UPDATE", queueVitals)
ns.Events:On("PLAYER_TARGET_CHANGED", queueVitals)

ns.Boot:Step("Features\\CombatSetup\\Setup.lua")
