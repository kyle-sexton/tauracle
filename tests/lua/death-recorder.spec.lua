-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Combat.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Settings/Options.lua
-- loads: addon/Tauracle/Features/Quests/Options.lua
-- loads: addon/Tauracle/Features/Survival/Options.lua
-- loads: addon/Tauracle/Display/MapPins.lua
-- loads: addon/Tauracle/Features/Quests/Objectives.lua
-- loads: addon/Tauracle/Sources/RestedXP/Survival.lua
-- loads: addon/Tauracle/Features/Survival/Recorder.lua
-- loads: addon/Tauracle/Features/Survival/Dangers.lua
-- json: tests/fixtures/deaths/over-level-pull.json OVER_LEVEL_PULL
-- json: tests/fixtures/deaths/fall.json FALL
-- json: tests/fixtures/deaths/group.json GROUP_DEATH

local ns = __addon_ns
local api = ns.ClientApi
local Recorder = ns.DeathRecorder

ns.RXPEmergency = { items = {}, spells = {} }
ns.RXPDangers = {}
TauracleJournal = nil
ns.Journal:Init()
ns.Settings:Use(ns.SettingsAdapters.Memory.New())

local fixture, event = nil, nil
api.Now = function() return 5000 end
api.InCombat = function() return false end
api.PlayerMapPosition = function() return 1441, 0.5, 0.5 end
api.CombatLogEvent = function() return table.unpack(event, 2) end
api.PlayerGuid = function() return fixture.player.guid end
api.PlayerLevel = function() return fixture.player.level end
api.PlayerClass = function() return fixture.player.class end
api.FormName = function() return fixture.player.form end
api.PlayerMaxima = function() return fixture.player.healthMax, fixture.player.manaMax end
api.ZoneText = function() return fixture.player.zone end
api.SubZoneText = function() return fixture.player.subzone end
api.VisibleUnits = function() return fixture.visible end
api.GroupSnapshot = function() return fixture.group or { grouped = false } end
api.UnitBrief = function(unit) return fixture.briefs[unit] end
api.SpellName = function(id) return ({ [5185] = "Healing Touch", [774] = "Rejuvenation" })[id] end
api.PlayerWorldPosition = function() return 100, 100, 1 end
ns.Plan.Get = function()
  return {
    macros = { { name = "TAUR_Heal", body = "#showtooltip\n/cast [mod:shift,@player] {774}; [@player] {5185}" } },
  }
end
ns.Plan.Spec = function() return "feral" end
ns.Sources = {
  Ask = function(_, port, method, arg)
    if port == "QuestSource" and method == "Npc" then
      local npc = fixture.npcs[tostring(arg)]
      return npc and { value = npc } or nil
    end
    if port == "TravelSource" and method == "SpiritHealers" and arg == 1 then
      return { value = { { x = 100, y = 240, name = "Spirit Healer" } } }
    end
    return nil
  end,
}

local function start(f)
  fixture = f
  Recorder:Reset()
  ns.Events:Dispatch("PLAYER_LOGIN")
end
local function log(e)
  event = e
  ns.Events:Dispatch("COMBAT_LOG_EVENT_UNFILTERED")
end
local function play(f)
  start(f)
  local errors = api.ErrorCount()
  for _, e in ipairs(f.events) do
    if e[1] == "CLEU" then
      log(e)
    else
      ns.Events:Dispatch(e[1])
    end
  end
  expect(api.ErrorCount()).to_equal(errors)
  local entry = TauracleJournal.entries[#TauracleJournal.entries]
  expect(entry.kind).to_equal("death")
  return entry.data.record
end

describe("The death recorder", function()
  it("records a 3-mob over-level pull: attackers by damage with levels from the nameplate and QuestieDB", function()
    local r = play(OVER_LEVEL_PULL)
    expect(r.verdict).to_equal("3 mobs: Steelsnap (30, +2), 2 Pesterhide Snarler (29, +1); 30 s fight; Panic not used")
    expect(r.causes).to_equal({ "over-level", "multi-pull", "add" })
    expect({ r.seconds, r.taken, r.hits, r.healed, r.log }).to_equal({ 30, 995, 8, 300, 14 })
    local a = r.attackers
    expect({ #a, a[1].name, a[1].level, a[1].from, a[1].damage, a[1].hits, a[1].biggest, a[1].spell, a[1].first }).to_equal({
      3,
      "Steelsnap",
      30,
      "unit",
      740,
      5,
      240,
      "Bite",
      0,
    })
    expect({ a[2].damage, a[2].hits, a[2].biggest, a[2].spell, a[2].first, a[2].level, a[2].from, a[2].rank }).to_equal({
      165,
      2,
      85,
      "melee",
      16,
      29,
      "db",
      "normal",
    })
    expect({ a[3].damage, a[3].first, a[3].npcId }).to_equal({ 90, 18, 9002 })
    expect(r.killer).to_equal({ name = "Steelsnap", spell = "Bite", amount = 240, overkill = 45 })
    expect(r.pressed).to_equal({ panic = 0, heal = 1 })
    expect(r.casts).to_equal({
      { name = "Claw", n = 1 },
      { name = "Healing Touch", n = 1 },
      { name = "Rip", n = 0, failed = 1 },
    })
    expect(r.debuffs).to_equal({ { name = "Rend", from = "Pesterhide Snarler" } })
    expect({ r.level, r.class, r.spec, r.form, r.zone, r.subzone, r.healthMax, r.healerYards, r.group.kind }).to_equal({
      28,
      "DRUID",
      "feral",
      "Cat Form",
      "Thousand Needles",
      "Darkcloud Pinnacle",
      1200,
      140,
      "solo",
    })
  end)

  it("keeps only the last 20 seconds in the timeline, seconds before the death", function()
    local r = play(OVER_LEVEL_PULL)
    local t = r.timeline
    expect({ #t, t[1].t, t[1].k, t[1].who, t[1].amount }).to_equal({ 13, -20, "hit", "Steelsnap", 120 })
    expect({ t[11].k, t[11].what, t[11].over }).to_equal({ "failed", "Rip", "Not enough energy" })
    expect({ t[12].t, t[12].what, t[12].amount, t[12].over, t[13].k }).to_equal({ 0, "Bite", 240, 45, "died" })
  end)

  it("records a fall as the cause with no mob and no Panic line", function()
    local r = play(FALL)
    expect(r.verdict).to_equal("Fell: 312 falling damage")
    expect(r.causes).to_equal({ "fall" })
    expect(r.killer).to_equal({ spell = nil, amount = 312, overkill = 140, env = "FALLING" })
    expect({ #r.attackers, r.env.FALLING, r.seconds }).to_equal({ 0, 312, 0 })
  end)

  it("records a group death with the party's levels and state, and a potion as Panic", function()
    local r = play(GROUP_DEATH)
    expect(r.verdict).to_equal("1 mob: Ogre Brute (22, +2, elite); 12 s fight; Panic used 1x; in a party of 3")
    expect(r.causes).to_equal({ "over-level", "elite", "group" })
    expect(r.group).to_equal({
      kind = "party",
      size = 3,
      members = {
        { level = 21, class = "PRIEST", health = 40 },
        { level = 19, class = "MAGE", dead = true },
      },
    })
    expect({ r.taken, r.healed, r.attackers[1].damage, r.attackers[1].rank, r.pressed.panic, r.pressed.heal }).to_equal({
      1070,
      160,
      1070,
      "elite",
      1,
      0,
    })
  end)

  it("starts a new fight after leaving combat, so an old fight's mobs are not blamed", function()
    start(OVER_LEVEL_PULL)
    log(OVER_LEVEL_PULL.events[2])
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    log({
      "CLEU",
      995,
      "ENVIRONMENTAL_DAMAGE",
      false,
      "",
      "",
      0,
      0,
      "Player-1-0000AAAA",
      "Turok",
      1297,
      0,
      "LAVA",
      500,
      20,
      4,
    })
    local r = Recorder:Close()
    expect({ #r.attackers, r.taken, r.verdict, r.causes[1] }).to_equal({ 0, 500, "Killed by lava", "environment" })
  end)

  it("keeps one fight when combat starts again before the next hit, and starts a new one once combat ended", function()
    start(OVER_LEVEL_PULL)
    local function lava(t)
      log({
        "CLEU",
        t,
        "ENVIRONMENTAL_DAMAGE",
        false,
        "",
        "",
        0,
        0,
        "Player-1-0000AAAA",
        "Turok",
        1297,
        0,
        "LAVA",
        100,
        0,
        4,
      })
    end
    ns.Events:Dispatch("PLAYER_REGEN_DISABLED")
    lava(1000)
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    ns.Events:Dispatch("PLAYER_REGEN_DISABLED")
    lava(1001)
    local joined = Recorder.fight.hits
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    lava(1002)
    expect({ joined, Recorder.fight.hits }).to_equal({ 2, 1 })
    Recorder:Close()
  end)

  it("lists attackers by damage when the ones who hit first did the least", function()
    start(OVER_LEVEL_PULL)
    for i = 1, 6 do
      log({
        "CLEU",
        1000 + i,
        "SWING_DAMAGE",
        false,
        "Creature-0-1-1-1-910" .. i .. "-0000000001",
        "Mob " .. i,
        2632,
        0,
        "Player-1-0000AAAA",
        "Turok",
        1297,
        0,
        i * 10,
        -1,
        1,
      })
    end
    local damage = {}
    for i, a in ipairs(Recorder:Close().attackers) do
      damage[i] = a.damage
    end
    expect(damage).to_equal({ 60, 50, 40, 30, 20, 10 })
  end)

  it("ignores events between other units", function()
    start(OVER_LEVEL_PULL)
    log({
      "CLEU",
      1000,
      "SWING_DAMAGE",
      false,
      "Creature-0-1-1-1-9001-0000000001",
      "Steelsnap",
      2632,
      0,
      "Player-1-0000DDDD",
      "Other",
      1297,
      0,
      99,
      -1,
      1,
    })
    expect({ Recorder.count, Recorder.fight }).to_equal({ 0, nil })
  end)
end)

describe("The recorder's memory", function()
  it("stays within SLOTS timeline events, MAX_ATTACKERS attackers and a flat heap over 20000 events", function()
    start(OVER_LEVEL_PULL)
    local function hits(from, n)
      for i = from, from + n - 1 do
        log({
          "CLEU",
          i * 0.01,
          "SPELL_DAMAGE",
          false,
          "Creature-0-1-1-1-9100-" .. (i % 40),
          "Mob " .. (i % 40),
          2632,
          0,
          "Player-1-0000AAAA",
          "Turok",
          1297,
          0,
          1,
          "Strike " .. (i % 7),
          1,
          10,
          -1,
          1,
        })
      end
    end
    hits(1, 1000)
    collectgarbage("collect")
    local before = collectgarbage("count")
    hits(1001, 19000)
    collectgarbage("collect")
    local grown = collectgarbage("count") - before
    expect({ Recorder.count, #Recorder:Recent(), Recorder.fight.attackerCount }).to_equal({ 200, 200, 16 })
    expect(grown < 16).to_equal(true)
  end)
end)

describe("The Tools tab's Deaths section", function()
  local clock = function(t) return "t" .. t end
  it("lists the newest deaths first with their verdicts, skipping deaths recorded without one", function()
    local entries = {
      {
        time = 1,
        kind = "death",
        data = { record = { zone = "Mulgore", subzone = "Red Rocks", verdict = "Fell: 312 falling damage" } },
      },
      { time = 2, kind = "death", data = {} },
      { time = 3, kind = "level-up", data = {} },
      {
        time = 4,
        kind = "death",
        data = { record = { zone = "The Barrens", subzone = "", verdict = "1 mob: Ogre Brute (22, +2, elite)" } },
      },
    }
    expect(Recorder:Sections(entries, clock)).to_equal({
      {
        title = "Deaths",
        lines = {
          "t4 The Barrens: 1 mob: Ogre Brute (22, +2, elite)",
          "t1 Red Rocks: Fell: 312 falling damage",
        },
      },
    })
  end)

  it("lists a death saved without a record by its time and the danger near it", function()
    local entries = {
      { time = 5, kind = "death", data = { danger = "none" } },
      { time = 6, kind = "death", data = { danger = "3 centaurs (30)" } },
    }
    expect(Recorder:Sections(entries, clock)).to_equal({
      {
        title = "Deaths",
        lines = {
          "t6: no fight details saved; nearby: 3 centaurs (30)",
          "t5: no fight details saved",
        },
      },
    })
  end)

  it("says the client hides the combat log when the recorder saw none of it", function()
    Recorder:Reset()
    expect(Recorder:Close().verdict).to_equal("This client hides the combat log, so the attackers are not known")
    expect(Recorder.Verdict({ log = 4 })).to_equal("No attacker seen")
  end)

  it(
    "says no deaths are recorded when none are",
    function()
      expect(Recorder:Sections({}, clock)).to_equal({ { title = "Deaths", lines = { "No deaths recorded yet." } } })
    end
  )
end)
