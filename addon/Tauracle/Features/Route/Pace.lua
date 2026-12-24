local _, ns = ...

local api = ns.ClientApi

local Pace = {}

Pace.RIDING = 762
Pace.FORMS = { [783] = 40, [2645] = 40, [5118] = 30 }
Pace.CAT, Pace.SWIFTNESS = 768, 15
Pace.MOUNTS = {
  [453] = { 60, 75 },
  [454] = { 100, 150 },
  [455] = { 60, 75, 825 },
  [456] = { 100, 150, 825 },
  [457] = { 60, 75, 828 },
  [458] = { 100, 150, 828 },
  [459] = { 60, 75, 826 },
  [460] = { 100, 150, 826 },
  [461] = { 60, 75, 10861 },
  [462] = { 100, 150, 10861 },
  [463] = { 60, 75, 18995 },
  [464] = { 100, 150, 18995 },
  [465] = { 60, 75, 10907 },
  [466] = { 100, 150, 10907 },
  [467] = { 60, 75, 10906 },
  [468] = { 100, 150, 10906 },
  [469] = { 60, 75, 824 },
  [470] = { 100, 150, 824 },
  [471] = { 60, 0 },
  [472] = { 100, 0 },
  [473] = { 100, 150, 1285849 },
  [474] = { 60, 75, 1285849 },
  [475] = { 60, 0 },
  [476] = { 100, 150 },
  [485] = { 60, 75 },
  [487] = { 100, 150 },
  [488] = { 100, 150 },
}

Pace.SWIFT_RIDING = { [485] = 150 }
Pace.HOP, Pace.INSIDE = 100, 300
Pace.BUILDS = { Tauren = { gain = 2, every = 5, most = 60 } }
Pace.CHAIN, Pace.RECENT, Pace.LEAST, Pace.LOOK = 180, 50, 10, 300

Pace.BASIS = {
  forms = "data: Forever client spells, percent over a run kept up outdoors: Travel Form 783, Ghost Wolf 2645, Aspect of the Cheetah 5118",
  swiftness = "data: Feral Swiftness (17002) speeds Cat Form by 15 percent at its first rank (ForeverDB) and 30 at its second (Forever client spell)",
  mounts = "data: Forever client mount capabilities, mount type = percent over a run, riding skill, race riding spell (Pace.SWIFT_RIDING: the riding skill at which a type goes 100 percent); type 241 is left out: it is ridden in Ahn'Qiraj only",
  builds = "data: Plainsrunning (1259918), client effect rows: 2 percent for every 5 seconds of movement, up to 60; Blizzard's notes of 2026-10-26: not while mounted. Of two speed boosts only the higher counts (players' reports, https://www.wowhead.com/forever/news=383597; UNVERIFIED in the game: /run print(GetUnitSpeed('player')) after three minutes of running, on foot and in a form)",
  hop = "judgment: a hop under 100 yards is not worth a form or a 3 second mount cast",
  inside = "judgment: about 300 yards lead out of a building or cave before the character can ride",
  chain = "judgment: a fight starting within 3 minutes of the last kill counts from that kill to its own last one, shared by the mobs that died in it, each at its share of an even mob (Fill.KillSeconds); an elite or a mob never seen tells nothing",
  least = "judgment: ten chained kills before the character's own pace is trusted, the latest fifty weighed",
}

function Pace.Speed(who, run)
  local best = 0
  for spell, percent in pairs(Pace.FORMS) do
    if percent > best and who.knows(spell) then best = percent end
  end
  if who.swiftness > 0 and who.knows(Pace.CAT) then
    best = math.max(best, Pace.SWIFTNESS * math.min(2, who.swiftness))
  end
  for _, m in ipairs(who.mounts) do
    local kind = Pace.MOUNTS[m.type]
    local swift = Pace.SWIFT_RIDING[m.type]
    local percent = kind and (swift and who.riding >= swift and 100 or kind[1]) or 0
    if
      percent > best
      and (not m.faction or m.faction == who.faction)
      and (m.usable or (who.riding >= kind[2] and (not kind[3] or who.knows(kind[3]))))
    then
      best = percent
    end
  end
  return run * (100 + best) / 100
end

function Pace.Seconds(yards, speed, run, indoors, builds)
  local afoot = math.min(yards, indoors and Pace.INSIDE or Pace.HOP)
  if not builds then return afoot / run + (yards - afoot) / speed end
  local seconds, gone, percent = 0, 0, 0
  while gone < yards do
    local built = run * (100 + percent) / 100
    local ends, now = yards, math.max(speed, built)
    if gone < afoot then
      ends, now = afoot, built
    end
    local left = percent < builds.most and builds.every - seconds % builds.every or math.huge
    local spent = math.min((ends - gone) / now, left)
    seconds, gone = seconds + spent, spent < left and ends or gone + spent * now
    if spent == left then percent = math.min(builds.most, percent + builds.gain) end
  end
  return seconds
end

local SWIFTNESS = "Feral Swiftness"
local TTL = 10
local live = {}

function Pace:Live(run)
  if api.InInstance and api.InInstance() then return run end
  local now = api.Now()
  if not (live.at and now - live.at < TTL and live.run == run) then
    local talents = api.TalentRanks and api.TalentRanks() or {}
    live = {
      at = now,
      run = run,
      speed = Pace.Speed({
        knows = api.KnownSpell or function() return false end,
        riding = api.SkillRank and api.SkillRank(Pace.RIDING) or 0,
        mounts = api.KnownMounts and api.KnownMounts() or {},
        faction = api.PlayerFaction(),
        swiftness = talents[SWIFTNESS] or 0,
      }, run),
    }
  end
  return live.speed
end

local ELITE = { elite = true, rareelite = true, worldboss = true }

local function share(kill)
  if not (kill.mobLevel and kill.level) or ELITE[kill.rank] then return nil end
  return ns.RouteFill.KillSeconds(kill.mobLevel, kill.level, 1)
end

local function fights(kills)
  local out, f = {}, nil
  for _, e in ipairs(kills) do
    local kill = e.data
    if not (f and kill.fight and f.key == kill.fight and e.time - f.last <= Pace.CHAIN) then
      f = { key = kill.fight, first = e.time, last = e.time, n = 0, share = 0, grouped = kill.size ~= nil }
      out[#out + 1] = f
    end
    local part = share(kill)
    f.last, f.n, f.share = e.time, f.n + 1, part and f.share and f.share + part or nil
  end
  return out
end

function Pace.KillSamples(kills, grouped)
  local all, last = {}, nil
  for _, f in ipairs(fights(kills)) do
    if last and f.share and f.grouped == grouped and f.first - last <= Pace.CHAIN and f.last > last then
      for _ = 1, f.n do
        all[#all + 1] = (f.last - last) / f.share
      end
    end
    last = f.last
  end
  local out = {}
  for i = math.max(1, #all - Pace.RECENT + 1), #all do
    out[#out + 1] = all[i]
  end
  return out
end

local function median(list)
  if #list < Pace.LEAST then return nil end
  table.sort(list)
  return list[math.floor(#list / 2) + 1]
end

local killed = {}

function Pace:Kill()
  local now = api.Now()
  if not (killed.at and now - killed.at < TTL) then
    local entries, newest, kills = ns.Journal.store and ns.Journal.store.entries or {}, {}, {}
    for i = #entries, 1, -1 do
      if entries[i].kind == "kill-xp" then newest[#newest + 1] = entries[i] end
      if #newest >= Pace.LOOK then break end
    end
    for i = #newest, 1, -1 do
      kills[#kills + 1] = newest[i]
    end
    local alone = median(Pace.KillSamples(kills, false))
    killed = { at = now, alone = alone, grouped = median(Pace.KillSamples(kills, true)) or alone }
  end
  local group = api.GroupSnapshot and api.GroupSnapshot()
  return group and group.grouped and killed.grouped or killed.alone
end

ns.RoutePace = Pace
ns.Boot:Step("Features\\Route\\Pace.lua")
