local _, ns = ...

local api = ns.ClientApi
local CS = ns.Facade.CombatSetup

local PREFIX = "TAUR_"

local function state()
  local c = ns.Plan:Character()
  if type(c.combatSetup) ~= "table" then c.combatSetup = {} end
  return c.combatSetup
end

local HIGH = 0.95
local QUIET = 8
local changedAt = {}

local function still(kind)
  return changedAt[kind] == nil or api.Now() - changedAt[kind] >= QUIET
end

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
  local covered, covers = CS.Covered(ns.Plan:Get().macros, api.SpellName)
  return { actionAt = function(slot) return actions[slot] end, slotsOf = function(name) return slots[name] or {} end,
    covered = covered, covers = covers, formPages = pages }
end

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
  if not whole and #read.diff.create == 0 and #read.obsolete == 0 then
    return { names = names, list = list, isNew = isNew, isEdit = isEdit, obsolete = read.obsolete, whole = whole, empty = true }
  end
  local layout = layoutFor(read, names, whole)
  local bindings = CS.Bindings(read.wanted, names, whole, api.BindingAction)
  local key = table.concat({ join(list), join(bindings, function(b) return b.key .. "=" .. b.command end),
    join(read.obsolete), join(layout.places, function(p) return p.name .. "@" .. p.slot end),
    join(layout.dedupes, function(d) return d.was .. "@" .. d.slot end) }, "|")
  local empty = #read.diff.create == 0 and not (editsPending and #read.diff.edit > 0) and #read.obsolete == 0
    and #layout.places == 0 and #layout.clears == 0 and #layout.dedupes == 0 and #bindings == 0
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
  if #layout.places + #layout.clears + #layout.dedupes > 0 then lines[#lines + 1] = "Buttons:" end
  for _, p in ipairs(layout.places) do
    local line = "  " .. CS.SlotLabel(p.slot) .. ": " .. (p.was or "empty") .. " -> " .. p.name
    if p.move then line = line .. " (" .. p.was .. " moves to " .. CS.SlotLabel(p.move) .. ")" end
    if p.kept then
      line = line .. " (" .. p.was .. " stays on " .. CS.SlotLabel(p.kept) .. ")"
    elseif p.drop then
      line = line .. " (" .. p.name .. " does what " .. p.was .. " did)"
    end
    lines[#lines + 1] = line
  end
  for _, c in ipairs(layout.clears) do lines[#lines + 1] = "  " .. CS.SlotLabel(c.slot) .. ": " .. c.name .. " -> empty" end
  for _, d in ipairs(layout.dedupes) do
    lines[#lines + 1] = "  " .. CS.SlotLabel(d.slot) .. ": " .. d.was .. " -> empty (" .. d.by .. " casts " .. d.was .. ")"
  end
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

local function remember(m)
  if not m.icon then return end
  local s = state()
  s.icons = s.icons or {}
  s.icons[m.name] = m.icon
end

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

local EAT = "TAUR_EatDrink"
local eatBody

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

local function snapshot()
  local bars = {}
  for slot = 1, 120 do
    local a = api.ActionAt(slot)
    if a then bars[slot] = { kind = a.kind, id = a.id, name = a.name } end
  end
  return bars
end

local function shown(offer, slot, was)
  local layout = offer.layout or {}
  for _, p in ipairs(layout.places or {}) do if p.drop and p.slot == slot and p.was == was then return true end end
  for _, c in ipairs(layout.clears or {}) do if c.slot == slot and c.name == was then return true end end
  for _, d in ipairs(layout.dedupes or {}) do if d.slot == slot and d.was == was then return true end end
  return false
end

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
  local placed, moved, deduped = {}, {}, {}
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
  for _, d in ipairs(layout.dedupes) do
    if shown(offer, d.slot, d.was) and api.ClearAction(d.slot) then deduped[#deduped + 1] = d.was .. "@" .. d.slot end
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
  s.barsBefore, s.barsAfter = before, snapshot()
  return { subject = "setup", data = {
    created = join(created), edits = edits, placed = table.concat(placed, ","), moved = table.concat(moved, ","),
    deduped = table.concat(deduped, ","),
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

local function report(lines)
  local window = ns.Facade.Window
  if window then ns.ClientApi.Protect("CombatSetupReport", function() window:Report("tools", "Combat setup", lines) end)() end
end
local function tell(reason, line)
  if reason == "again" then report({ line }) end
end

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
  local key = table.concat({ tostring(s.food), tostring(s.drink), tostring(buff.line), tostring(buff.why) }, ",")
  if key == self.vitalsKey then
    lastSync = "cached"
    return
  end
  local edits, edited, all = applyEdits(self:Read())
  if all then self.vitalsKey = key end
  lastSync = not all and "failed" or edits > 0 and "edited" or "same"
  if edits > 0 then ns.Journal:Append("combat-setup", "vitals", { edits = edits, edited = edited, health = path.health, mana = path.mana }) end
end

function CS:Again()
  api.Protect("CombatSetupClose", function() api.CloseOptions() end)()
  CS:Offer("again")
end

function CS:Undo()
  ns.CombatQueue:Run(function()
    local s = state()
    if type(s.barsBefore) ~= "table" or type(s.barsAfter) ~= "table" then return report({ "No setup to undo." }) end
    local plan = CS.Restore(s.barsBefore, s.barsAfter, api.ActionAt)
    for _, slot in ipairs(plan.clears) do api.ClearAction(slot) end
    local restored, failed = {}, {}
    for _, p in ipairs(plan.places) do
      local list = api.PlaceSaved(p.action, p.slot) and restored or failed
      list[#list + 1] = p.action.name .. "@" .. p.slot
    end
    s.barsBefore, s.barsAfter = nil, nil
    local lines = { string.format("Undid the last setup: %d slots put back.", #restored) }
    for _, f in ipairs(plan.skipped) do failed[#failed + 1] = f.name .. "@" .. f.slot end
    if #failed > 0 then lines[#lines + 1] = "Could not put back: " .. table.concat(failed, ", ") end
    if #plan.changed > 0 then
      lines[#lines + 1] = "Left as you changed them since: " .. join(plan.changed, CS.SlotLabel)
    end
    report(lines)
    ns.Journal:Append("combat-setup", "undo", { restored = table.concat(restored, ","), cleared = #plan.clears,
      failed = table.concat(failed, ","), changed = join(plan.changed) })
  end)
end

function CS.BarsLine()
  local parts = {}
  for slot = 1, 120 do
    local a = api.ActionAt(slot)
    if a then parts[#parts + 1] = slot .. "=" .. a.kind .. ":" .. tostring(a.name) end
  end
  return table.concat(parts, ","), #parts
end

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
local vitalsQueued, quietQueued = false, false
local function queueVitals()
  if vitalsQueued then return end
  vitalsQueued = true
  api.After(1, function()
    vitalsQueued = false
    CS:SyncVitals()
  end)
end
local function quietAt()
  local at
  for _, kind in ipairs({ "health", "mana" }) do
    if not still(kind) and (not at or changedAt[kind] + QUIET < at) then at = changedAt[kind] + QUIET end
  end
  return at
end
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
  ns.Journal:Append("vitals-probe", login and "login" or "minute", { health = count("health", now), mana = count("mana", now),
    healthAgo = changedAt.health and now - changedAt.health or -1, healthHidden = healthHidden == true,
    manaHidden = manaHidden == true, food = s.food == true, drink = s.drink == true, combat = api.InCombat(),
    sync = lastSync, line = eatBody and string.match(eatBody, "^[^\n]*") or "none" })
end
ns.Events:On("UNIT_HEALTH", function(unit) if unit == "player" then changed("health") end end)
ns.Events:On("UNIT_POWER_UPDATE", function(unit, powerType) if unit == "player" and powerType == "MANA" then changed("mana") end end)
ns.Events:On("PLAYER_REGEN_ENABLED", queueVitals)
local BUFF_UNITS = { player = true, party1 = true, party2 = true, party3 = true, party4 = true, target = true }
ns.Events:On("UNIT_AURA", function(unit) if BUFF_UNITS[unit] then queueVitals() end end)
ns.Events:On("GROUP_ROSTER_UPDATE", queueVitals)
ns.Events:On("PLAYER_TARGET_CHANGED", queueVitals)

ns.Boot:Step("Features\\CombatSetup\\Setup.lua")
