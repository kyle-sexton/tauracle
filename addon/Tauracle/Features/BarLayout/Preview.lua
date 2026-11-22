-- Bar layout slice, the game side: reads the bars, the spellbook, the bags, the macros and their keys, and shows the
-- layout Service.lua proposes (Tools "Preview bar layout", /taur combat preview) with a `bar-layout-preview` journal
-- entry. Preview only: nothing here writes to the bars. When a new spell or rank arrives it says so in a notice.
local _, ns = ...

local api = ns.ClientApi
local Layout = ns.Facade.BarLayout

local function state()
  local c = ns.Plan:Character()
  if type(c.barLayout) ~= "table" then c.barLayout = {} end
  return c.barLayout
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

local function bags(roles)
  local list = {}
  for _, kind in ipairs({ "travel", "consumable" }) do
    for _, id in ipairs(roles.items and roles.items[kind] and roles.items[kind].ids or {}) do
      if (api.ItemCount(id) or 0) > 0 then list[#list + 1] = { id = id, name = api.ItemName("item:" .. id) or ("item " .. id) } end
    end
  end
  return list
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
  local casts, order = self.Casts(plan, { known = api.KnownSpell, spellName = api.SpellName })
  return { roles = roles, class = api.PlayerClass(), spec = spec, actions = actions, known = api.SpellbookTop(),
    knownId = api.KnownSpell, bags = bags(roles), macros = macros, plan = plan, bound = bound(plan),
    casts = casts, castOrder = order, seen = state().seen }, label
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

-- The dialog that shows the preview text, with a close button only.
local view
local function show(text)
  if not view then
    view = ns.Dialog.New("TauracleBarLayout", "Bar layout preview", 560)
    view.body = view:Text("")
    view:Button("Close", function() view:Hide() end)
  end
  view.body:SetText(text)
  view:Show()
end
Layout.ShowText = show

--- Shows the proposed layout and journals it; the spellbook it read becomes the one "new" is counted from.
function Layout:Preview()
  local input, label = self:Read()
  if not input then return report({ "No bar roles in the plan: run node tools/plan.mjs, then /reload." }) end
  local result = self.Propose(input)
  self.ShowText(self.PreviewText(result, label, api.SpellSubtext))
  ns.Journal:Append("bar-layout-preview", "preview", { spec = label, slots = self.SlotMap(result), changes = #result.changes,
    keeps = result.keeps, new = join(result.new, function(n) return n.name end),
    notPlaced = join(result.notPlaced, function(n) return n.name .. ":" .. n.why end),
    left = join(result.left, function(l) return l.slot .. "=" .. tostring(l.name) end) })
  local s = state()
  s.seen, s.noticed = seenOf(input.known), nil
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
