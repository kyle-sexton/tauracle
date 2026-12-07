-- Bar layout slice, the game side: reads the bars, the spellbook, the macros and their keys, and shows the
-- layout Service.lua proposes (Tools "Preview bar layout", /taur combat preview) with a `bar-layout-preview` journal
-- entry. The preview's "Apply this layout" writes exactly the changes it shows and Tools "Undo bar layout" puts them
-- back, each only when the player clicks it (`bar-layout` journal entries). When a new spell or rank arrives it says
-- so in a notice and offers the preview; it never applies on its own.
local _, ns = ...

local api = ns.ClientApi
local Layout = ns.Facade.BarLayout

ns.Settings:Define({ key = "barLayoutApply", group = "Combat", label = "Bar layout: Apply and Undo buttons",
  description = "Shows Apply this layout in the bar layout preview, which makes only the changes it lists, and lets Tools undo them.",
  default = true, perCharacter = true, recommended = { fast = true, safe = true, complete = true } })

ns.Settings:Define({ key = "barLayoutItems", group = "Combat", label = "Fill empty side-bar slots with items",
  description = "The bar layout preview also puts items you carry and your mount (Hearthstone, mount, potions, food and drink, "
    .. "bandages, profession items) on empty buttons of Bar 2, Bar 3, Bar 4 and Bar 5 only, never the main bar. Nothing on your "
    .. "bars moves; an item a TAUR macro already uses is left to it. Apply this layout places them and Undo takes them off.",
  default = true, perCharacter = true, recommended = { fast = true, safe = true, complete = true } })

local function roles() return ns.GeneratedPlan and ns.GeneratedPlan.barRoles end

local AUTO = { value = "auto", label = "Auto (solo or group)" }

local function profileChoices()
  local list = { AUTO }
  for _, p in ipairs(Layout.Profiles(roles(), api.PlayerClass())) do list[#list + 1] = { value = p.key, label = p.label } end
  return list
end

ns.Settings:Define({ key = "playProfile", kind = "choice", group = "Combat", label = "Play profile",
  description = "Auto plays solo or in a group (the macros switch inside with [group]). Tank or Healer changes the macros and the "
    .. "bar layout preview for that role; the bars change only when you click Apply this layout.",
  default = "auto", perCharacter = true, recommended = { fast = "auto", safe = "auto", complete = "auto" },
  choices = profileChoices, shown = function() return #profileChoices() > 1 end })

local function state()
  local c = ns.Plan:Character()
  if type(c.barLayout) ~= "table" then c.barLayout = {} end
  return c.barLayout
end

local function placedBy(s)
  if type(s.placed) ~= "table" then
    s.placed = {}
    local undo = type(s.undo) == "table" and s.undo or {}
    for slot, a in pairs(type(undo.after) == "table" and undo.after or {}) do
      local was = type(undo.before) == "table" and undo.before[slot]
      if type(a) == "table" and a.kind == "spell" and a.name and not (was and was.name == a.name) then s.placed[a.name] = true end
    end
  end
  return s.placed
end

-- The spec the layout is for: the talent tab with the most points (the bySpec roles key on it), and its label, with
-- the spec group when the character has two.
local function specOf()
  local active, count = api.SpecGroups()
  local lead
  for _, t in ipairs(api.TalentTabs() or {}) do
    if (t.points or 0) > 0 and (not lead or t.points > lead.points) then lead = t end
  end
  local label = lead and string.format("%s (%d points)", tostring(lead.name), lead.points) or "no talent points yet"
  if count > 1 then label = string.format("spec %d of %d, %s", active, count, label) end
  return lead and lead.name, label
end

-- The plan macros bound to their key now (the player's key setting, else the plan's): name -> the key's label.
local function bound(plan)
  local out, cs = {}, ns.Facade.CombatSetup
  for _, m in ipairs(plan) do
    local key = m.key
    if cs then key = cs.KeyOf(m, ns.Settings) end
    if key and api.BindingAction(key) == "MACRO " .. m.name then out[m.name] = cs and cs.KeyLabel(key) or key end
  end
  return out
end

local function dropped(plan)
  local cs = ns.Facade.CombatSetup
  if not cs then return {} end
  return cs.DroppedForms(plan, { known = api.KnowsSpell, spellName = api.SpellName, formIndex = api.FormIndex })
end

--- The proposal's input from the game, and the spec's label; nil without the plan's bar roles.
function Layout:Read()
  local roles = ns.GeneratedPlan and ns.GeneratedPlan.barRoles
  if not roles then return nil end
  local actions = {}
  for slot = 1, 120 do actions[slot] = api.ActionAt(slot) end
  local macros = {}
  for _, m in ipairs(api.Macros().list) do macros[m.name] = true end
  local plan = ns.Plan:Get().macros or {}
  local spec, label = specOf()
  local casts, order, names = self.Casts(plan, { known = api.KnowsSpell, spellName = api.SpellName })
  local stance = {}
  for _, f in ipairs(api.StanceSpells()) do stance[#stance + 1] = f.name end
  local items = ns.Features:IsOn("barLayoutItems")
  return { roles = roles, class = api.PlayerClass(), spec = spec, mode = ns.Plan:Profile(), actions = actions, known = api.SpellbookTop(),
    knownId = api.KnowsSpell, macros = macros, plan = plan, bound = bound(plan), dropped = dropped(plan),
    casts = casts, castOrder = order, castNames = names, seen = state().seen, placed = placedBy(state()), stance = stance, fillItems = items,
    bags = items and api.BagUsables() or nil, mounts = items and api.KnownMounts() or nil,
    level = items and api.PlayerLevel() or nil, faction = items and api.PlayerFaction() or nil }, label
end

local function seenOf(known)
  local seen = {}
  for _, k in ipairs(known) do seen[k.name] = k.id or true end
  return seen
end

local function join(list, fn)
  local parts = {}
  for i, x in ipairs(list) do parts[i] = fn(x) end
  return table.concat(parts, ",")
end

local function report(lines)
  local window = ns.Facade.Window
  if window then window:Report("tools", "Bar layout", lines) end
end

-- The dialog that shows the preview text, with Close and "Apply this layout" (Layout:Apply).
local view
local function show(text)
  if not view then
    view = ns.Dialog.New("TauracleBarLayout", "Bar layout preview", 560)
    view.body = view:Text("")
    view:Button("Close", function() view:Hide() end)
    view.apply = view:Button("Apply this layout", api.Protect("BarLayoutApply", function() Layout:Apply() end), "right")
    view.apply:SetWidth(150)
    view.profile = view:Button("Profile", api.Protect("BarLayoutProfile", function() Layout:NextProfile() end))
    view.profile:SetWidth(125)
  end
  view.body:SetText(text)
  local choices = profileChoices()
  if #choices > 1 then
    local now = ns.Settings:Get("playProfile")
    for _, c in ipairs(choices) do
      if c.value == now then view.profile:SetText("Profile: " .. (c == AUTO and "Auto" or c.label)) end
    end
    view.profile:Show()
  else
    view.profile:Hide()
  end
  if ns.Features:IsOn("barLayoutApply") then view.apply:Show() else view.apply:Hide() end
  view:Show()
end
Layout.ShowText = show

-- The changes the preview last showed (ChangeKey): the only ones Apply writes.
local shownKey

--- Shows the proposed layout and journals it; the spellbook it read becomes the one "new" is counted from.
function Layout:Preview()
  local input, label = self:Read()
  if not input then return report({ "No bar roles in the plan: run node tools/plan.mjs, then /reload." }) end
  local result = self.Propose(input)
  shownKey = self.ChangeKey(result)
  self.ShowText(self.PreviewText(result, label, api.SpellSubtext))
  ns.Journal:Append("bar-layout-preview", "preview", { spec = label, slots = self.SlotMap(result), changes = #result.changes,
    keeps = result.keeps, new = join(result.new, function(n) return n.name end),
    notPlaced = join(result.notPlaced, function(n) return n.name .. ":" .. n.why end),
    left = join(result.left, function(l) return l.slot .. "=" .. tostring(l.name) end),
    covered = join(result.covered, function(c) return c.name .. ":" .. c.by end) })
  local s = state()
  s.seen, s.noticed = seenOf(input.known), nil
end

-- Why Apply and Undo write nothing now, or nil.
local function refused()
  if not ns.Features:IsOn("barLayoutApply") then return "Bar layout apply is off: turn it on in Settings, Combat." end
  if api.InCombat() then return "In combat: apply or undo the bar layout after the fight. Nothing changed." end
  if api.ModifierHeld() then return "Ctrl is held: nothing changed." end
end

local function copy(a) return a and { kind = a.kind, id = a.id, name = a.name } or nil end

-- A spell's id for a place: the spellbook's highest rank, else the id of a button holding it.
local function idOf(input)
  return function(name)
    for _, k in ipairs(input.known) do if k.name == name and k.id then return k.id end end
    for slot = 1, 120 do
      local a = input.actions[slot]
      if a and a.kind == "spell" and a.name == name and a.id then return a.id end
    end
  end
end

-- Runs the writes in order through ClientApi, stopping at the first that does not take or throws: how many took.
local function write(ops)
  local took = 0
  api.Protect("BarLayout write", function()
    for _, op in ipairs(ops) do
      local done
      if op.op == "move" then
        done = api.MoveAction(op.from, op.to)
      elseif op.op == "clear" then
        done = api.ClearAction(op.slot)
      else
        done = api.PlaceSaved(op.action, op.slot)
      end
      if not done then return end
      took = took + 1
    end
  end)()
  return took
end

local function named(slot, a) return slot .. "=" .. (a and tostring(a.name) or "empty") end

-- Each listed slot read again: those now holding what they should, by how it got there, and those that do not.
local function outcome(changes, ops)
  local by = {}
  for _, op in ipairs(ops) do
    if op.op == "move" then by[op.to] = op.from elseif op.op == "place" then by[op.slot] = by[op.slot] or "place" end
  end
  local placed, moved, failed, after = {}, {}, {}, {}
  for _, c in ipairs(changes) do
    local now = api.ActionAt(c.slot)
    after[c.slot] = copy(now)
    if not Layout.Same(now, c.to) then
      failed[#failed + 1] = named(c.slot, c.to)
    elseif type(by[c.slot]) == "number" then
      moved[#moved + 1] = by[c.slot] .. ">" .. named(c.slot, c.to)
    elseif c.to then
      placed[#placed + 1] = named(c.slot, c.to)
    end
  end
  return { placed = placed, moved = moved, failed = failed, after = after }
end

-- The undo record an apply keeps, before its first write: each slot of the last apply's record nobody changed since
-- keeps the action it held before that apply; one changed since and not listed now stays as it was (`stale`), so Undo
-- still names it; each listed slot not kept holds what it holds now. Undo then goes back past every apply.
local function undoRecord(old, changes)
  local record, at = { slots = {}, before = {}, after = {}, stale = {} }, {}
  local listed = {}
  for _, c in ipairs(changes) do listed[c.slot] = true end
  if type(old) == "table" and type(old.slots) == "table" then
    for _, slot in ipairs(old.slots) do
      local same = Layout.Same(api.ActionAt(slot), old.after[slot])
      if same or not listed[slot] then
        record.slots[#record.slots + 1], record.before[slot], at[slot] = slot, old.before[slot], true
        if not same then record.after[slot], record.stale[slot] = old.after[slot], true end
      end
    end
  end
  for _, c in ipairs(changes) do
    if not at[c.slot] then record.slots[#record.slots + 1], record.before[c.slot] = c.slot, copy(api.ActionAt(c.slot)) end
  end
  return record
end

--- The preview's "Apply this layout" (/taur combat layout apply): out of combat, Ctrl not held, with barLayoutApply on,
--- writes exactly the changes the preview showed (Service.lua Steps), nothing else. The bars read again must give the
--- same changes, else it writes nothing and shows the new preview. Each listed slot's action before is saved for Undo
--- (the character's saved variables) before the first write; each is read again after.
function Layout:Apply()
  local why = refused()
  if why then return report({ why }) end
  local input, label = self:Read()
  if not input then return report({ "No bar roles in the plan: run node tools/plan.mjs, then /reload." }) end
  local result = self.Propose(input)
  if self.ChangeKey(result) ~= shownKey then
    self:Preview()
    return report({ "Your bars are not the ones the preview showed: nothing changed. The preview now shows them as they are." })
  end
  if #result.changes == 0 then return report({ "The bar layout is in place: nothing to change." }) end
  local ops, stuck = self.Steps(result.changes, idOf(input))
  if #stuck > 0 then
    local where = {}
    for i, slot in ipairs(stuck) do where[i] = self.Label(result.state, slot) end
    ns.Journal:Append("bar-layout", "apply", { changes = #result.changes, refused = join(stuck, tostring) })
    return report({ "Nothing changed: Tauracle cannot make these changes without taking something off your bars: "
      .. table.concat(where, ", ") .. "." })
  end
  local placed = placedBy(state())
  for _, c in ipairs(result.changes) do
    if c.to and c.to.kind == "spell" and not (c.from and c.from.name == c.to.name) then placed[c.to.name] = true end
  end
  local record = undoRecord(state().undo, result.changes)
  state().undo = record
  local took = write(ops)
  local out = outcome(result.changes, ops)
  for _, slot in ipairs(record.slots) do
    if not record.stale[slot] then record.after[slot] = copy(api.ActionAt(slot)) end
  end
  record.stale = nil
  shownKey = nil
  ns.Journal:Append("bar-layout", "apply", { spec = label, changes = #result.changes, writes = took .. "/" .. #ops,
    placed = table.concat(out.placed, ","), moved = table.concat(out.moved, ","), failed = table.concat(out.failed, ",") })
  local lines = { string.format("Applied the bar layout: %d of %d changes made. Tools, Undo bar layout, puts them back.",
    #result.changes - #out.failed, #result.changes) }
  if #out.failed > 0 then lines[#lines + 1] = "Not made: " .. table.concat(out.failed, ", ") end
  self.ShowText(table.concat(lines, "\n"))
  report(lines)
end

--- The Tools "Undo bar layout" (/taur combat layout undo): out of combat, Ctrl not held, puts back each slot the last
--- apply wrote that nobody changed since (Service.lua UndoChanges), says which it left, and forgets that apply.
function Layout:Undo()
  local why = refused()
  if why then return report({ why }) end
  local s = state()
  local record = s.undo
  if type(record) ~= "table" or type(record.slots) ~= "table" then return report({ "No bar layout to undo." }) end
  local changes, changed, kept = self.UndoChanges(record, api.ActionAt)
  local actions = {}
  for slot = 1, 120 do actions[slot] = api.ActionAt(slot) end
  local ops, stuck = self.Steps(changes, idOf({ known = api.SpellbookTop(), actions = actions }))
  local took = write(ops)
  local out = outcome(changes, ops)
  s.undo = nil
  local cs = ns.Facade.CombatSetup
  local function label(slot)
    return cs and cs.SlotLabel(slot, cs.ClassPages(ns.GeneratedPlan and ns.GeneratedPlan.barRoles, api.PlayerClass())) or tostring(slot)
  end
  local lines = { string.format("Undid the bar layout: %d of %d slots put back.", #changes - #out.failed, #changes) }
  if #out.failed > 0 then lines[#lines + 1] = "Could not put back: " .. table.concat(out.failed, ", ") end
  if #changed > 0 then lines[#lines + 1] = "Left as you changed them since: " .. join(changed, label) end
  if #kept > 0 then lines[#lines + 1] = "Left on your bars, as the slot it came from changed since: " .. join(kept, label) end
  report(lines)
  ns.Journal:Append("bar-layout", "undo", { changes = #changes, writes = took .. "/" .. #ops,
    restored = table.concat(out.placed, ",") .. ((#out.placed > 0 and #out.moved > 0) and "," or "") .. table.concat(out.moved, ","),
    failed = table.concat(out.failed, ","), changed = join(changed, tostring), kept = join(kept, tostring),
    stuck = join(stuck, tostring) })
end

function Layout:NextProfile()
  local choices, now = profileChoices(), ns.Settings:Get("playProfile")
  local at = 1
  for i, c in ipairs(choices) do if c.value == now then at = i end end
  ns.Settings:Set("playProfile", choices[at % #choices + 1].value)
end

ns.Settings:OnChange("playProfile", function()
  ns.Journal:Append("bar-layout", "profile", { profile = tostring(ns.Settings:Get("playProfile")) })
  api.Protect("BarLayoutProfileChange", function()
    if ns.GeneratedPlan and ns.GeneratedPlan.barRoles then Layout:Preview() end
  end)()
  local cs = ns.Facade.CombatSetup
  if cs and cs.Offer then cs:Offer("profile") end
end)

function Layout:FormSections()
  if not api.InForm() then return {} end
  local plan, macros = ns.Plan:Get().macros or {}, {}
  for _, m in ipairs(api.Macros().list) do macros[m.name] = true end
  local line = self.LeaveFormLine(plan, macros, bound(plan))
  return line and { { title = "Form", lines = { line } } } or {}
end

ns.Events:On("PLAYER_LOGIN", function()
  local window = ns.Facade.Window
  if window then window:Extend("now", function() return Layout:FormSections() end) end
end)

function Layout.OfferPreview(text, open)
  ns.Dialog.Ask("TauracleBarLayoutOffer", "New spells for your bars", text, "Preview bar layout", function(yes)
    if yes then open() end
  end)
end

--- After the spellbook changes: the first time, remembers it; after, a notice names the new spells and ranks once.
function Layout:CheckNew()
  if not (ns.GeneratedPlan and ns.GeneratedPlan.barRoles) then return end
  local s, known = state(), api.SpellbookTop()
  if not s.seen then
    s.seen = seenOf(known)
    return
  end
  local names = {}
  for _, k in ipairs(known) do
    local was = s.seen[k.name]
    if was == nil or (was ~= true and k.id and was ~= k.id) then names[#names + 1] = k.name end
  end
  local key = table.concat(names, ",")
  if #names == 0 or key == s.noticed then return end
  s.noticed = key
  ns.Notices:Say("Tauracle: new for your bars: " .. table.concat(names, ", ") .. ". Tools tab, Preview bar layout, shows where each goes.")
  local input = self:Read()
  if input and #self.Propose(input).changes > 0 then
    self.OfferPreview("New for your bars: " .. table.concat(names, ", ") .. ". See where each goes in the bar layout preview? "
      .. "Your bars change only when you click Apply this layout there.", function() Layout:Preview() end)
  end
end

local queued = false
local function changed()
  if queued then return end
  queued = true
  api.After(2, function()
    queued = false
    api.Protect("BarLayoutCheck", function() Layout:CheckNew() end)()
  end)
end
for _, event in ipairs({ "SPELLS_CHANGED", "LEARNED_SPELL_IN_SKILL_LINE", "PLAYER_LEVEL_UP" }) do ns.Events:On(event, changed) end

ns.Boot:Step("Features\\BarLayout\\Preview.lua")
