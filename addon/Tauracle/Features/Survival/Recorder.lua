local _, ns = ...

local api = ns.ClientApi

local Recorder = {
  WINDOW = 20,
  SLOTS = 200,
  FIGHT_GAP = 15,
  ADD_AFTER = 5,
  OVER_LEVEL = 2,
  MAX_ATTACKERS = 16,
  MAX_UNITS = 64,
  MAX_CASTS = 24,
  MAX_DEBUFFS = 16,
  TIMELINE = 25,
  SHOWN = 5,
}

local HOSTILE, NEUTRAL = 0x40, 0x20
local RANKS = { elite = "elite", rareelite = "rare elite", rare = "rare", worldboss = "boss" }
local DB_RANKS = { [1] = "elite", [2] = "rareelite", [3] = "worldboss", [4] = "rare" }

local function flag(flags, bitValue) return type(flags) == "number" and math.floor(flags / bitValue) % 2 == 1 end

local function attacking(flags) return flag(flags, HOSTILE) or flag(flags, NEUTRAL) end

function Recorder:Reset()
  self.ring, self.head, self.count, self.seen = {}, 0, 0, 0
  self.units, self.unitCount, self.named = {}, 0, {}
  self.fight = nil
  self.leftCombat = false
end

local function newFight(t)
  return {
    start = t,
    last = t,
    taken = 0,
    hits = 0,
    healed = 0,
    attackers = {},
    attackerCount = 0,
    casts = {},
    castCount = 0,
    debuffs = {},
    debuffCount = 0,
    env = {},
  }
end

local function push(self, t, kind, who, what, amount, over)
  self.head = self.head % self.SLOTS + 1
  local slot = self.ring[self.head]
  if not slot then
    slot = {}
    self.ring[self.head] = slot
  end
  slot.t, slot.k, slot.who, slot.what, slot.amount, slot.over = t, kind, who, what, amount, over
  if self.count < self.SLOTS then self.count = self.count + 1 end
  self.seen = self.seen + 1
end

local function remember(self, info)
  if info and info.name then self.named[info.name] = info end
  if not (info and info.guid) or self.units[info.guid] then return end
  if self.unitCount >= self.MAX_UNITS then
    self.units, self.unitCount = {}, 0
  end
  self.units[info.guid] = info
  self.unitCount = self.unitCount + 1
end

function Recorder:See(info) remember(self, info) end

local function lookAround(self)
  for _, info in ipairs(api.VisibleUnits and api.VisibleUnits() or {}) do
    remember(self, info)
  end
end

function Recorder:Named(name)
  if not self.named[name] then lookAround(self) end
  return self.named[name]
end

local function fightAt(self, t)
  local f = self.fight
  if not f or t - f.last > self.FIGHT_GAP or self.leftCombat then
    f = newFight(t)
    self.fight, self.leftCombat = f, false
  end
  return f
end

local function attacker(self, f, t, guid, name)
  local a = f.attackers[guid]
  if a then return a end
  if f.attackerCount >= self.MAX_ATTACKERS then return nil end
  if not self.units[guid] then lookAround(self) end
  a = {
    guid = guid,
    name = name or "?",
    npcId = api.NpcIdFromGuid and api.NpcIdFromGuid(guid) or nil,
    damage = 0,
    hits = 0,
    biggest = 0,
    first = t - f.start,
  }
  f.attackers[guid], f.attackerCount = a, f.attackerCount + 1
  return a
end

local function damage(self, t, sourceGUID, sourceName, sourceFlags, spell, amount, overkill, env)
  local f = fightAt(self, t)
  f.last = t
  amount = amount or 0
  f.taken, f.hits = f.taken + amount, f.hits + 1
  f.killer = {
    name = sourceName,
    spell = spell,
    amount = amount,
    overkill = (overkill and overkill > 0) and overkill or nil,
    env = env,
  }
  if env then
    f.env[env] = (f.env[env] or 0) + amount
  elseif sourceGUID and attacking(sourceFlags) then
    local a = attacker(self, f, t, sourceGUID, sourceName)
    if a then
      a.damage, a.hits = a.damage + amount, a.hits + 1
      if amount > a.biggest then
        a.biggest, a.bigSpell = amount, spell
      end
    end
  end
  push(
    self,
    t,
    "hit",
    env and string.lower(env) or sourceName,
    spell,
    amount,
    (overkill and overkill > 0) and overkill or nil
  )
end

local function cast(self, name, failed)
  local f = self.fight
  if not f then return end
  local c = f.casts[name]
  if not c then
    if f.castCount >= self.MAX_CASTS then return end
    c = { name = name, n = 0, failed = 0, order = f.castCount + 1 }
    f.casts[name], f.castCount = c, f.castCount + 1
  end
  if failed then
    c.failed = c.failed + 1
  else
    c.n = c.n + 1
  end
end

local function debuff(self, name, sourceName)
  local f = self.fight
  if not f or f.debuffs[name] or f.debuffCount >= self.MAX_DEBUFFS then return end
  f.debuffs[name], f.debuffCount = { name = name, from = sourceName, order = f.debuffCount + 1 }, f.debuffCount + 1
end

local SPELL_DAMAGE =
  { SPELL_DAMAGE = true, SPELL_PERIODIC_DAMAGE = true, RANGE_DAMAGE = true, DAMAGE_SHIELD = true, DAMAGE_SPLIT = true }

local function onDestAura(self, t, sub, me, sourceGUID, sourceName, sourceFlags, ...)
  local _, spell, _, auraType = ...
  if auraType ~= "DEBUFF" then return end
  if sub == "SPELL_AURA_APPLIED" then
    debuff(self, spell, sourceGUID ~= me and sourceName or nil)
    if sourceGUID ~= me and attacking(sourceFlags) and self.fight then
      attacker(self, self.fight, t, sourceGUID, sourceName)
    end
  end
  return push(self, t, sub == "SPELL_AURA_APPLIED" and "debuff" or "faded", sourceName, spell)
end

local function onDestEvent(self, t, sub, me, sourceGUID, sourceName, sourceFlags, destName, ...)
  if sub == "SWING_DAMAGE" then
    local amount, overkill = ...
    return damage(self, t, sourceGUID, sourceName, sourceFlags, "melee", amount, overkill)
  elseif SPELL_DAMAGE[sub] then
    local _, spell, _, amount, overkill = ...
    return damage(self, t, sourceGUID, sourceName, sourceFlags, spell, amount, overkill)
  elseif sub == "ENVIRONMENTAL_DAMAGE" then
    local env, amount, overkill = ...
    return damage(self, t, nil, nil, nil, nil, amount, overkill, env or "ENVIRONMENT")
  elseif sub == "SPELL_HEAL" or sub == "SPELL_PERIODIC_HEAL" then
    local _, spell, _, amount, overhealing = ...
    local healed = (amount or 0) - (overhealing or 0)
    if self.fight then self.fight.healed = self.fight.healed + healed end
    return push(self, t, "heal", sourceName, spell, healed)
  elseif sub == "SPELL_AURA_APPLIED" or sub == "SPELL_AURA_REMOVED" then
    return onDestAura(self, t, sub, me, sourceGUID, sourceName, sourceFlags, ...)
  elseif sub == "SPELL_INTERRUPT" then
    local _, spell, _, _, lost = ...
    cast(self, lost or spell, true)
    return push(self, t, "interrupted", sourceName, lost)
  elseif sub == "UNIT_DIED" then
    self.diedAt = t
    return push(self, t, "died", destName)
  end
end

local function onSourceEvent(self, t, sub, destName, ...)
  if sub == "SPELL_CAST_SUCCESS" then
    local _, spell = ...
    cast(self, spell, false)
    return push(self, t, "cast", destName ~= nil and destName ~= "" and destName or nil, spell)
  elseif sub == "SPELL_CAST_FAILED" then
    local _, spell, _, reason = ...
    cast(self, spell, true)
    return push(self, t, "failed", nil, spell, nil, reason)
  end
end

function Recorder:Event(t, sub, _, sourceGUID, sourceName, sourceFlags, _, destGUID, destName, _, _, ...)
  local me = self.guid
  if not (me and t and sub) or (sourceGUID ~= me and destGUID ~= me) then return end
  if destGUID == me then onDestEvent(self, t, sub, me, sourceGUID, sourceName, sourceFlags, destName, ...) end
  if sourceGUID == me then onSourceEvent(self, t, sub, destName, ...) end
end

function Recorder:CombatLog() self:Event(api.CombatLogEvent()) end

function Recorder:Recent(from)
  local out = {}
  for i = self.count - 1, 0, -1 do
    local e = self.ring[(self.head - 1 - i) % self.SLOTS + 1]
    if e and (not from or e.t >= from) then out[#out + 1] = e end
  end
  return out
end

local function round(n, places)
  local m = 10 ^ (places or 0)
  return math.floor(n * m + 0.5) / m
end

local function levelText(a, playerLevel)
  if not a.level then return "?" end
  if a.level < 0 then return "??" end
  local text = a.levelMax and a.levelMax ~= a.level and (a.level .. "-" .. a.levelMax) or tostring(a.level)
  if not playerLevel then return text end
  local d = (a.levelMax or a.level) - playerLevel
  return string.format("%s, %s%d", text, d >= 0 and "+" or "", d)
end

local function describeAttacker(a, playerLevel)
  local parts = levelText(a, playerLevel)
  if a.rank and RANKS[a.rank] then parts = parts .. ", " .. RANKS[a.rank] end
  return a.name .. " (" .. parts .. ")"
end

local function envHeadline(r)
  local env = r.killer and r.killer.env
  if env == "FALLING" then
    return string.format("Fell: %d falling damage", r.env and r.env.FALLING or r.killer.amount or 0)
  end
  if env == "DROWNING" then return "Drowned" end
  return env and ("Killed by " .. string.lower(env)) or nil
end

local function attackersSummary(r)
  local groups, order = {}, {}
  for _, a in ipairs(r.attackers or {}) do
    local key = describeAttacker(a, r.level)
    if not groups[key] then
      groups[key] = 0
      order[#order + 1] = key
    end
    groups[key] = groups[key] + 1
  end
  local named = {}
  for i, key in ipairs(order) do
    named[i] = (groups[key] > 1 and (groups[key] .. " ") or "") .. key
  end
  local n = #(r.attackers or {})
  local mobs = n > 0 and string.format("%d %s: %s", n, n == 1 and "mob" or "mobs", table.concat(named, ", ")) or nil
  return mobs, n
end

function Recorder.Verdict(r)
  local head = envHeadline(r)
  local mobs, n = attackersSummary(r)
  local parts = {}
  if head then parts[#parts + 1] = head end
  if mobs then parts[#parts + 1] = mobs end
  if #parts == 0 then
    parts[1] = r.log == 0 and "This client hides the combat log, so the attackers are not known" or "No attacker seen"
  end
  local text = table.concat(parts, "; ")
  if r.seconds and r.seconds >= 1 then text = text .. string.format("; %d s fight", round(r.seconds)) end
  local pressed = r.pressed or {}
  if (pressed.panic or 0) > 0 then
    text = text .. string.format("; Panic used %dx", pressed.panic)
  elseif n > 0 then
    text = text .. "; Panic not used"
  end
  if r.group and r.group.kind ~= "solo" then
    text = text .. string.format("; in a %s of %d", r.group.kind, r.group.size)
  end
  return text
end

local function attackerFlags(attackers, playerLevel)
  local over, elite, rare, added = false, false, false, false
  for _, a in ipairs(attackers) do
    if a.level and a.level < 0 then over = true end
    if a.level and a.level >= 0 and playerLevel and (a.levelMax or a.level) - playerLevel >= Recorder.OVER_LEVEL then
      over = true
    end
    if a.rank == "elite" or a.rank == "rareelite" or a.rank == "worldboss" then elite = true end
    if a.rank == "rare" or a.rank == "rareelite" then rare = true end
    if (a.first or 0) >= Recorder.ADD_AFTER then added = true end
  end
  return over, elite, rare, added
end

local function envCauses(out, r)
  local env = r.killer and r.killer.env
  local fell = (r.env and r.env.FALLING or 0) * 2 >= math.max(1, r.taken or 0)
  if env == "FALLING" or (r.env and r.env.FALLING and fell) then out[#out + 1] = "fall" end
  if env and env ~= "FALLING" then out[#out + 1] = env == "DROWNING" and "drown" or "environment" end
end

function Recorder.Causes(r)
  local out = {}
  envCauses(out, r)
  local attackers = r.attackers or {}
  local over, elite, rare, added = attackerFlags(attackers, r.level)
  local n = #attackers
  if over then out[#out + 1] = "over-level" end
  if elite then out[#out + 1] = "elite" end
  if rare then out[#out + 1] = "rare" end
  if n >= 2 then out[#out + 1] = "multi-pull" end
  if n >= 2 and added then out[#out + 1] = "add" end
  if r.group and r.group.kind ~= "solo" then out[#out + 1] = "group" end
  if n == 1 and #out == 0 then out[#out + 1] = "single-mob" end
  return out
end

local function sorted(map, less)
  local list = {}
  for _, v in pairs(map) do
    list[#list + 1] = v
  end
  table.sort(list, less)
  return list
end

local function healNames()
  local names = {}
  local plan = ns.Plan and ns.Plan.Get and ns.Plan:Get()
  for _, m in ipairs(plan and plan.macros or {}) do
    if m.name == "TAUR_Heal" and m.body then
      for id in string.gmatch(m.body, "%d%d+") do
        local name = api.SpellName and api.SpellName(tonumber(id))
        if name then names[name] = true end
      end
    end
  end
  return names
end

local function isPanic(name) return string.find(name, "Potion", 1, true) or string.find(name, "Healthstone", 1, true) end

local function group()
  local snap = api.GroupSnapshot and api.GroupSnapshot()
  if not (snap and snap.grouped) then return { kind = "solo", size = 1 } end
  local g = { kind = snap.raid and "raid" or "party", size = snap.size, members = {} }
  for i, m in ipairs(snap.members) do
    if i > 4 and snap.raid then break end
    local b = api.UnitBrief and api.UnitBrief(m.unit) or {}
    g.members[#g.members + 1] = { level = b.level, class = b.class or m.class, health = b.health, dead = b.dead or nil }
  end
  return g
end

local function healerYards()
  if not api.PlayerWorldPosition then return nil end
  local px, py, inst = api.PlayerWorldPosition()
  if not px then return nil end
  local answer = ns.Sources and ns.Sources:Ask("TravelSource", "SpiritHealers", inst)
  local best
  for _, h in ipairs(answer and answer.value or {}) do
    local d = math.sqrt((h.x - px) ^ 2 + (h.y - py) ^ 2)
    if not best or d < best then best = d end
  end
  return best and math.floor(best + 0.5) or nil
end

local function fillLevel(self, a)
  local info = self.units[a.guid]
  if info and info.level then
    a.level, a.rank, a.from = info.level, info.classification, "unit"
    return
  end
  local answer = a.npcId and ns.Sources and ns.Sources:Ask("QuestSource", "Npc", a.npcId)
  local npc = answer and answer.value
  if npc and npc.minLevel then
    a.level, a.from = npc.minLevel, "db"
    if npc.maxLevel and npc.maxLevel ~= npc.minLevel then a.levelMax = npc.maxLevel end
    a.rank = DB_RANKS[npc.rank] or "normal"
  end
end

local function closeFight(self, r, f, died)
  r.seconds = died and round(died - f.start, 1) or nil
  r.taken, r.hits, r.healed = f.taken, f.hits, f.healed
  r.killer = f.killer
  if next(f.env) then r.env = f.env end
  local list = sorted(f.attackers, function(a, b)
    if a.damage ~= b.damage then return a.damage > b.damage end
    return a.first < b.first
  end)
  r.attackers = {}
  for _, a in ipairs(list) do
    fillLevel(self, a)
    r.attackers[#r.attackers + 1] = {
      name = a.name,
      npcId = a.npcId,
      level = a.level,
      levelMax = a.levelMax,
      from = a.from,
      rank = a.rank,
      damage = a.damage,
      hits = a.hits,
      biggest = a.biggest,
      spell = a.bigSpell,
      first = round(a.first, 1),
    }
  end
  local heals, panic, heal = healNames(), 0, 0
  r.casts = {}
  for _, c in ipairs(sorted(f.casts, function(a, b) return a.order < b.order end)) do
    if isPanic(c.name) then panic = panic + c.n end
    if heals[c.name] then heal = heal + c.n end
    r.casts[#r.casts + 1] = { name = c.name, n = c.n, failed = c.failed > 0 and c.failed or nil }
  end
  r.pressed = { panic = panic, heal = heal }
  r.debuffs = {}
  for _, d in ipairs(sorted(f.debuffs, function(a, b) return a.order < b.order end)) do
    r.debuffs[#r.debuffs + 1] = { name = d.name, from = d.from }
  end
end

local function closeTimeline(self, died)
  local timeline = {}
  local events = died and self:Recent(died - self.WINDOW) or {}
  for i = math.max(1, #events - self.TIMELINE + 1), #events do
    local e = events[i]
    timeline[#timeline + 1] =
      { t = round(e.t - died, 1), k = e.k, who = e.who, what = e.what, amount = e.amount, over = e.over }
  end
  return timeline
end

function Recorder:Close()
  local f = self.fight
  local died = self.diedAt or (f and f.last) or nil
  local healthMax, manaMax = nil, nil
  if api.PlayerMaxima then
    healthMax, manaMax = api.PlayerMaxima()
  end
  local r = {
    v = 1,
    level = api.PlayerLevel(),
    class = api.PlayerClass(),
    spec = ns.Plan and ns.Plan.Spec and ns.Plan:Spec() or nil,
    form = api.FormName and api.FormName() or nil,
    healthMax = healthMax,
    manaMax = manaMax,
    zone = api.ZoneText and api.ZoneText() or nil,
    subzone = api.SubZoneText and api.SubZoneText() or nil,
    group = group(),
    healerYards = healerYards(),
    log = self.seen,
  }
  if f then closeFight(self, r, f, died) end
  r.timeline = closeTimeline(self, died)
  r.causes = Recorder.Causes(r)
  r.verdict = Recorder.Verdict(r)
  self.fight, self.diedAt, self.seen = nil, nil, 0
  return r
end

local function unrecorded(danger)
  return danger == "none" and "no fight details saved" or ("no fight details saved; nearby: " .. danger)
end

function Recorder:Sections(entries, clock)
  local lines = {}
  for i = #entries, 1, -1 do
    local e = entries[i]
    local r = e.kind == "death" and e.data and e.data.record
    local danger = e.kind == "death" and not r and e.data and e.data.danger
    if r then
      local where = (r.subzone and r.subzone ~= "" and r.subzone) or r.zone or "?"
      lines[#lines + 1] = string.format("%s %s: %s", clock(e.time), where, r.verdict or "")
    elseif danger then
      lines[#lines + 1] = string.format("%s: %s", clock(e.time), unrecorded(danger))
    end
    if #lines >= self.SHOWN then break end
  end
  if #lines == 0 then lines[1] = "No deaths recorded yet." end
  return { { title = "Deaths", lines = lines } }
end

Recorder:Reset()

ns.Events:On("PLAYER_LOGIN", function() Recorder.guid = api.PlayerGuid and api.PlayerGuid() or nil end)
ns.Events:On(
  "PLAYER_ENTERING_WORLD",
  function() Recorder.guid = Recorder.guid or (api.PlayerGuid and api.PlayerGuid()) end
)
ns.Events:On("COMBAT_LOG_EVENT_UNFILTERED", function() Recorder:CombatLog() end)
ns.Events:On("PLAYER_REGEN_DISABLED", function() Recorder.leftCombat = false end)
ns.Events:On("PLAYER_REGEN_ENABLED", function() Recorder.leftCombat = true end)
for event, unit in pairs({ PLAYER_TARGET_CHANGED = "target", UPDATE_MOUSEOVER_UNIT = "mouseover" }) do
  ns.Events:On(event, function()
    if api.UnitInfo then Recorder:See(api.UnitInfo(unit)) end
  end)
end
ns.Events:On("NAME_PLATE_UNIT_ADDED", function(unit)
  if api.UnitInfo and unit then Recorder:See(api.UnitInfo(unit)) end
end)

ns.Events:On("PLAYER_LOGIN", function()
  local window = ns.Facade.Window
  if window then
    window:Extend("tools", function()
      local store = ns.Journal.store
      return Recorder:Sections(
        store and store.entries or {},
        function(t) return api.Day(t) == api.Day() and api.Clock(t) or api.Day(t) .. " " .. api.Clock(t) end
      )
    end)
  end
end)

ns.DeathRecorder = Recorder
ns.Boot:Step("Features\\Survival\\Recorder.lua")
