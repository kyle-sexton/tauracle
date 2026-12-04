-- Quests slice rules, pure functions over QuestInfo (QuestSource:QuestsOn), the quest's rule fields
-- (QuestSource:Rules) and the player: who = { level, raceBit, classBit, faction ("Horde" | "Alliance"),
-- done(id), inLog(id), skill(skillLineId) -> rank?, knows(spellId), blacklist = { [questId] = true | "map" } }.
-- Written from the behaviour of Questie's QuestieDB.IsDoable (Database/QuestieDB.lua), its level filter
-- (Modules/Quest/AvailableQuests/IsLevelRequirementFulfilled.lua) and its XP model (Database/QuestXP/QuestieXP.lua).
local _, ns = ...

local api = ns.ClientApi

local Rules = {}

local function allowedBy(mask, playerBit)
  return mask == nil or mask == 0 or api.HasBit(mask, playerBit)
end

local function firstTaken(ids, who)
  for _, id in ipairs(ids or {}) do
    if who.done(id) or who.inLog(id) then return id end
  end
end

local OTHER = { Horde = "A", Alliance = "H" }

-- Each rule returns nil when the quest passes it, else why not, in the words /taur why prints.
local CHECKS = {
  { "blacklist", function(q, _, who) if who.blacklist and who.blacklist[q.id] == true then return "listed as not in Forever" end end },
  { "done", function(q, _, who) if who.done(q.id) then return "already turned in" end end },
  { "log", function(q, _, who) if who.inLog(q.id) then return "already in your quest log" end end },
  { "race", function(q, _, who) if not allowedBy(q.races, who.raceBit) then return "not for your race" end end },
  { "class", function(q, _, who) if not allowedBy(q.classes, who.classBit) then return "not for your class" end end },
  -- Questie's AvailableQuests.lua drops only a starter friendly to the other faction alone; one hostile to both
  -- (no friendliness) still shows.
  { "faction", function(_, r, who)
    local starters = r and r.starterFactions or {}
    if #starters == 0 then return nil end
    local other = OTHER[who.faction]
    for _, f in ipairs(starters) do
      if f ~= other then return nil end
    end
    return "its quest giver serves the other faction"
  end },
  { "level", function(q, r, who)
    local required = (q.requiredLevel or 0) > 0 and q.requiredLevel or (q.level or 0)
    if required > who.level then return "needs level " .. required end
    local max = r and r.maxLevel or 0
    if max > 0 and who.level > max then return "only up to level " .. max end
  end },
  { "profession", function(_, r, who)
    local skill = r and r.skill
    if not skill or not skill[1] then return nil end
    local rank = who.skill(skill[1])
    if not rank then return "needs the profession with skill line " .. skill[1] end
    if rank < (skill[2] or 0) then return string.format("needs skill %d in skill line %d (you have %d)", skill[2], skill[1], rank) end
  end },
  { "prerequisite", function(q, _, who)
    for _, id in ipairs(q.preQuestGroup or {}) do
      if not who.done(id) then return "needs quest " .. id .. " turned in first" end
    end
    local single = q.preQuestSingle or {}
    if #single == 0 then return nil end
    for _, id in ipairs(single) do if who.done(id) then return nil end end
    return "needs one of quests " .. table.concat(single, ", ") .. " turned in first"
  end },
  { "parent", function(_, r, who)
    local parent = r and r.parent
    if parent and parent > 0 and not who.inLog(parent) then return "needs quest " .. parent .. " in your quest log" end
  end },
  { "chain", function(_, r, who)
    local nextQuest = r and r.nextInChain
    if nextQuest and nextQuest > 0 and (who.done(nextQuest) or who.inLog(nextQuest)) then return "you are past it: quest " .. nextQuest .. " is taken" end
  end },
  { "exclusive", function(_, r, who)
    local taken = firstTaken(r and r.exclusiveTo, who)
    if taken then return "you took quest " .. taken .. " instead" end
  end },
  { "spell", function(_, r, who)
    local spell = r and r.spell
    if not spell or spell == 0 or not who.knows then return nil end
    local known = who.knows(math.abs(spell))
    if spell > 0 and not known then return "needs spell " .. spell end
    if spell < 0 and known then return "not once you know spell " .. -spell end
  end },
  { "disabled", function(_, r, who)
    local by = r and r.disabledBy
    if by and by > 0 and who.inLog(by) then return "closed while quest " .. by .. " is in your log" end
    local untilDone = r and r.untilDone
    if untilDone and untilDone > 0 and who.done(untilDone) then return "gone once quest " .. untilDone .. " is done" end
  end },
  { "breadcrumb", function(_, r, who)
    local target = r and r.breadcrumbFor
    if target and target > 0 and (who.done(target) or who.inLog(target)) then return "the quest it leads to (" .. target .. ") is taken" end
  end },
}

--- Why the player cannot take a quest now: { { rule, reason } } in rule order, empty when it can be taken.
function Rules.Why(q, r, who)
  local out = {}
  for _, check in ipairs(CHECKS) do
    local reason = check[2](q, r, who)
    if reason then out[#out + 1] = { check[1], reason } end
  end
  return out
end

--- Whether the player can take a quest now.
function Rules.Doable(q, r, who)
  for _, check in ipairs(CHECKS) do
    if check[2](q, r, who) then return false end
  end
  return true
end

-- QuestieDB enums (src/corrections/enum/quests.lua): questFlags RAID 64, DAILY 4096, WEEKLY 32768; specialFlags REPEATABLE 1.
local RAID, PERIODIC = 64, { 4096, 32768 }
-- The game's quest tag ids (QuestieDB.questTagIds) that mark a group quest.
local GROUP_TAGS = { [1] = true, [62] = true, [81] = true, [88] = true, [89] = true }

local function repeatable(r)
  if r and r.special and api.HasBit(r.special, 1) then return true end
  for _, f in ipairs(PERIODIC) do if r and r.flags and api.HasBit(r.flags, f) then return true end end
  return false
end

--- Whether a quest the player can take belongs on the map, by the display filters:
--- filters = { trivial, repeatable, group } (true shows that kind), greenRange (the game's trivial range) and the
--- quest's tag id. A quest Questie marks HIDE_ON_MAP never shows.
function Rules.Shown(q, r, who, filters, tag)
  filters = filters or {}
  if who.blacklist and who.blacklist[q.id] == "map" then return false end
  local level = q.level or 0
  if not filters.trivial and level > 0 and level < who.level - (filters.greenRange or 5) then return false end
  if not filters.repeatable and repeatable(r) then return false end
  if not filters.group and (GROUP_TAGS[tag or 0] or (r and r.flags and api.HasBit(r.flags, RAID))) then return false end
  return true
end

local SUFFIX = { [1] = "+", [81] = "D", [62] = "R", [88] = "R", [89] = "R", [85] = "H", [83] = "++", [82] = "W" }

--- Questie's title tag: "[12+] " for an elite quest, "[24D] " for a dungeon, "[60R] " for a raid.
function Rules.LevelTag(level, tag)
  return "[" .. tostring(level or "?") .. (SUFFIX[tag or 0] or "") .. "] "
end

-- Forever's lowest quest XP share, in tenths: a quest far below the player still pays half (installed Questie
-- QuestieXP.lua:67-77, "On Forever the fractions are 100% 80% 60% 50%"; 13 measured turn-ins, tests/lua/quest-rules.spec.lua).
Rules.XP_FLOOR = 5

--- The experience a quest gives at `playerLevel`: the base XP times the level penalty (2 * (questLevel - playerLevel)
--- + 20, kept within `floor` (default XP_FLOOR) ..10, over 10), rounded as the server rounds it; 0 at maxLevel.
--- Dungeon quests paid more than this in the two turn-ins measured; that is not modelled until more confirm it.
function Rules.Xp(base, questLevel, playerLevel, maxLevel, floor)
  if not base or base <= 0 or not questLevel or questLevel <= 0 then return 0 end
  if playerLevel >= (maxLevel or 60) then return 0 end
  local multiplier = math.max(floor or Rules.XP_FLOOR, math.min(10, 2 * (questLevel - playerLevel) + 20))
  local xp = base * multiplier / 10
  if xp <= 100 then
    xp = 5 * math.floor((xp + 2) / 5)
  elseif xp <= 500 then
    xp = 10 * math.floor((xp + 5) / 10)
  elseif xp <= 1000 then
    xp = 25 * math.floor((xp + 12) / 25)
  else
    xp = 50 * math.floor((xp + 25) / 50)
  end
  return math.floor(xp)
end

--- Where a collect objective's item comes from, from the NPCs QuestieDB says drop it (o.npcs) and the objects that hold
--- it (o.objects): { kind = "object" (only objects) | "npc" (one NPC, the named carrier) | "drop" (several NPCs, or NPCs
--- and objects both: a random drop), npcs = { { id, name, rank, points, paths?, rate? } }, objects }; nil for another
--- kind of objective, or an item nothing known holds. `npc(id)` answers QuestSource:Npc, `rate(id)` the percent chance
--- that NPC drops it (QuestSource:DropRate), when given.
function Rules.ItemSource(o, npc, rate)
  if o.kind ~= "item" then return nil end
  local npcs, objects = {}, o.objects or {}
  for _, id in ipairs(o.npcs or {}) do
    local row = npc(id)
    if row then
      npcs[#npcs + 1] = { id = row.id, name = row.name, rank = row.rank, points = row.points, paths = row.paths, rate = rate and rate(id) or nil }
    end
  end
  local n, m = #npcs, #objects
  if n + m == 0 then return nil end
  return { kind = (n == 0 and "object") or (n == 1 and m == 0 and "npc") or "drop", npcs = npcs, objects = objects }
end

-- Quest log triage. A reward at or above HIGH_VALUE copper per player level sells high; a quest giving less than
-- LOW_SHARE of the experience the level needs is near grey. Basis: judgment (a level-appropriate quest pays about
-- 2s per level; a quest worth 1/25 of a level is barely worth a detour).
Rules.HIGH_VALUE, Rules.LOW_SHARE = 200, 0.04

local function money(copper)
  local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
  local parts = {}
  if g > 0 then parts[#parts + 1] = g .. "g" end
  if s > 0 then parts[#parts + 1] = s .. "s" end
  if c > 0 or #parts == 0 then parts[#parts + 1] = c .. "c" end
  return table.concat(parts, " ")
end

--- Whether a quest is grey for the player: the game's own difficulty for it when the client gives one
--- (ClientApi.QuestDifficulty, as installed Questie prefers it: "level-based estimates can disagree"), else its level
--- below playerLevel minus `greenRange` (default the game's, else 5). A quest of unknown level is never grey by level.
function Rules.IsGrey(questId, questLevel, playerLevel, greenRange)
  local difficulty = questId and api.QuestDifficulty and api.QuestDifficulty(questId)
  if difficulty then return difficulty == "trivial" end
  if not questLevel or questLevel <= 0 then return false end
  local range = greenRange or (api.QuestGreenRange and api.QuestGreenRange()) or 5
  return questLevel < playerLevel - range
end

local function grey(level, who, id) return Rules.IsGrey(id, level, who.level, who.greenRange or 5) end

--- Where a quest in the log belongs: "turnin" (ready to hand in on the way: the route turns it in, passes within
--- TURNIN_DETOUR of its finisher, or the finisher is in your zone), "elsewhere" (ready, its finisher off the way),
--- "keep" or "abandon", and why, in a few words. A ready quest is never abandoned. Every rule that keeps a quest comes
--- before abandoning, and anything unsure is kept. Pure:
---   q = { name, level?, xp (Quests:Xp, 0 unknown), complete?, onTheWay?, yards?, where? (the finisher's map), here?
---     (a finisher is in the player's zone), onRoute
---     (nil without a route), class?, profession?, special? (a negative QuestieDB sort), startItem?, reward = { upgrade?,
---     rare? (item names), value (copper: the priciest item and the money), unknown? }?, followers = { { name, level?,
---     onRoute? } } (the quests its chain opens), near? (its objectives lie near the route) }
---   who = { level, greenRange, needed (experience to the next level) }
--- Abandon needs every one of: off the route, no follower on the route or higher and not grey, and grey, or near grey
--- with the objectives far from the route.
function Rules.Triage(q, who)
  if q.complete then
    if q.onRoute then return "turnin", "the route turns it in" end
    if q.onTheWay then return "turnin", string.format("on the way (about %d yd off the route)", q.yards or 0) end
    local at = q.where and ("ready: turn in at " .. q.where)
    if q.here then return "turnin", at or "ready to turn in" end
    return "elsewhere", at or "ready to turn in, its finisher not known"
  end
  if q.onRoute then return "keep", "on the route" end
  if q.class then return "keep", "class quest" end
  if q.profession then return "keep", "profession unlock" end
  if q.special then return "keep", "special quest line" end
  if q.startItem then return "keep", "an item started it: abandoning loses it" end
  local reward = q.reward
  if not reward or reward.unknown then return "keep", "reward not known yet" end
  if reward.upgrade then return "keep", "reward " .. reward.upgrade .. " is an upgrade" end
  if reward.rare then return "keep", "reward " .. reward.rare .. " is rare or better" end
  if (reward.value or 0) >= Rules.HIGH_VALUE * who.level then return "keep", "reward worth " .. money(reward.value) end
  for _, f in ipairs(q.followers or {}) do
    if f.onRoute then return "keep", "leads to " .. f.name .. ", on the route" end
  end
  for _, f in ipairs(q.followers or {}) do
    if f.level and f.level > (q.level or 0) and not grey(f.level, who, f.id) then
      return "keep", string.format("leads to %s (level %d)", f.name, f.level)
    end
  end
  if not q.level or q.level <= 0 then return "keep", "its level is not known" end
  local isGrey = grey(q.level, who, q.id)
  local low = isGrey or (q.xp > 0 and (who.needed or 0) > 0 and q.xp < Rules.LOW_SHARE * who.needed)
  if not low then return "keep", q.xp > 0 and ("worth " .. q.xp .. " xp") or ("not grey (level " .. q.level .. ")") end
  if q.onRoute == nil then return "keep", "no route to compare with" end
  if isGrey then return "abandon", "grey" .. (q.xp > 0 and (", " .. q.xp .. " xp") or "") .. ", off the route" end
  if q.near then return "keep", "its objectives are on your way" end
  return "abandon", string.format("low xp (%d), off the route, its objectives far from it", q.xp)
end

ns.QuestRules = Rules
ns.Boot:Step("Features\\Quests\\Rules.lua")
