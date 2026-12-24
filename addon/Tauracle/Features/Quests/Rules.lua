local _, ns = ...

local api = ns.ClientApi

local Rules = {}

local function allowedBy(mask, playerBit) return mask == nil or mask == 0 or api.HasBit(mask, playerBit) end

local RACE_BITS = { [95] = 2 ^ 32, [96] = 2 ^ 33 }

function Rules.PlayerBits()
  local race, class = api.PlayerRaceId(), api.PlayerClassId()
  return race and (RACE_BITS[race] or 2 ^ (race - 1)), class and 2 ^ (class - 1)
end

function Rules.AllowedFor(info)
  local race, class = Rules.PlayerBits()
  return (race == nil or allowedBy(info.races, race)) and (class == nil or allowedBy(info.classes, class))
end

local function firstTaken(ids, who)
  for _, id in ipairs(ids or {}) do
    if who.done(id) or who.inLog(id) then return id end
  end
end

local OTHER = { Horde = "A", Alliance = "H" }

local CHECKS = {
  {
    "blacklist",
    function(q, _, who)
      if who.blacklist and who.blacklist[q.id] == true then return "listed as not in Forever" end
    end,
  },
  {
    "done",
    function(q, _, who)
      if who.done(q.id) then return "already turned in" end
    end,
  },
  {
    "log",
    function(q, _, who)
      if who.inLog(q.id) then return "already in your quest log" end
    end,
  },
  {
    "race",
    function(q, _, who)
      if not allowedBy(q.races, who.raceBit) then return "not for your race" end
    end,
  },
  {
    "class",
    function(q, _, who)
      if not allowedBy(q.classes, who.classBit) then return "not for your class" end
    end,
  },
  {
    "faction",
    function(_, r, who)
      local starters = r.starterFactions or {}
      if #starters == 0 then return nil end
      local other = OTHER[who.faction]
      for _, f in ipairs(starters) do
        if f ~= other then return nil end
      end
      return "its quest giver serves the other faction"
    end,
  },
  {
    "level",
    function(q, r, who)
      local required = (q.requiredLevel or 0) > 0 and q.requiredLevel or (q.level or 0)
      if required > who.level then return "needs level " .. required end
      local max = r.maxLevel or 0
      if max > 0 and who.level > max then return "only up to level " .. max end
    end,
  },
  {
    "profession",
    function(_, r, who)
      local skill = r.skill
      if not skill or not skill[1] then return nil end
      local rank = who.skill(skill[1])
      if not rank then return "needs the profession with skill line " .. skill[1] end
      if rank < (skill[2] or 0) then
        return string.format("needs skill %d in skill line %d (you have %d)", skill[2], skill[1], rank)
      end
    end,
  },
  {
    "prerequisite",
    function(q, _, who)
      for _, id in ipairs(q.preQuestGroup or {}) do
        if not who.done(id) then return "needs quest " .. id .. " turned in first" end
      end
      local single = q.preQuestSingle or {}
      if #single == 0 then return nil end
      for _, id in ipairs(single) do
        if who.done(id) then return nil end
      end
      return "needs one of quests " .. table.concat(single, ", ") .. " turned in first"
    end,
  },
  {
    "item",
    function(q, _, who)
      local item = q.startItem
      if not (item and item.rewardOf and who.items) or (who.items(item.id) or 0) > 0 then return nil end
      return "needs "
        .. (item.name or ("item " .. item.id))
        .. ", the reward of quest "
        .. table.concat(item.rewardOf, " or ")
    end,
  },
  {
    "parent",
    function(_, r, who)
      local parent = r.parent
      if parent and parent > 0 and not who.inLog(parent) then
        return "needs quest " .. parent .. " in your quest log"
      end
    end,
  },
  {
    "chain",
    function(_, r, who)
      local nextQuest = r.nextInChain
      if nextQuest and nextQuest > 0 and (who.done(nextQuest) or who.inLog(nextQuest)) then
        return "you are past it: quest " .. nextQuest .. " is taken"
      end
    end,
  },
  {
    "exclusive",
    function(_, r, who)
      local taken = firstTaken(r.exclusiveTo, who)
      if taken then return "you took quest " .. taken .. " instead" end
    end,
  },
  {
    "spell",
    function(_, r, who)
      local spell = r.spell
      if not spell or spell == 0 or not who.knows then return nil end
      local known = who.knows(math.abs(spell))
      if spell > 0 and not known then return "needs spell " .. spell end
      if spell < 0 and known then return "not once you know spell " .. -spell end
    end,
  },
  {
    "disabled",
    function(_, r, who)
      local by = r.disabledBy
      if by and by > 0 and who.inLog(by) then return "closed while quest " .. by .. " is in your log" end
      local untilDone = r.untilDone
      if untilDone and untilDone > 0 and who.done(untilDone) then
        return "gone once quest " .. untilDone .. " is done"
      end
    end,
  },
  {
    "breadcrumb",
    function(_, r, who)
      local target = r.breadcrumbFor
      if target and target > 0 and (who.done(target) or who.inLog(target)) then
        return "the quest it leads to (" .. target .. ") is taken"
      end
    end,
  },
}

function Rules.Why(q, r, who)
  r = r or {}
  local out = {}
  for _, check in ipairs(CHECKS) do
    local reason = check[2](q, r, who)
    if reason then out[#out + 1] = { check[1], reason } end
  end
  return out
end

function Rules.Doable(q, r, who)
  r = r or {}
  for _, check in ipairs(CHECKS) do
    if check[2](q, r, who) then return false end
  end
  return true
end

-- QuestieDB enums: questFlags RAID 64, DAILY 4096, WEEKLY 32768; specialFlags REPEATABLE 1.
-- https://github.com/Questie/QuestieDB/blob/master/src/corrections/enum/quests.lua
local RAID, PERIODIC = 64, { 4096, 32768 }
-- The game's quest tag ids (QuestieDB.questTagIds) that mark a group quest.
-- https://github.com/Questie/Questie/blob/master/Database/QuestieDB.lua
local GROUP_TAGS = { [1] = true, [62] = true, [81] = true, [88] = true, [89] = true }

local function repeatable(r)
  if r.special and api.HasBit(r.special, 1) then return true end
  for _, f in ipairs(PERIODIC) do
    if r.flags and api.HasBit(r.flags, f) then return true end
  end
  return false
end

function Rules.Shown(q, r, who, filters, tag)
  r, filters = r or {}, filters or {}
  if who.blacklist and who.blacklist[q.id] == "map" then return false end
  local level = q.level or 0
  if not filters.trivial and level > 0 and level < who.level - (filters.greenRange or 5) then return false end
  if not filters.repeatable and repeatable(r) then return false end
  if not filters.group and (GROUP_TAGS[tag or 0] or (r.flags and api.HasBit(r.flags, RAID))) then return false end
  return true
end

local SUFFIX = { [1] = "+", [81] = "D", [62] = "R", [88] = "R", [89] = "R", [85] = "H", [83] = "++", [82] = "W" }

function Rules.TagSuffix(tag) return SUFFIX[tag or 0] or "" end

function Rules.LevelTag(level, tag) return "[" .. tostring(level or "?") .. Rules.TagSuffix(tag) .. "] " end

-- Forever's lowest quest XP share, in tenths: a quest far below the player still pays half (installed Questie
-- QuestieXP.lua:67-77, "On Forever the fractions are 100% 80% 60% 50%"; 13 measured turn-ins, tests/lua/quest-rules.spec.lua).
Rules.XP_FLOOR = 5

--- The experience a quest gives at `playerLevel`: the base XP times the level penalty (2 * (questLevel - playerLevel)
--- + 20, kept within `floor` (default XP_FLOOR) ..10, over 10), rounded as the server rounds it; 0 at maxLevel.
--- Dungeon quests paid more than this in the two turn-ins measured; that is not modeled until more confirm it.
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

function Rules.ItemSource(o, npc, rate)
  if o.kind ~= "item" then return nil end
  local npcs, objects = {}, o.objects or {}
  for _, id in ipairs(o.npcs or {}) do
    local row = npc(id)
    if row then
      npcs[#npcs + 1] = {
        id = row.id,
        name = row.name,
        rank = row.rank,
        points = row.points,
        paths = row.paths,
        rate = rate and rate(id) or nil,
      }
    end
  end
  local n, m = #npcs, #objects
  if n + m == 0 then return nil end
  return { kind = (n == 0 and "object") or (n == 1 and m == 0 and "npc") or "drop", npcs = npcs, objects = objects }
end

Rules.HIGH_VALUE, Rules.LOW_SHARE = 200, 0.04

local function money(copper)
  local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
  local parts = {}
  if g > 0 then parts[#parts + 1] = g .. "g" end
  if s > 0 then parts[#parts + 1] = s .. "s" end
  if c > 0 or #parts == 0 then parts[#parts + 1] = c .. "c" end
  return table.concat(parts, " ")
end

--- Whether a quest is gray for the player: the game's own difficulty for it when the client gives one
--- (ClientApi.QuestDifficulty, as installed Questie prefers it: "level-based estimates can disagree"), else its level
--- below playerLevel minus `greenRange` (default the game's, else 5). A quest of unknown level is never gray by level.
function Rules.IsGray(questId, questLevel, playerLevel, greenRange)
  local difficulty = questId and api.QuestDifficulty and api.QuestDifficulty(questId)
  if difficulty then return difficulty == "trivial" end
  if not questLevel or questLevel <= 0 then return false end
  local range = greenRange or (api.QuestGreenRange and api.QuestGreenRange()) or 5
  return questLevel < playerLevel - range
end

function Rules.Difficulty(questId, questLevel, playerLevel, greenRange)
  local native = questId and api.QuestDifficulty and api.QuestDifficulty(questId)
  if native then return native end
  if questLevel == -1 then questLevel = playerLevel end
  if not questLevel or questLevel <= 0 then return nil end
  local diff = questLevel - playerLevel
  if diff >= 5 then return "impossible" end
  if diff >= 3 then return "difficult" end
  if diff >= -2 then return "fair" end
  if -diff <= (greenRange or 5) then return "easy" end
  return "trivial"
end

local function gray(level, who, id) return Rules.IsGray(id, level, who.level, who.greenRange or 5) end

local function progressed(q)
  local p = q.progress
  return p and (p.done or 0) > 0 and string.format("%d/%d done", p.done, p.of or 0) or nil
end

local function onTheWay(q)
  local what = (q.near and q.endNear and "its objectives and turn-in are")
    or (q.near and "its objectives are")
    or (q.endNear and "its turn-in is")
  if not what then return nil end
  local done = progressed(q)
  return (done and (done .. ", ") or "") .. what .. " on your way"
end

function Rules.Triage(q, who)
  if q.kept and not q.complete then return "keep", "you chose to keep it" end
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
  if reward.upgrade then
    local from = reward.upgradeFrom and (" from level " .. reward.upgradeFrom) or ""
    return "keep", "reward " .. reward.upgrade .. " is an upgrade" .. from
  end
  if reward.unsettled then return "keep", "reward " .. reward.unsettled .. " may be better than its score says" end
  if reward.rare then return "keep", "reward " .. reward.rare .. " is rare or better" end
  if (reward.value or 0) >= Rules.HIGH_VALUE * who.level then return "keep", "reward worth " .. money(reward.value) end
  for _, f in ipairs(q.followers or {}) do
    if f.onRoute then return "keep", "leads to " .. f.name .. ", on the route" end
  end
  for _, f in ipairs(q.followers or {}) do
    if f.level and f.level > (q.level or 0) and not gray(f.level, who, f.id) then
      return "keep", string.format("leads to %s (level %d)", f.name, f.level)
    end
  end
  if not q.level or q.level <= 0 then return "keep", "its level is not known" end
  local isGray = gray(q.level, who, q.id)
  local low = isGray or (q.xp > 0 and (who.needed or 0) > 0 and q.xp < Rules.LOW_SHARE * who.needed)
  if not low then
    local worth = q.xp > 0 and ("worth " .. q.xp .. " xp") or ("not grey (level " .. q.level .. ")")
    return "keep", q.worth == false and (worth .. ", not on your way now") or worth
  end
  if who.keepAll then return "keep", "you play to complete everything" end
  if q.onRoute == nil then return "keep", "no route to compare with" end
  local way = q.worth ~= false and onTheWay(q)
  if way then return "keep", way end
  local done = progressed(q)
  done = done and (", " .. done) or ""
  if isGray then
    return "abandon", "grey" .. (q.xp > 0 and (", " .. q.xp .. " xp") or "") .. ", off the route" .. done
  end
  local why = q.near and "too little for the time" or "its objectives far from it"
  return "abandon", string.format("low xp (%d), off the route, %s", q.xp, why) .. done
end

function Rules.DoneWith(q, judged)
  for _, other in ipairs(judged) do
    if other.bucket == "keep" and other.q.inside and other.q.place == q.place then
      for _, a in ipairs(other.q.finishers or {}) do
        for _, b in ipairs(q.finishers or {}) do
          if a == b then return other.q end
        end
      end
    end
  end
  return nil
end

ns.QuestRules = Rules
ns.Boot:Step("Features\\Quests\\Rules.lua")
