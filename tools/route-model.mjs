export const XP_TO_LEVEL = [
  0, 400, 900, 1400, 2100, 2800, 3600, 4500, 5400, 6500, 7600, 8800, 10100, 11400, 12900, 14400,
  16000, 17700, 19400, 21300, 23200, 25200, 27300, 29400, 31700, 34000, 36400, 38900, 41400, 44300,
  47400, 50800, 54500, 58600, 62800, 67100, 71600, 76100, 80800, 85700, 90700, 95800, 101000,
  106300, 111800, 117500, 123200, 129100, 135100, 141200, 147500, 153900, 160400, 167100, 173900,
  180800, 187900, 195000, 202300, 209800,
];

export const MODEL = {
  levelXp: {
    label: "measured",
    value: "XP_TO_LEVEL",
    basis:
      "levels 24-28 match Turok's leveling tracker (quest + kill + other per finished level, and its 41400 at 28); the rest UNVERIFIED on Forever",
    check:
      'note UnitXPMax("player") (the bar\'s total) at each new level; the leveling tracker keeps it per level in TauracleCharacter.leveling',
  },
  questXp: {
    label: "measured",
    value: null,
    from: "Features/Quests/Rules.lua Rules.Xp over the store's base xp (Wowhead list, data/forever/store/quest.jsonl extra.xp), else QuestieDB QuestXP",
    basis:
      "Rules.XP_FLOOR is measured (13 turn-ins); the base amounts are Forever data; 7 of Turok's turn-ins at 28 match their prediction exactly (tools/calibrate.mjs, 2026-12-09)",
    check: "none needed beyond Rules.XP_FLOOR's own spec",
  },
  mobXp: {
    label: "measured",
    value: null,
    from: "Fill.MobXp",
    basis:
      "exact on the solo kills in Turok's chat log at 24-28, mobs 5 below to 2 above (Fill.BASIS.mobXp); other levels and elites UNVERIFIED on Forever. The walk counts no rested experience, which doubles kills (Fill.BASIS.rested)",
    check:
      "node tools/calibrate.mjs --character <name> at another level (kill-xp entries: experience over Fill.MobXp)",
  },
  killSeconds: {
    label: "judged",
    value: null,
    from: "Fill.KILL_SECONDS, Fill.KillSeconds",
    basis:
      "UNVERIFIED judgment: 35 seconds to kill and recover per even mob, less for lower mobs (Fill.BASIS.kill, killLevel); in the game the route uses the character's own kills once ten are logged (Pace:Kill)",
    check:
      "grind a few minutes, /reload, then node tools/calibrate.mjs --character <name> (seconds an even mob); route-bench --kill-seconds shows whether the 1-30 comparison depends on it",
  },
  itemKills: {
    label: "sourced",
    value: null,
    from: "Fill.ITEM_KILLS and the QuestSource drop rate",
    basis: "drop rates from the data; UNVERIFIED judgment: 2 kills an item where it has none",
    check: "count kills per quest item on a collect quest",
  },
  objectSeconds: {
    label: "judged",
    value: null,
    from: "Fill.OBJECT_SECONDS",
    basis: "UNVERIFIED judgment: 20 seconds to reach and loot a quest object",
    check: "time a few object loots",
  },
  count: {
    label: "sourced",
    value: null,
    from: "the store requirement amount (Wowhead tooltips name one only above 1, so a named requirement with none is 1), else Fill.COUNT",
    basis:
      "UNVERIFIED judgment: an objective the store names no requirement for asks for 8 (Fill.BASIS.count)",
    check: "read the count in the quest log",
  },
  walkSpeed: {
    label: "judged",
    value: null,
    from: "Route.WALK_SPEED (7 yards a second, on foot; --pace uses the character's form or mount as the game does, Pace.Speed), straight lines",
    basis:
      "UNVERIFIED: run speed 7 yd/s; straight lines ignore terrain, so walking is a lower bound; Turok's journal (28 moves between route steps, tools/calibrate.mjs, 2026-12-09) has short hops of 6.2-7.3 yd/s, consistent with 7, and longer ones up to 15 that unlogged flights or a mount explain",
    check:
      'time a run between two map points of known distance (/run local m=C_Map.GetBestMapForUnit("player") print(m,C_Map.GetPlayerMapPosition(m,"player"):GetXY()) at each end); route-bench --walk-speed shows whether the comparison depends on it',
  },
  flight: {
    label: "sourced",
    value: null,
    from: "Flights.Seconds (RestedXP flight times, else Flights.FLY_SPEED 19.5 yd/s), taken past Route.FLY_FROM (800 yards) when the two flight masters are known",
    basis:
      "flight times are RestedXP data; FLY_SPEED is their median; 3 of Turok's flights took within 1 s of the data's time (tools/calibrate.mjs, 2026-12-09)",
    check: "time a flight the data has no time for",
  },
  learnYards: {
    label: "judged",
    value: 400,
    basis:
      "judgment: a flight path counts as learned once the walk passes within Port.TURNIN_DETOUR (400 yards) of its master, the detour Tauracle's flight path stops take",
    check: "none: a model choice, the same for both routes",
  },
  crossingSeconds: {
    label: "judged",
    value: 300,
    basis:
      "UNVERIFIED judgment: five minutes for a boat or zeppelin crossing (walk to the dock, wait, ride)",
    check: "time three crossings door to door",
  },
  talkSeconds: {
    label: "judged",
    value: 10,
    basis:
      "UNVERIFIED judgment: ten seconds to accept or hand in one quest at a giver already reached",
    check: "time a few accepts and turn-ins",
  },
  objectiveCap: {
    label: "judged",
    value: 3600,
    basis:
      "judgment: no objective takes over an hour; a slower estimate is data the model cannot read (a pickpocketed item, a unique item's chance drop), the same for both routes",
    check: "time the slowest objectives the bench reports (its trace) in the game",
  },
  stopYards: {
    label: "judged",
    value: 40,
    basis: "tools/route-audit.mjs NPC_YARDS: turn-ins within 40 yards of the last are one stop",
    check: "none: a model choice",
  },
  holds: {
    label: "sourced",
    option: "holds",
    value: null,
    from: "ThreatHolds:Held and RoutePort.Element, the addon's own code",
    basis:
      "the rule is the addon's; its pull scores are judged (Threat.BASIS), UNVERIFIED on Forever",
    check:
      "node tools/journal.mjs --character <name> --kind threat-hold names each held quest and its pull; stand at its spot and count what joins",
  },
  logLimit: {
    label: "measured",
    option: "log-limit",
    value: 40,
    basis: "C_QuestLog.GetMaxNumQuestsCanAccept() printed 40 in the client (1.60.1, 2026-12-13)",
    check: "/run print(C_QuestLog.GetMaxNumQuestsCanAccept())",
  },
  chains: {
    label: "sourced",
    option: "chains",
    value: null,
    from: "the route state's own Waits over QuestSource:Prerequisites",
    basis:
      "quest data: the quests one waits for, the one that must be in the log (339-342 need 338) and the ones that close it",
    check: "ask the giver before and after the quest it waits for",
  },
  mountLevel: {
    label: "sourced",
    option: "pace",
    value: 40,
    basis:
      'the store\'s first mounts and the "Your First Riding" quests need level 40; that the character has the gold by then is judged, UNVERIFIED (the store lists Apprentice Riding at 100 gold and a first mount at 20): --mount-level 61 runs without one',
    check: "ask the riding trainer at 40 and read the price",
  },
  riding: {
    label: "sourced",
    option: "pace",
    value: 75,
    basis: "Apprentice Riding (33388, ForeverDB): the skill a first mount asks for (Pace.MOUNTS)",
    check: "none: client data",
  },
  mountType: {
    label: "sourced",
    option: "pace",
    value: 485,
    basis: "Pace.MOUNTS: a mount that goes 60 percent over a run at riding 75",
    check: "none: client data",
  },
  swiftnessLevels: {
    label: "sourced",
    option: "pace",
    value: [18, 19],
    basis:
      "the feral druid plan takes Feral Swiftness at 18 and 19 (data/research/druid-feral.json); it counts once Cat Form is known, at 20",
    check: "open the talent window at 20",
  },
  spellLevels: {
    label: "sourced",
    option: "pace",
    value: null,
    from: "the level each travel form and tanking form is taught at (data/forever/store/spell.jsonl): Bear Form 10, Cat Form, Ghost Wolf and Aspect of the Cheetah 20, Travel Form 30, Dire Bear Form 40",
    basis: "ForeverDB and the client; trained the level it opens",
    check: "none: the trainer lists them",
  },
  deathSeconds: {
    label: "judged",
    option: "death-seconds",
    value: 180,
    basis:
      "the lost fight 57 s (measured, Turok's one recorded death), a ghost run of 640 yards at 7 yards a second 92 s (sourced: the median quest objective of level 10-59 to its nearest Spirit Healer, 2659 objectives; Turok's death was 687 yards away), about 30 s to recover (judged); a ghost's speed is UNVERIFIED on Forever",
    check:
      "time one death from the release to the next pull; the /run of walkSpeed at both ends of the ghost run",
  },
  deathShare: {
    label: "judged",
    option: "death-share",
    value: 0.1,
    basis:
      "a pull scoring s over the solo limit L kills with chance share x (1 - L / s): Threat.Score counts the damage a pull deals and L is the most a solo pull takes; 0.1 is Turok's 11 deaths over levels 1-27 against the 129.5 a share of 1 expects of the guide route walked past its holds (0.085, 2026-12-13): one character, part of it in a group, no cause recorded for 10 of them, and level by level the two do not match, so it compares orders and predicts no count; UNVERIFIED",
    check:
      "node tools/calibrate.mjs --character <name> --bench <json> sets the deaths his saves record beside the deaths the walk expects at the same levels",
  },
  grind: {
    label: "judged",
    value: null,
    from: "Fill.MobXp and Fill.KillSeconds of an even normal mob",
    basis: "UNVERIFIED, as mobXp and killSeconds",
    check: "as mobXp and killSeconds",
  },
};
