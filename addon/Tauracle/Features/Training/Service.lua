local _, ns = ...

local api = ns.ClientApi

local IGNORED = "training.ignored"

local function ask(method, ...)
  local answer = ns.Sources:Ask("TrainerSource", method, ...)
  return answer and answer.value
end

local function money(copper)
  copper = math.floor(copper or 0)
  local parts = {}
  local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
  if g > 0 then parts[#parts + 1] = g .. "g" end
  if s > 0 then parts[#parts + 1] = s .. "s" end
  if c > 0 or #parts == 0 then parts[#parts + 1] = c .. "c" end
  return table.concat(parts, " ")
end

local function inBook(id, levels) return api.KnownSpell(id) or api.SpellInBook(id) or api.HigherRank(id, levels) ~= nil end

local function spellName(id) return api.SpellName(id) or tostring(id) end

-- { [spellId] = { { group, at } } } over the class's rank groups, where a later spell of a group replaces the earlier
-- ones: a higher rank, or a better spell (the supersede pairs tools/vendor.mjs folds in). A spell may be in several.
local function rankIndex(classFile)
  local index = {}
  for _, group in ipairs(ask("RankGroups", classFile) or {}) do
    for i, id in ipairs(group) do
      index[id] = index[id] or {}
      index[id][#index[id] + 1] = { group = group, at = i }
    end
  end
  return index
end

-- The known spell that replaces `id` through its groups, followed from group to group (Cure Poison -> Abolish Poison,
-- or a rank of a spell that replaces it), or nil.
local function replacedBy(id, index, seen)
  seen = seen or { [id] = true }
  for _, entry in ipairs(index[id] or {}) do
    for i = #entry.group, entry.at + 1, -1 do
      local later = entry.group[i]
      if not seen[later] then
        seen[later] = true
        if inBook(later) then return later end
        local found = replacedBy(later, index, seen)
        if found then return found end
      end
    end
  end
  return nil
end

-- Known, or replaced by a later spell of one of its groups that is (WhatsTraining Utils.lua isPreviouslyLearnedAbility).
local function known(id, index, levels) return inBook(id, levels) or replacedBy(id, index) ~= nil end

local function allKnown(ids, index)
  for _, id in ipairs(ids or {}) do if not known(id, index) then return false end end
  return true
end

local function anyDone(ids)
  for _, id in ipairs(ids or {}) do if api.IsQuestCompleted(id) then return true end end
  return false
end

local function byLevel(a, b) return a.level < b.level or (a.level == b.level and a.spellId < b.spellId) end

local function planSpellIds()
  local ids = {}
  for _, m in ipairs(ns.Plan:Get().macros or {}) do
    for inner in string.gmatch(m.body or "", "{%??([%w:|]+)}") do
      if not (string.match(inner, "^item:") or string.match(inner, "^food:") or string.match(inner, "^drink:")) then
        for id in string.gmatch(inner, "%d+") do ids[tonumber(id)] = true end
      end
    end
  end
  return ids
end

local function plannedSet(class)
  local index, planned = rankIndex(class), {}
  for id in pairs(planSpellIds()) do
    planned[id] = true
    for _, entry in ipairs(index[id] or {}) do
      for _, other in ipairs(entry.group) do planned[other] = true end
    end
  end
  return planned
end

local function keeps(curated, planned, spellId) return curated == nil or curated[spellId] == true or planned[spellId] == true end

local Training = { Money = money }

function Training:Ignored()
  local value = ns.Settings:Get(IGNORED)
  return type(value) == "table" and value or {}
end

function Training:Curated(spellId)
  local class = api.PlayerClass()
  return keeps(ask("Curated", class), plannedSet(class), spellId)
end

function Training:IsIgnored(spellId, name)
  local set = self:Ignored()
  return set[spellId] == true or set[name or api.SpellName(spellId) or ""] == true
end

function Training:SetIgnored(key, on)
  local copy = {}
  for k, v in pairs(self:Ignored()) do copy[k] = v end
  copy[key] = on and true or nil
  ns.Settings:Set(IGNORED, copy)
end

local function refused(level)
  local saved = TauracleCharacter and TauracleCharacter.untaught
  return saved and saved.level == level and saved.spells or {}
end

function Training:Heard(services)
  local level = api.PlayerLevel() or 0
  local offered, listed, names = {}, {}, {}
  for _, s in ipairs(services) do
    if not s.spellId then return false end
    listed[s.spellId], names[s.name or ""] = true, true
    if s.kind == "available" then offered[s.spellId] = true end
  end
  local spells, changed = refused(level), false
  for id in pairs(offered) do
    if spells[id] then spells[id], changed = nil, true end
  end
  for _, s in ipairs((self:Due(level))) do
    if not offered[s.spellId] and (listed[s.spellId] or names[api.SpellName(s.spellId) or false]) then
      spells[s.spellId], changed = true, true
      ns.Journal:Append("trainer-refused", tostring(s.spellId), { level = level })
    end
  end
  if changed and TauracleCharacter then TauracleCharacter.untaught = { level = level, spells = spells } end
  return changed
end

function Training:Rows(level, ahead)
  level = level or api.PlayerLevel() or 0
  if api.SpellBookUnread() then return {}, level end
  local class = api.PlayerClass()
  local rows = ask("SpellsFor", class, api.PlayerFaction(), level + (ahead or 0), api.PlayerRaceId()) or {}
  local index, pets, listed = rankIndex(class), ask("PetAbilities", class) or {}, {}
  local curated, planned = ask("Curated", class), plannedSet(class)
  local levels, untaught = {}, refused(level)
  for _, s in ipairs(rows) do listed[s.spellId], levels[s.spellId] = true, s.level end
  local function reachable(ids)
    for _, id in ipairs(ids or {}) do if not (listed[id] or known(id, index)) then return false end end
    return true
  end
  for _, s in ipairs(rows) do
    s.status = known(s.spellId, index, levels) and "known" or untaught[s.spellId] and "untaught" or self:IsIgnored(s.spellId) and "ignored" or pets[s.spellId] and "pet"
      or (s.requiredTalentId and not known(s.requiredTalentId, index)) and "talent"
      or s.level > level and (reachable(s.requiredIds) and "upcoming" or "missing")
      or allKnown(s.requiredIds, index) and "due" or "missing"
    s.curated = keeps(curated, planned, s.spellId)
  end
  return rows, level
end

local function pick(rows, status)
  local out, total = {}, 0
  for _, s in ipairs(rows) do
    if s.status == status then
      out[#out + 1] = s
      total = total + (s.cost or 0)
    end
  end
  table.sort(out, byLevel)
  return out, total
end

function Training:Due(level)
  local due, total = pick((self:Rows(level, 0)), "due")
  return due, total, api.Money() >= (self:Price(due))
end

function Training:Upcoming(levels, level)
  return pick((self:Rows(level, levels or 2)), "upcoming")
end

function Training:Price(spells)
  local base = 0
  for _, s in ipairs(spells) do base = base + (s.cost or 0) end
  local best
  for _, f in ipairs(ask("TrainerFactions", api.PlayerClass(), api.PlayerFaction()) or {}) do
    local standing, name = api.FactionStanding(f.id)
    local pct = (standing or 4) >= 6 and 10 or 0
    local price = 0
    for _, s in ipairs(spells) do price = price + math.floor(((s.cost or 0) * (100 - pct) + 50) / 100) end
    if not best or price < best.price or (price == best.price and f.city and not best.city) then
      best = { price = price, name = name or ("faction " .. f.id), pct = pct, city = f.city }
    end
  end
  return best and best.price or base, best, base
end

--- The one cost every training surface states for `spells`: "6 skills, 2g 43s at Thunder Bluff", the price where the
--- best trainer reputation discount applies (Price), named by the discounting city or faction. `full` adds the price
--- without the discount when it differs: "(2g 70s without the reputation discount)". Returns the text and the price.
function Training:CostLabel(spells, full)
  local price, at, base = self:Price(spells)
  local text = string.format("%d %s, %s", #spells, #spells == 1 and "skill" or "skills", money(price))
  if at and price < base then
    text = text .. (at.city and (" at " .. at.name) or (" with your " .. at.name .. " reputation"))
    if full then text = string.format("%s (%s without the reputation discount)", text, money(base)) end
  end
  return text, price
end

--- The class spells a quest teaches the player's race, reachable at `level`, not known and not ignored, whose
--- quest is not done: { spellId, level, quests, uiMapIds, gates } sorted by level; `gates` lists the trainer spells
--- of this and the next two levels that wait on it. A spell the player knows a better one for is left out, and the
--- Journal entry `trainer-skip` (why "superseded", spells "<id>><better id>; ...") says so each time that set changes.
function Training:QuestTaught(level)
  level = level or api.PlayerLevel() or 0
  if api.SpellBookUnread() then return {} end
  local class = api.PlayerClass()
  local index, out, superseded = rankIndex(class), {}, {}
  local rows
  for _, q in ipairs(ask("QuestSpells", class, api.PlayerRaceId()) or {}) do
    local better = not inBook(q.spellId) and replacedBy(q.spellId, index)
    if better and q.level <= level and not anyDone(q.quests) then superseded[#superseded + 1] = q.spellId .. ">" .. better end
    if q.level <= level and not inBook(q.spellId) and not better and not self:IsIgnored(q.spellId) and not anyDone(q.quests) then
      rows = rows or self:Rows(level, 2)
      q.gates = {}
      for _, s in ipairs(rows) do
        if s.status == "missing" then
          for _, id in ipairs(s.requiredIds or {}) do if id == q.spellId then q.gates[#q.gates + 1] = s break end end
        end
      end
      table.sort(q.gates, byLevel)
      out[#out + 1] = q
    end
  end
  table.sort(out, byLevel)
  if #superseded > 0 then
    table.sort(superseded)
    local spells = table.concat(superseded, "; ")
    ns.Journal:AppendChanged("trainer-skip", "superseded", { why = "superseded", spells = spells }, spells)
  end
  return out
end

local function shapeshift(id)
  local name = string.lower(api.SpellName(id) or "")
  return string.match(name, "form$") ~= nil or string.match(name, " stance$") ~= nil
end

local function keySet(class, rows, quests)
  local key, planned = {}, plannedSet(class)
  for id in pairs(planned) do key[id] = true end
  for _, s in ipairs(rows) do if shapeshift(s.spellId) then key[s.spellId] = true end end
  for _, q in ipairs(quests) do if shapeshift(q.spellId) then key[q.spellId] = true end end
  local grew = true
  while grew do
    grew = false
    for _, s in ipairs(rows) do
      if key[s.spellId] then
        for _, id in ipairs(s.requiredIds or {}) do
          if not key[id] then key[id], grew = true, true end
        end
      end
    end
  end
  for _, q in ipairs(quests) do
    for _, s in ipairs(q.gates or {}) do if key[s.spellId] then key[q.spellId] = true end end
  end
  local build = ns.Plan:Get().talentBuild or {}
  local takes = {}
  for _, step in ipairs(build) do takes[step.talent] = true end
  for _, s in ipairs(rows) do
    if #build > 0 and s.requiredTalentId and not takes[api.SpellName(s.requiredTalentId)] then key[s.spellId] = nil end
  end
  return key
end

local function namesOf(list)
  local out = {}
  for i, s in ipairs(list) do out[i] = spellName(s.spellId) end
  return out
end

function Training:Priorities(level)
  level = level or api.PlayerLevel() or 0
  local rows = (self:Rows(level, 0))
  local quests = self:QuestTaught(level)
  local key = keySet(api.PlayerClass(), rows, quests)
  local out = { key = {}, minor = {}, waited = -1, quests = quests }
  for _, s in ipairs(rows) do
    if s.status == "due" then
      if key[s.spellId] and s.curated then
        out.key[#out.key + 1] = s
        out.waited = math.max(out.waited, level - s.level)
      else
        out.minor[#out.minor + 1] = s
      end
    end
  end
  table.sort(out.key, byLevel)
  table.sort(out.minor, byLevel)
  out.keyNames, out.minorNames = namesOf(out.key), namesOf(out.minor)
  local have = api.Money()
  local price, minorPrice = self:Price(out.key), self:Price(out.minor)
  out.affordable, out.minorAffordable = have >= price, have >= minorPrice
  out.priceText, out.minorPriceText = money(price), money(minorPrice)
  local both = {}
  for _, list in ipairs({ out.key, out.minor }) do for _, s in ipairs(list) do both[#both + 1] = s end end
  out.keyCost, out.minorCost, out.allCost = self:CostLabel(out.key), self:CostLabel(out.minor), self:CostLabel(both)
  if not out.affordable then out.needText = money(price - have) end
  for _, q in ipairs(quests) do
    q.key, q.name, q.waited = key[q.spellId] == true, spellName(q.spellId), level - q.level
  end
  return out
end

function Training:TeachingQuests()
  local out = {}
  for _, q in ipairs(self:QuestTaught()) do
    for _, id in ipairs(q.quests or {}) do out[id] = out[id] or q.spellId end
  end
  return out
end

function Training:RankUps(level)
  level = level or api.PlayerLevel() or 0
  local faction, out = api.PlayerFaction(), {}
  if api.SpellBookUnread() then return out end
  for line, ranks in pairs(ask("RankUps") or {}) do
    local skill = api.SkillRank(line)
    if skill then
      local highest = 0
      for i, r in ipairs(ranks) do if inBook(r.spell) then highest = i end end
      local r = ranks[highest + 1]
      if r and skill >= r.skill and level >= (r.level or 0) and not self:IsIgnored(r.spell) then
        local quests = {}
        for _, q in ipairs(r.quests or {}) do
          if q.faction == nil or q.faction == faction then quests[#quests + 1] = q.id end
        end
        out[#out + 1] = { skillLine = line, spell = r.spell, skill = r.skill, rank = r.rank, source = r.source, cost = r.cost,
          item = r.item, quests = quests }
      end
    end
  end
  table.sort(out, function(a, b) return a.skillLine < b.skillLine end)
  return out
end

local function nearest(masters)
  local best, bestYards
  for _, m in ipairs(masters or {}) do
    local _, yards = nil, nil
    if m.uiMapId then _, yards = api.WorldVector(m.uiMapId, m.x / 100, m.y / 100) end
    if yards and (not bestYards or yards < bestYards) then best, bestYards = m, yards end
  end
  return best or (masters or {})[1], bestYards
end

local WEAPON_LINE = { [196] = 44, [197] = 172, [198] = 54, [199] = 160, [200] = 229, [201] = 43, [202] = 55, [227] = 136, [264] = 45,
  [266] = 46, [1180] = 173, [2567] = 176, [5011] = 226, [15590] = 473 }

local function hasWeapon(spellId)
  return inBook(spellId) or WEAPON_LINE[spellId] ~= nil and api.SkillRank(WEAPON_LINE[spellId]) ~= nil
end

function Training:WeaponSkills(level)
  level = level or api.PlayerLevel() or 0
  local out = {}
  if api.SpellBookUnread() then return out end
  for _, w in ipairs(ask("WeaponSkills", api.PlayerClass(), api.PlayerFaction()) or {}) do
    if (w.level or 1) <= level and not hasWeapon(w.spellId) and not self:IsIgnored(w.spellId) then
      w.master, w.yards = nearest(w.masters)
      out[#out + 1] = w
    end
  end
  table.sort(out, function(a, b) return a.spellId < b.spellId end)
  return out
end

function Training:Tomes(level)
  level = level or api.PlayerLevel() or 0
  local out = {}
  for _, t in ipairs(ask("Tomes", api.PlayerClass()) or {}) do
    if t.level <= level and t.summonId and inBook(t.summonId) and not (t.taughtSpell and api.PetSpellInBook(t.taughtSpell)) then
      out[#out + 1] = t
    end
  end
  table.sort(out, function(a, b) return a.level < b.level or (a.level == b.level and a.itemId < b.itemId) end)
  return out
end

local function questName(id)
  local answer = ns.Sources:Ask("QuestSource", "Quest", id)
  return answer and answer.value and answer.value.name or ("#" .. id)
end

local function costText(self, spells)
  local text, price = self:CostLabel(spells, true)
  if api.Money() < price then text = string.format("%s, you have %s", text, money(api.Money())) end
  return text
end

-- The Training tab's total: CostLabel's text and the player's gold, "2 skills, 6s · your gold 3g".
local function labeledCost(self, spells)
  return self:CostLabel(spells, true) .. " \194\183 your gold " .. money(api.Money())
end

local function names(list)
  local out = {}
  for i, s in ipairs(list) do out[i] = spellName(s.spellId) end
  return table.concat(out, ", ")
end

local function questLines(quests)
  local lines, byQuest, order = {}, {}, {}
  for _, q in ipairs(quests) do
    local id = q.quests and q.quests[1]
    if id then
      local entry = byQuest[id]
      if not entry then
        entry = { spells = {}, gates = {}, uiMapId = q.uiMapIds and q.uiMapIds[1] }
        byQuest[id] = entry
        order[#order + 1] = id
      end
      entry.spells[#entry.spells + 1] = spellName(q.spellId)
      for _, s in ipairs(q.gates or {}) do entry.gates[#entry.gates + 1] = spellName(s.spellId) end
    end
  end
  for _, id in ipairs(order) do
    local entry = byQuest[id]
    local zone = entry.uiMapId and api.MapName(entry.uiMapId)
    local line = string.format("Tauracle: quest %s%s teaches %s", questName(id), zone and (" in " .. zone) or "", table.concat(entry.spells, ", "))
    if #entry.gates > 0 then line = string.format("%s, which opens %s", line, table.concat(entry.gates, ", ")) end
    lines[#lines + 1] = line .. "."
  end
  return lines
end

local function rankLine(r)
  local where = r.source == "quest" and #r.quests > 0 and ("from quest " .. questName(r.quests[1]))
    or r.source == "vendor" and "from a vendor's book" or (r.cost and money(r.cost)) or "at the trainer"
  return string.format("Tauracle: train %s %s (skill %d), %s.", r.rank, spellName(r.spell), r.skill, where)
end

local function record(d, signature)
  local ids = {}
  for i, s in ipairs(d.due) do ids[i] = s.spellId end
  local subject = "level:" .. tostring(d.level)
  local data = { count = #d.due, spells = table.concat(ids, ","), total = d.total, money = api.Money(),
    affordable = d.affordable, upcoming = #d.upcoming, upcomingTotal = d.upcomingTotal, quests = #d.quests, rankUps = #d.ranks }
  if signature then return ns.Journal:AppendChanged("trainer", subject, data, subject .. "|" .. signature) end
  ns.Journal:Append("trainer", subject, data)
end

local function dueLine(self, due, upcoming)
  local line = string.format("Tauracle: train %s: %s.", costText(self, due), names(due))
  if #upcoming > 0 then line = string.format("%s Next two levels: %s.", line, (self:CostLabel(upcoming))) end
  return line
end

function Training:Notify(level)
  if not ns.Features:IsOn("trainerNotice") then return end
  level = level or api.PlayerLevel() or 0
  local due, total, affordable = self:Due(level)
  local quests, ranks = self:QuestTaught(level), self:RankUps(level)
  local key = {}
  for _, s in ipairs(due) do key[#key + 1] = s.spellId end
  for _, q in ipairs(quests) do key[#key + 1] = "q" .. q.spellId end
  for _, r in ipairs(ranks) do key[#key + 1] = "r" .. r.spell end
  key = table.concat(key, ",")
  if key == self.lastTold then return end
  self.lastTold = key
  if key == "" then return end
  local upcoming, upcomingTotal = self:Upcoming(2, level)
  if #due > 0 then ns.Notices:Say(dueLine(self, due, upcoming)) end
  for _, line in ipairs(questLines(quests)) do ns.Notices:Say(line) end
  for _, r in ipairs(ranks) do ns.Notices:Say(rankLine(r)) end
  record({ level = level, due = due, total = total, affordable = affordable, upcoming = upcoming,
    upcomingTotal = upcomingTotal, quests = quests, ranks = ranks }, key)
end

local function section(sections, title, lines)
  if #lines > 0 then sections[#sections + 1] = { title = title, lines = lines } end
end

local function collect(self, level)
  local d = { level = level }
  d.due, d.total, d.affordable = self:Due(level)
  d.upcoming, d.upcomingTotal = self:Upcoming(2, level)
  d.quests, d.ranks = self:QuestTaught(level), self:RankUps(level)
  d.weapons, d.tomes = self:WeaponSkills(level), self:Tomes(level)
  return d
end

-- The spell list's chat form (/taur train): the trainer spells due, coming in two levels and taught by quests.
local function spellSections(self, d, sections)
  local lines = {}
  for _, s in ipairs(d.due) do
    lines[#lines + 1] = string.format("Tauracle: train %s (level %d, %s)%s", spellName(s.spellId), s.level, money(s.cost),
      s.curated and "" or ", not on RestedXP's list")
  end
  if #d.due > 0 then lines[#lines + 1] = string.format("Tauracle: total %s.", costText(self, d.due)) end
  section(sections, "Due now", lines)
  lines = {}
  local byLevel, levels = {}, {}
  for _, s in ipairs(d.upcoming) do
    local group = byLevel[s.level]
    if not group then
      group = {}
      byLevel[s.level], levels[#levels + 1] = group, s.level
    end
    group[#group + 1] = s
  end
  table.sort(levels)
  for _, level in ipairs(levels) do
    local group = byLevel[level]
    lines[#lines + 1] = string.format("Tauracle: Level %d, %s: %s", level, (self:CostLabel(group)), names(group))
  end
  section(sections, "Next two levels", lines)
  section(sections, "Taught by quests", questLines(d.quests))
end

local function sectionsOf(self, d, extrasOnly)
  local sections, lines = {}, {}
  if not extrasOnly then spellSections(self, d, sections) end
  for i, r in ipairs(d.ranks) do lines[i] = rankLine(r) end
  section(sections, "Ranks from quests and books", lines)
  lines = {}
  for i, w in ipairs(d.weapons) do
    local m = w.master
    local at = m and string.format("%s, %s %.1f, %.1f, ", m.name, api.MapName(m.uiMapId) or "?", m.x, m.y) or ""
    lines[i] = string.format("Tauracle: %s: %s%s", spellName(w.spellId), at, money(w.cost))
  end
  section(sections, "Weapon skills", lines)
  lines = {}
  for i, t in ipairs(d.tomes) do
    lines[i] = string.format("Tauracle: %s tome %s (level %d, %s)", t.family, api.ItemName("item:" .. t.itemId) or ("item " .. t.itemId), t.level, money(t.cost))
  end
  section(sections, "Pet tomes", lines)
  if #sections == 0 and not extrasOnly then section(sections, "Training", { "Tauracle: nothing new to train." }) end
  return sections
end

--- /taur train's sections: everything the trainers, quests and vendors can teach at `level` (the player's when nil),
--- the next two levels and the costs, as { { title, lines } }. The Training tab shows List and Extras instead.
function Training:Sections(level)
  return sectionsOf(self, collect(self, level or api.PlayerLevel() or 0))
end

function Training:Report()
  local d = collect(self, api.PlayerLevel() or 0)
  local out = {}
  for _, s in ipairs(sectionsOf(self, d)) do
    for _, line in ipairs(s.lines) do out[#out + 1] = line end
  end
  record(d)
  return out
end

-- The Training tab's spell list, as WhatsTraining's "What can I train?" window groups it.
local GROUPS = { { id = "now", title = "Available Now" }, { id = "soon", title = "Coming Soon" }, { id = "later", title = "Not Yet Available" } }
local AHEAD, ALL_LEVELS = 2, 60

local function byLevelName(a, b)
  if a.level ~= b.level then return a.level < b.level end
  if a.name ~= b.name then return a.name < b.name end
  return a.spellId < b.spellId
end

-- Why a trainer row waits beyond its level: "needs <spell>" for each required spell not known, or the talent.
local function waitNotes(s, index)
  if s.status == "talent" then return { "needs the talent " .. spellName(s.requiredTalentId) } end
  local out = {}
  for _, id in ipairs(s.requiredIds or {}) do
    local rank = api.SpellSubtext(id)
    if not known(id, index) then out[#out + 1] = "needs " .. spellName(id) .. (rank and string.find(rank, "^Rank %d") and " (" .. rank .. ")" or "") end
  end
  return out
end

local function entry(id, level, cost, key, curated)
  local e = { spellId = id, name = spellName(id), subtext = api.SpellSubtext(id), icon = api.SpellIcon(id), level = level,
    cost = cost, price = cost and money(cost), notes = {} }
  if key and curated then e.notes[1] = "key for your plan" end
  if not curated then e.notes[#e.notes + 1] = "not on RestedXP's list" end
  return e
end

-- The quest-taught class spells of every level: not known, not ignored, quest not done (QuestTaught's rule, all levels).
local function questEntries(self, class, index, key)
  local out = {}
  for _, q in ipairs(ask("QuestSpells", class, api.PlayerRaceId()) or {}) do
    if not known(q.spellId, index) and not self:IsIgnored(q.spellId) and not anyDone(q.quests) then
      local e = entry(q.spellId, q.level, nil, key[q.spellId], true)
      local map = q.uiMapIds and q.uiMapIds[1]
      e.quest, e.uiMapId, e.where = true, map, map and api.MapName(map)
      if q.quests and q.quests[1] then e.notes[#e.notes + 1] = "quest " .. questName(q.quests[1]) end
      out[#out + 1] = e
    end
  end
  return out
end

--- The Training tab's spell list at `level` (the player's when nil): { level, filter, total = the price of the trainer
--- spells available now (labeledCost), groups = { { id = "now" | "soon" | "later", title, rows } } }, empty groups left
--- out. A row is { spellId, name, subtext? ("Rank 2", "Shapeshift"), icon?, level, cost?, price? (cost as text), notes,
--- quest?, where? and uiMapId? (where its quest starts) }, sorted by level then name. Available Now holds the due
--- spells and quest-taught ones of this level or below; Coming Soon the next two levels; Not Yet Available the rest,
--- and the spells that wait on a spell or talent the character lacks. Known, ignored and pet spells are left out.
--- `filter` keeps the rows whose name holds it, any case, as plain text.
function Training:List(level, filter)
  level = level or api.PlayerLevel() or 0
  local class = api.PlayerClass()
  local rows = (self:Rows(level, ALL_LEVELS))
  local index, quests = rankIndex(class), {}
  for _, q in ipairs(ask("QuestSpells", class, api.PlayerRaceId()) or {}) do quests[#quests + 1] = { spellId = q.spellId } end
  local key = keySet(class, rows, quests)
  local buckets, due = { now = {}, soon = {}, later = {} }, {}
  for _, s in ipairs(rows) do
    local at = s.status == "due" and "now" or s.status == "upcoming" and (s.level <= level + AHEAD and "soon" or "later")
      or (s.status == "missing" or s.status == "talent") and "later"
    if at then
      local e = entry(s.spellId, s.level, s.cost, key[s.spellId], s.curated)
      for _, note in ipairs(at == "later" and waitNotes(s, index) or {}) do e.notes[#e.notes + 1] = note end
      table.insert(buckets[at], e)
      if at == "now" then due[#due + 1] = s end
    end
  end
  for _, e in ipairs(questEntries(self, class, index, key)) do
    table.insert(buckets[e.level <= level and "now" or e.level <= level + AHEAD and "soon" or "later"], e)
  end
  local needle = filter and filter ~= "" and string.lower(filter) or nil
  local out = { level = level, filter = filter, total = #due > 0 and labeledCost(self, due) or nil, groups = {} }
  for _, g in ipairs(GROUPS) do
    local kept = {}
    for _, e in ipairs(buckets[g.id]) do
      if not needle or string.find(string.lower(e.name), needle, 1, true) then kept[#kept + 1] = e end
    end
    table.sort(kept, byLevelName)
    if #kept > 0 then out.groups[#out.groups + 1] = { id = g.id, title = g.title, rows = kept } end
  end
  return out
end

--- The Training tab's sections below the spell list: profession ranks, weapon skills and pet tomes.
function Training:Extras(level)
  return sectionsOf(self, collect(self, level or api.PlayerLevel() or 0), true)
end

--- { [name] = name } for the ignore list in the menu: the spells due or coming in two levels, by name so every
--- rank, and every name already on the list. Names only, as AceConfig sorts the keys.
function Training:IgnoreChoices()
  local out = {}
  for _, s in ipairs((self:Rows(nil, 2))) do
    if s.status == "due" or s.status == "upcoming" or s.status == "ignored" then
      local name = api.SpellName(s.spellId)
      if name then out[name] = name end
    end
  end
  for key in pairs(self:Ignored()) do
    if type(key) == "string" then out[key] = key end
  end
  return out
end

ns.Facade:Register("Training", Training)
ns.Boot:Step("Features\\Training\\Service.lua")
