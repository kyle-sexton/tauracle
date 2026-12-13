local _, ns = ...

local api = ns.ClientApi

local Pace = {}

Pace.RIDING = 762
Pace.FORMS = { [783] = 40, [2645] = 40, [5118] = 30 }
Pace.CAT, Pace.SWIFTNESS = 768, 15
Pace.MOUNTS = {
  [453] = { 60, 75 }, [454] = { 100, 150 }, [455] = { 60, 75, 825 }, [456] = { 100, 150, 825 }, [457] = { 60, 75, 828 },
  [458] = { 100, 150, 828 }, [459] = { 60, 75, 826 }, [460] = { 100, 150, 826 }, [461] = { 60, 75, 10861 },
  [462] = { 100, 150, 10861 }, [463] = { 60, 75, 18995 }, [464] = { 100, 150, 18995 }, [465] = { 60, 75, 10907 },
  [466] = { 100, 150, 10907 }, [467] = { 60, 75, 10906 }, [468] = { 100, 150, 10906 }, [469] = { 60, 75, 824 },
  [470] = { 100, 150, 824 }, [471] = { 60, 0 }, [472] = { 100, 0 }, [473] = { 100, 150, 1285849 }, [474] = { 60, 75, 1285849 },
  [476] = { 100, 150 }, [485] = { 60, 75 }, [487] = { 100, 150 }, [488] = { 100, 150 },
}

Pace.HOP, Pace.INSIDE = 100, 300

Pace.BASIS = {
  forms = "data: Forever client spells, percent over a run kept up outdoors: Travel Form 783, Ghost Wolf 2645, Aspect of the Cheetah 5118",
  swiftness = "data: Forever client spell 17002 speeds Cat Form by 30 percent at its last rank; UNVERIFIED: half of it at the first of its two (in Cat Form, running: /run print(GetUnitSpeed('player') / 7))",
  mounts = "data: Forever client mount capabilities, mount type = percent over a run, riding skill, race riding spell; type 241 is left out: it is ridden in Ahn'Qiraj only",
  hop = "judgment: a hop under 100 yards is not worth a form or a 3 second mount cast",
  inside = "judgment: about 300 yards lead out of a building or cave before the character can ride",
}

function Pace.Speed(who, run)
  local best = 0
  for spell, percent in pairs(Pace.FORMS) do
    if percent > best and who.knows(spell) then best = percent end
  end
  if who.swiftness > 0 and who.knows(Pace.CAT) then best = math.max(best, Pace.SWIFTNESS * math.min(2, who.swiftness)) end
  for _, m in ipairs(who.mounts) do
    local kind = Pace.MOUNTS[m.type]
    if kind and kind[1] > best and (not m.faction or m.faction == who.faction)
      and (m.usable or (who.riding >= kind[2] and (not kind[3] or who.knows(kind[3])))) then
      best = kind[1]
    end
  end
  return run * (100 + best) / 100
end

function Pace.Seconds(yards, speed, run, indoors)
  local afoot = math.min(yards, indoors and Pace.INSIDE or Pace.HOP)
  return afoot / run + (yards - afoot) / speed
end

local SWIFTNESS = "Feral Swiftness"
local TTL = 10
local live = {}

function Pace:Live(run)
  if api.InInstance and api.InInstance() then return run end
  local now = api.Now()
  if not (live.at and now - live.at < TTL and live.run == run) then
    local talents = api.TalentRanks and api.TalentRanks() or {}
    live = { at = now, run = run, speed = Pace.Speed({ knows = api.KnownSpell or function() return false end,
      riding = api.SkillRank and api.SkillRank(Pace.RIDING) or 0, mounts = api.KnownMounts and api.KnownMounts() or {},
      faction = api.PlayerFaction(), swiftness = talents[SWIFTNESS] or 0 }, run) }
  end
  return live.speed
end

ns.RoutePace = Pace
ns.Boot:Step("Features\\Route\\Pace.lua")
