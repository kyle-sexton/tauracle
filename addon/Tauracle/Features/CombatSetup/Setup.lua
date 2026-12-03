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

-- The plan's buffs as TAUR_Buff's {buff} resolves them: { line, why, id } (Service.lua NextBuff).
local function nextBuff()
  local line, why, id = CS.NextBuff(ns.Plan:Get().buffs, { known = api.KnownSpell, spellName = api.SpellName,
    units = api.BuffUnits, hasAura = api.UnitHasAura })
  return { line = line, why = why, id = id }
end

-- The health (food) and mana (drink) missing, each nil while the game hides it (Forever does, out of combat too).
local function missing()
  local health, maxHealth, healthHidden = api.PlayerHealth()
  local mana, maxMana, manaHidden = api.PlayerMana()
  return { food = not healthHidden and health and maxHealth and math.max(0, maxHealth - health) or nil,
    drink = not manaHidden and mana and maxMana and maxMana > 0 and math.max(0, maxMana - mana) or nil }
end

-- The vendored food and drink lists (Questie's townsfolk lists), the last resort for telling food from drink.
local function supplies() return ns.QuestiePolicy and ns.QuestiePolicy.supplies end

local function env()
  return { level = api.PlayerLevel() or 1, known = api.KnownSpell, spellName = api.SpellName, formIndex = api.FormIndex,
    itemCount = api.ItemCount, itemName = function(id) return api.ItemName("item:" .. id) end, itemIcon = api.ItemIcon,
    spellIcon = api.SpellIcon, consumables = api.BagConsumables,
    sated = sated(), buff = nextBuff(), missing = missing(), supplies = supplies() }
end

-- What TAUR_EatDrink would eat and drink now, whatever health and mana are: { food, drink } of { name, restore }
-- (Service.lua Choose over the plan's ids and the vendored lists), and the missing amounts it chose by.
local function picks()
  local body, out, need = "", {}, missing()
  for _, m in ipairs(ns.Plan:Get().macros or {}) do if m.name == "TAUR_EatDrink" then body = m.body or "" end end
  local items, list = api.BagConsumables(), supplies() or {}
  for _, kind in ipairs({ "food", "drink" }) do
    local item, restore = CS.Choose(kind, CS.IdSet(string.match(body, kind .. ":([%d|]+)"), list[kind]), items,
      api.PlayerLevel() or 1, need[kind])
    out[kind] = item and { name = item.name, restore = restore }
  end
  return out, need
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

-- The slots the bar layout gives the plan's macros (name -> { slot }), none without its roles.
local function allowed()
  local layout, roles = ns.Facade.BarLayout, ns.GeneratedPlan and ns.GeneratedPlan.barRoles
  if not (layout and roles) then return {} end
  return layout.MacroSlots(roles, api.PlayerClass(), ns.Plan:Get().macros or {}, api.KnownSpell)
end

-- A slot's label, with this character's class pages from the plan's bar roles ("Battle Stance bar 1").
local function slotLabel(slot)
  return CS.SlotLabel(slot, CS.ClassPages(ns.GeneratedPlan and ns.GeneratedPlan.barRoles, api.PlayerClass()))
end

-- The bars as Layout reads them: each slot's action, each macro's slots, the form pages this character has and the
-- slots the bar layout gives each macro.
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
    formPages = pages, allowed = allowed() }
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

local function keyOf(m) return CS.KeyOf(m, ns.Settings) end

-- The key Tauracle last bound each macro to (name -> key). A character set up before it was kept counts each macro
-- that is on its key now as bound there by Tauracle.
local function boundKeys(read)
  local s = state()
  if s.bound == nil then
    s.bound = {}
    if s.confirmed then
      for _, m in ipairs(read.wanted) do
        local key = keyOf(m)
        if key and api.BindingAction(key) == "MACRO " .. m.name then s.bound[m.name] = key end
      end
    end
  end
  return s.bound
end

-- The offer: the macros to create (and, the whole setup the first time or asked again, every wanted one), the
-- unused ones to delete, their slots and keys (with `keys`, a key setting changed: every macro's key).
-- editsPending: the edits wait for this confirm (a character that never confirmed); after it, sync makes them.
local function offerFor(read, whole, editsPending, keys)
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
  if not whole and not keys and #read.diff.create == 0 and #read.obsolete == 0 then
    return { names = names, list = list, isNew = isNew, isEdit = isEdit, obsolete = read.obsolete, whole = whole, empty = true }
  end
  local layout = layoutFor(read, names, whole)
  local bindNames = names
  if keys then
    bindNames = {}
    for _, m in ipairs(read.wanted) do bindNames[m.name] = names[m.name] or read.current[m.name] ~= nil end
  end
  local bindings = CS.Bindings(read.wanted, bindNames, whole, api.BindingAction,
    { keyOf = keyOf, bound = boundKeys(read), keysOf = api.BindingKeys })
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
  if #layout.places + #layout.clears > 0 then lines[#lines + 1] = "Buttons:" end
  for _, p in ipairs(layout.places) do
    local line = "  " .. slotLabel(p.slot) .. ": " .. (p.was or "empty") .. " -> " .. p.name
    if p.move then line = line .. " (" .. p.was .. " moves to " .. slotLabel(p.move) .. ")" end
    if p.kept then
      line = line .. " (" .. p.was .. " stays on " .. slotLabel(p.kept) .. ")"
    elseif p.drop then
      line = line .. " (" .. p.name .. " does what " .. p.was .. " did)"
    end
    lines[#lines + 1] = line
  end
  for _, c in ipairs(layout.clears) do lines[#lines + 1] = "  " .. slotLabel(c.slot) .. ": " .. c.name .. " -> empty" end
  for _, u in ipairs(layout.unplaced) do
    lines[#lines + 1] = u.slot and string.format("Not placed: %s (%s holds %s and the other bars have no empty slot)", u.name,
      slotLabel(u.slot), u.was) or ("No empty bar slot for: " .. u.name)
  end
  if #read.diff.full > 0 then lines[#lines + 1] = "No free character macro slot for: " .. table.concat(read.diff.full, ", ") end
  if #offer.bindings > 0 then lines[#lines + 1] = "Mouse buttons:" end
  for _, b in ipairs(offer.bindings) do
    lines[#lines + 1] = "  " .. CS.KeyLabel(b.key) .. ": " .. (b.unbind and "nothing" or b.label)
      .. (b.was ~= "" and (" (was " .. bindingName(b.was) .. ")") or "")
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

-- The macro whose body follows health and mana, and its body as Tauracle last read or wrote it (the vitals probe).
local EAT = "TAUR_EatDrink"
local eatBody

-- Any sync forgets the vitals SyncVitals last wrote for, so its next one reads the macros again.
-- Returns the count and the names ("A,B") of the macros edited, and whether every edit took.
local function applyEdits(read)
  CS.vitalsKey = nil
  if read.current[EAT] then eatBody = read.current[EAT] end
  local edited = {}
  for _, m in ipairs(read.diff.edit) do
    if api.EditMacro(m.name, m.body, m.icon) then
      edited[#edited + 1] = m.name
      remember(m)
      if m.name == EAT then eatBody = m.body end
    end
  end
  return #edited, table.concat(edited, ","), #edited == #read.diff.edit
end

local function skippedText(read) return join(read.skipped, function(s) return s.name .. ":" .. s.reason end) end

-- Every action slot: slot -> { kind, id, name }.
local function snapshot()
  local bars = {}
  for slot = 1, 120 do
    local a = api.ActionAt(slot)
    if a then bars[slot] = { kind = a.kind, id = a.id, name = a.name } end
  end
  return bars
end

-- Whether the offer's preview showed this slot losing `was` (a drop or a clear): nothing else is cleared.
local function shown(offer, slot, was)
  local layout = offer.layout or {}
  for _, p in ipairs(layout.places or {}) do if p.drop and p.slot == slot and p.was == was then return true end end
  for _, c in ipairs(layout.clears or {}) do if c.slot == slot and c.name == was then return true end end
  return false
end

--- Writes what the offer listed, read again now (the queue may run after the click): deletes the unused macros,
--- edits, new macros, the slots (moving what they held), the listed keys. A slot is emptied only as the preview
--- showed it. The bars before and after are kept for Undo. Returns the journal entry.
function CS:Apply(offer)
  local before = snapshot()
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
  for _, c in ipairs(layout.clears) do
    if shown(offer, c.slot, c.name) then api.ClearAction(c.slot) end
  end
  local placed, moved = {}, {}
  for _, p in ipairs(layout.places) do
    local ok = true
    if read.current[p.name] == nil then
      ok = false
    elseif p.move then
      ok = api.MoveAction(p.slot, p.move)
      if ok then moved[#moved + 1] = p.slot .. ">" .. p.move end
    elseif p.drop then
      ok = shown(offer, p.slot, p.was) and api.ClearAction(p.slot)
    end
    if ok and api.PlaceMacro(p.name, p.slot) then placed[#placed + 1] = p.name .. "@" .. p.slot end
  end
  local bound, s = {}, state()
  local keys = boundKeys(read)
  local bindsBefore, bindsAfter = {}, {}
  for _, b in ipairs(offer.bindings) do
    if bindsBefore[b.key] == nil then bindsBefore[b.key] = api.BindingAction(b.key) end
  end
  for _, b in ipairs(offer.bindings) do
    if b.unbind then
      if api.ClearBinding(b.key) then
        bound[#bound + 1] = b.key .. "="
        if keys[b.macro] == b.key then keys[b.macro] = nil end
      end
    elseif (not b.macro or read.current[b.macro] ~= nil) and api.SetBinding(b.key, b.command) then
      bound[#bound + 1] = b.key .. "=" .. b.command
      if b.macro then keys[b.macro] = b.key end
    end
  end
  if #bound > 0 then api.SaveBindings() end
  for key, was in pairs(bindsBefore) do
    local now = api.BindingAction(key)
    if now ~= was then bindsAfter[key] = now else bindsBefore[key] = nil end
  end
  s.confirmed, s.declined = true, nil
  s.barsBefore, s.barsAfter = before, snapshot()
  s.bindsBefore, s.bindsAfter = bindsBefore, bindsAfter
  -- A new setup: Undo puts back only the loot settings its own loot confirm turns on (finish).
  s.lootBefore, s.lootAfter = nil, nil
  return { subject = "setup", data = {
    created = join(created), edits = edits, placed = table.concat(placed, ","), moved = table.concat(moved, ","),
    deleted = join(deleted), bindings = table.concat(bound, ","), skipped = skippedText(read), full = join(read.diff.full),
  } }
end

local LOOT_NAMES = { autoLootDefault = "Auto loot", SoftTargetInteract = "Interact key" }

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
      for _, c in ipairs(CS.LootChanges(api.GetCVar)) do
        -- Kept for Undo (saved with the character, so a /reload keeps it): each CVar that took the new value.
        if api.SetCVar(c.name, c.value) and c.was ~= nil and api.GetCVar(c.name) == c.value then
          s.lootBefore, s.lootAfter = s.lootBefore or {}, s.lootAfter or {}
          s.lootBefore[c.name], s.lootAfter[c.name] = c.was, c.value
        end
      end
      journal()
    end)
  end)
end

-- "Set up combat again" always answers: the confirm, or a line in the window's Tools tab saying why there is none.
local function report(lines)
  local window = ns.Facade.Window
  if window then ns.ClientApi.Protect("CombatSetupReport", function() window:Report("tools", "Combat setup", lines) end)() end
end
local function tell(reason, line)
  if reason == "again" then report({ line }) end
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
    local offer = offerFor(read, reason == "again" or not s.confirmed, not s.confirmed, reason == "keys")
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
-- The last SyncVitals outcome, for the probe: "edited", "same" (nothing to write), "cached" (what is needed had not
-- changed), "combat", "failed" (an edit did not take, so the next sync tries again).
local lastSync = "none"

function CS:SyncVitals()
  if not ns.Features:IsOn("combatSetup") or not state().confirmed then return end
  self:ProbeVitals()
  if api.InCombat() then
    lastSync = "combat"
    return
  end
  local s, path = sated()
  local buff = nextBuff()
  local pick = picks()
  local key = table.concat({ tostring(s.food), tostring(s.drink), tostring(buff.line), tostring(buff.why),
    tostring(pick.food and pick.food.name), tostring(pick.drink and pick.drink.name) }, ",")
  if key == self.vitalsKey then
    lastSync = "cached"
    return
  end
  local edits, edited, all = applyEdits(self:Read())
  -- A failed edit leaves the key unknown, so the next change or quiet sync writes again.
  if all then self.vitalsKey = key end
  lastSync = not all and "failed" or edits > 0 and "edited" or "same"
  if edits > 0 then ns.Journal:Append("combat-setup", "vitals", { edits = edits, edited = edited, health = path.health, mana = path.mana }) end
end

-- The vendor data (QuestieDB through the QuestSource port): a method's value, or nil while it is not loaded.
local function ask(method, ...)
  local answer = ns.Sources and ns.Sources:Ask("QuestSource", method, ...)
  return answer and answer.value, answer and answer.provenance
end

--- The Now tab's Potions section while TAUR_Panic finds no potion in the bags: which healing potion to buy and the
--- nearest vendor on this map that sells it (Service.lua BuyLine); none while the bags hold a healing or mana potion.
function CS:PotionSections()
  if not ns.Features:IsOn("combatSetup") then return {} end
  local body
  for _, m in ipairs(ns.Plan:Get().macros or {}) do if m.name == "TAUR_Panic" then body = m.body end end
  if not body then return {} end
  local items, level = api.BagConsumables(), api.PlayerLevel() or 1
  for _, kind in ipairs({ "hpotion", "mpotion" }) do
    if CS.Strongest(kind, string.match(body, kind .. ":([%d|]+)"), items, level) then return {} end
  end
  local env = { level = level }
  local _, loaded = ask("NpcFlags")
  if loaded then
    local uiMapId, x, y = api.PlayerMapPosition()
    env.here = uiMapId and { uiMapId = uiMapId, x = x, y = y }
    env.faction = api.PlayerFaction()
    env.vendors = function(id) return (ask("ItemVendors", id)) end
    env.npc = function(id) return (ask("Npc", id)) end
  end
  return { { title = "Potions", lines = { CS.BuyLine(string.match(body, "hpotion:([%d|]+)"), env) } } }
end

ns.Events:On("PLAYER_LOGIN", function()
  local window = ns.Facade.Window
  if window then window:Extend("now", function() return CS:PotionSections() end) end
end)

--- The Options and Tools "Set up combat again": closes the game's settings window (a failure there cannot stop
--- the offer), then offers the whole setup.
function CS:Again()
  api.Protect("CombatSetupClose", function() api.CloseOptions() end)()
  CS:Offer("again")
end

--- The Tools "Undo last setup": out of combat, puts back each slot, key binding and loot setting the last setup
--- changed that nobody changed since (Service.lua Restore, RestoreBindings, RestoreLoot), says in the Tools tab what it
--- did and could not, and forgets that setup.
function CS:Undo()
  ns.CombatQueue:Run(function()
    local s = state()
    local bars = type(s.barsBefore) == "table" and type(s.barsAfter) == "table"
    local lootAfter = type(s.lootAfter) == "table" and s.lootAfter or nil
    if not bars and not lootAfter then return report({ "No setup to undo." }) end
    local plan = bars and CS.Restore(s.barsBefore, s.barsAfter, api.ActionAt)
      or { clears = {}, places = {}, changed = {}, skipped = {} }
    for _, slot in ipairs(plan.clears) do api.ClearAction(slot) end
    local restored, failed = {}, {}
    for _, p in ipairs(plan.places) do
      local list = api.PlaceSaved(p.action, p.slot) and restored or failed
      list[#list + 1] = p.action.name .. "@" .. p.slot
    end
    local keys = CS.RestoreBindings(type(s.bindsBefore) == "table" and s.bindsBefore or {},
      type(s.bindsAfter) == "table" and s.bindsAfter or {}, api.BindingAction)
    local rebound, unbound, putBack = {}, {}, {}
    local function took(ok, key, command)
      local list = ok and rebound or unbound
      list[#list + 1] = key .. "=" .. command
      if ok then putBack[#putBack + 1] = key end
    end
    for _, key in ipairs(keys.clears) do took(api.ClearBinding(key), key, "") end
    for _, b in ipairs(keys.sets) do took(api.SetBinding(b.key, b.command), b.key, b.command) end
    if #rebound > 0 then api.SaveBindings() end
    local loot = CS.RestoreLoot(type(s.lootBefore) == "table" and s.lootBefore or {}, lootAfter or {}, api.GetCVar)
    local cvars, cvarsFailed, lootBack = {}, {}, {}
    for _, c in ipairs(loot.sets) do
      local ok = api.SetCVar(c.name, c.value)
      local list = ok and cvars or cvarsFailed
      list[#list + 1] = c.name .. ":" .. c.value
      if ok then lootBack[#lootBack + 1] = string.format("%s (%s %s)", LOOT_NAMES[c.name], c.name, c.value) end
    end
    s.barsBefore, s.barsAfter, s.bindsBefore, s.bindsAfter = nil, nil, nil, nil
    s.lootBefore, s.lootAfter = nil, nil
    local lines = { string.format("Undid the last setup: %d slots put back.", #restored) }
    for _, f in ipairs(plan.skipped) do failed[#failed + 1] = f.name .. "@" .. f.slot end
    if #failed > 0 then lines[#lines + 1] = "Could not put back: " .. table.concat(failed, ", ") end
    if #plan.changed > 0 then
      lines[#lines + 1] = "Left as you changed them since: " .. join(plan.changed, slotLabel)
    end
    if #putBack > 0 then lines[#lines + 1] = "Key bindings put back: " .. (string.gsub(join(putBack, CS.KeyLabel), ",", ", ")) end
    if #unbound > 0 then lines[#lines + 1] = "Could not put back the key bindings: " .. table.concat(unbound, ", ") end
    if #keys.changed > 0 then
      lines[#lines + 1] = "Key bindings left as you changed them since: "
        .. (string.gsub(join(keys.changed, CS.KeyLabel), ",", ", "))
    end
    if #lootBack > 0 then lines[#lines + 1] = "Loot settings put back: " .. table.concat(lootBack, ", ") end
    if #cvarsFailed > 0 then lines[#lines + 1] = "Could not put back the loot settings: " .. table.concat(cvarsFailed, ", ") end
    if #loot.changed > 0 then
      lines[#lines + 1] = "Loot settings left as you changed them since: "
        .. (string.gsub(join(loot.changed, function(name) return LOOT_NAMES[name] end), ",", ", "))
    end
    report(lines)
    ns.Journal:Append("combat-setup", "undo", { restored = table.concat(restored, ","), cleared = #plan.clears,
      failed = table.concat(failed, ","), changed = join(plan.changed), bindings = table.concat(rebound, ","),
      bindingsFailed = table.concat(unbound, ","), bindingsChanged = table.concat(keys.changed, ","),
      cvars = table.concat(cvars, ","), cvarsFailed = table.concat(cvarsFailed, ","), cvarsChanged = table.concat(loot.changed, ",") })
  end)
end

--- Every non-empty slot as "slot=kind:name", comma-separated, and how many.
function CS.BarsLine()
  local parts = {}
  for slot = 1, 120 do
    local a = api.ActionAt(slot)
    if a then parts[#parts + 1] = slot .. "=" .. a.kind .. ":" .. tostring(a.name) end
  end
  return table.concat(parts, ","), #parts
end

-- The login sync runs once the game has loaded the macros (UPDATE_MACROS) and the spellbook (SPELLS_CHANGED) after
-- a login or reload, so no body compares different only because its text or a spell name is not there yet; at most
-- LOGIN_WAIT seconds after entering the world when an event never comes.
local LOGIN_WAIT = 15
local login = { pending = false, macros = false, spells = false }
local function loginSync()
  if not login.pending then return end
  login.pending = false
  api.Protect("CombatSetupBars", function()
    local line, count = CS.BarsLine()
    ns.Journal:AppendChanged("bars", "login", { count = count, slots = line }, line)
  end)()
  CS:Offer("login")
  CS:ProbeVitals(true)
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
-- Re-armed while a value has not held still yet, so a timer that runs early (time() counts whole seconds) still
-- ends in the sync that finds it still.
local function queueQuiet()
  local at = quietAt()
  if quietQueued or not at then return end
  quietQueued = true
  api.After(math.max(1, at - api.Now()), function()
    quietQueued = false
    CS:SyncVitals()
    queueQuiet()
  end)
end
-- Health and mana events by second (time()), the last minute kept, for the probe.
local seen = { health = {}, mana = {} }
local function count(kind, now)
  local n = 0
  for at, c in pairs(seen[kind]) do
    if now - at >= 60 then seen[kind][at] = nil else n = n + c end
  end
  return n
end
local function changed(kind)
  local now = api.Now()
  changedAt[kind] = now
  count(kind, now)
  seen[kind][now] = (seen[kind][now] or 0) + 1
  queueVitals()
  queueQuiet()
end

-- One vitals-probe entry at login and then at most once a minute while TAUR_EatDrink's body uses food or drink: the
-- health and mana events of the last minute, whether the game hides each value, what sated decided, the last sync's
-- outcome and the body's first line.
local probedAt
function CS:ProbeVitals(login)
  local now = api.Now()
  if not login and probedAt and now - probedAt < 60 then return end
  if not (login or eatBody and string.find(eatBody, "/use", 1, true)) then return end
  if not state().confirmed then return end
  probedAt = now
  local _, _, healthHidden = api.PlayerHealth()
  local _, _, manaHidden = api.PlayerMana()
  local s = sated()
  local pick, need = picks()
  local parts = {}
  for _, item in ipairs(api.BagConsumables()) do
    local said = CS.Restores(item.text)
    parts[#parts + 1] = string.format("%s:%s:%s:%s/%s", item.id, tostring(item.subclass), tostring(item.spell),
      tostring(said.health), tostring(said.mana))
  end
  ns.Journal:Append("vitals-probe", login and "login" or "minute", { health = count("health", now), mana = count("mana", now),
    healthAgo = changedAt.health and now - changedAt.health or -1, healthHidden = healthHidden == true,
    manaHidden = manaHidden == true, food = s.food == true, drink = s.drink == true, combat = api.InCombat(),
    sync = lastSync, line = eatBody and string.match(eatBody, "^[^\n]*") or "none",
    foodItem = pick.food and pick.food.name or "none", foodRestore = pick.food and pick.food.restore or -1,
    foodMissing = need.food or "hidden", drinkItem = pick.drink and pick.drink.name or "none",
    drinkRestore = pick.drink and pick.drink.restore or -1, drinkMissing = need.drink or "hidden", bags = table.concat(parts, ",") })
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
