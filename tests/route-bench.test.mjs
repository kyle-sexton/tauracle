import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { addonRoot, loadConfig, repoRoot } from "../tools/config.mjs";
import { savePath } from "../tools/journal.mjs";
import { globalAsJson, readGlobals } from "../tools/lua.mjs";
import { raceClasses } from "../tools/races.mjs";
import { aggregateGuides, auditFaction, defaultFrames } from "../tools/route-audit.mjs";
import {
  AS_PLAYED,
  allStarts,
  bandRows,
  benchFaction,
  dropped,
  formatRules,
  formatRuns,
  MODEL,
  questChoice,
  RULES,
  spellLevels,
  storeFacts,
  summary,
} from "../tools/route-bench.mjs";
import { missingFiles, skipIf } from "./skip-if.mjs";

const STORE = join(repoRoot, "data", "forever", "store");
const frames = defaultFrames();
const noData = frames
  ? missingFiles(
      [
        join(addonRoot, "Tauracle_Data", "Quests.lua"),
        join(addonRoot, "Tauracle", "Generated", "Plan.lua"),
        join(addonRoot, "Tauracle_RouteHorde", "Route.lua"),
        join(addonRoot, "Tauracle_RouteHorde", "Aggregate.lua"),
        join(STORE, "quest.jsonl"),
        join(STORE, "npc.jsonl"),
      ],
      "node tools/route.mjs [--aggregate], tools/data.mjs, tools/plan.mjs",
    )
  : "missing the db2 UiMap tables (node tools/forever/db2.mjs)";

const run = (levels, quests = []) => ({ source: "route", from: 1, to: 30, levels, quests });
const level = (o) => ({
  seconds: 0,
  travel: 0,
  quest: 0,
  kill: 0,
  grind: 0,
  turnins: 0,
  stops: 0,
  zones: 0,
  crossings: 0,
  flights: 0,
  held: 0,
  accepts: 0,
  ...o,
});

test("a band sums its levels: hours, experience an hour, turn-ins a stop, and the shares ground and traveled", () => {
  const r = run({
    3: level({ seconds: 1800, travel: 900, quest: 600, kill: 300, turnins: 3, stops: 2 }),
    12: level({ seconds: 3600, grind: 1000, zones: 2 }),
  });
  const [low, mid, , all] = bandRows(r);
  assert.deepEqual(
    [low.band, low.hours, low.xpPerHour, low.perStop, low.travelShare, low.grindShare],
    ["1-9", 0.5, 1800, 1.5, 0.5, 0],
  );
  assert.deepEqual([mid.hours, mid.zones, mid.grindShare], [1, 2, 1]);
  assert.deepEqual([all.band, all.hours, all.xpPerHour, all.turnins], ["1-29", 1.5, 1900 / 1.5, 3]);
});

test("a run from below 30 to beyond it prints the levels from 30 as a band of their own", () => {
  const levels = { 12: level({ seconds: 3600 }), 35: level({ seconds: 7200 }) };
  const bands = (to) =>
    formatRuns("Horde", [{ ...run(levels), race: "Orc", class: "WARRIOR", to }])
      .split("\n")
      .map((l) => /^Orc WARRIOR \| (\d+-\d+) \| route \| (\S+)/.exec(l)?.slice(1).join(" "))
      .filter(Boolean);
  assert.deepEqual(bands(40), ["1-9 0.0", "10-19 1.0", "20-29 0.0", "30-39 2.0", "1-39 3.0"]);
  assert.deepEqual(bands(30), ["1-9 0.0", "10-19 1.0", "20-29 0.0", "1-29 1.0"]);
});

test("quests one route turns in and the other does not are ranked by experience an hour against the aggregate's median", () => {
  const q = (questId, xp, seconds) => ({ questId, xp, seconds, level: 10 });
  const route = run({}, [q(1, 1000, 3600), q(2, 3000, 360), q(3, 500, 3600)]);
  const aggregate = {
    ...run({}, [q(1, 1000, 3600), q(4, 100, 3600), q(5, 2000, 3600)]),
    source: "aggregate",
  };
  const c = questChoice(route, aggregate);
  assert.deepEqual(
    [c.both, c.routeOnly, c.aggregateOnly, c.aggregateMedianPerHour],
    [1, 2, 2, 1000],
  );
  assert.deepEqual(
    c.missingHighValue.map((x) => x.questId),
    [2],
  );
  assert.deepEqual(
    c.extraLowValue.map((x) => x.questId),
    [4],
  );
});

test("a race plays each class a quest for that race alone names, and a quest for several races proves nothing", () => {
  const quests = [
    { races: 16, classes: 2 },
    { races: 16, classes: 1 },
    { races: 2 ** 33, classes: 1 + 4 + 64 },
    { races: 2 + 16, classes: 256 },
    { races: 4, classes: 0 },
    { races: 2 ** 32, classes: 128 },
  ];
  assert.deepEqual(raceClasses(quests, "Horde"), [
    ["Scourge", "WARRIOR"],
    ["Scourge", "PALADIN"],
    ["Skyborne", "WARRIOR"],
    ["Skyborne", "HUNTER"],
    ["Skyborne", "SHAMAN"],
  ]);
  assert.deepEqual(raceClasses(quests, "Alliance"), [["Skyborne", "MAGE"]]);
});

const questDir = join(repoRoot, "data", "quests");
test(
  "on real data, every start of --all holds the pairs only Forever has and its own start map; a pair without one fails",
  skipIf(noData || (existsSync(questDir) ? false : "no data/quests (node tools/questie.mjs)")),
  async () => {
    const has = (faction) => new Set(allStarts(faction).map((s) => s.join(" ")));
    for (const s of [
      "Scourge PALADIN",
      "Orc MAGE",
      "Troll WARLOCK",
      "Skyborne SHAMAN",
      "Skyborne DRUID",
      "Skyborne HUNTER",
      "Skyborne ROGUE",
      "Tauren DRUID",
    ])
      assert.ok(has("Horde").has(s), s);
    for (const s of [
      "Dwarf SHAMAN",
      "Gnome PRIEST",
      "Human HUNTER",
      "Skyborne MAGE",
      "Skyborne DRUID",
      "NightElf DRUID",
    ])
      assert.ok(has("Alliance").has(s), s);
    for (const s of ["Skyborne MAGE", "Tauren ROGUE"]) assert.ok(!has("Horde").has(s), s);
    const runs = await benchFaction("Horde", {
      frames,
      starts: allStarts("Horde"),
      sources: ["route"],
      to: 2,
    });
    assert.deepEqual(
      [...new Set(runs.map((r) => `${r.race} ${r.startMap}`))],
      ["Orc 1411", "Scourge 1420", "Tauren 1412", "Troll 1411", "Skyborne 2521"],
    );
    await assert.rejects(
      benchFaction("Horde", { frames, starts: [["Nobody", "HUNTER"]], sources: ["route"], to: 2 }),
      /no start point for Horde Nobody HUNTER/,
    );
  },
);

test("every model parameter names its basis and how to check it; the ones only the game settles say UNVERIFIED", () => {
  for (const [name, p] of Object.entries(MODEL)) {
    assert.ok(p.basis && p.check, name);
    assert.ok(["measured", "sourced", "judged"].includes(p.label), name);
  }
  for (const name of [
    "levelXp",
    "mobXp",
    "killSeconds",
    "itemKills",
    "objectSeconds",
    "count",
    "walkSpeed",
    "crossingSeconds",
    "talkSeconds",
    "grind",
  ]) {
    assert.match(MODEL[name].basis, /UNVERIFIED/, name);
  }
});

test(
  "on real data, a collect objective is worked on the mob that drops its item best, not the first the data lists",
  skipIf(noData),
  async () => {
    let best = 0;
    for (const line of readFileSync(join(STORE, "npc.jsonl"), "utf8").split("\n")) {
      if (!line.includes('"itemId":5143')) continue;
      for (const l of JSON.parse(line).fields.loot ?? [])
        if (l.itemId === 5143) best = Math.max(best, l.chance);
    }
    const blood = storeFacts(STORE).counts[907]["thunder lizard blood"];
    assert.equal(
      blood,
      3,
      "Enraged Thunder Lizards asks for 3 Thunder Lizard Blood (store requirement)",
    );
    const out = await auditFaction("Horde", {
      frames,
      afterLoad: async (lua, load) => {
        await load(
          join(addonRoot, "Tauracle", "Features/Route/Fill.lua"),
          "Tauracle/Features/Route/Fill.lua",
        );
        await lua.doString(`
local ns = __addon_ns
local Fill = ns.RouteFill
local o
for _, x in ipairs(__env.info(907).objectives) do if x.id == 5143 then o = x end end
local look = {
  mob = function(id) return ns.Mobs:Mob(id) end,
  dropRate = function(item, npc) local a = ns.Sources:Ask("QuestSource", "DropRate", item, npc) return a and a.value end,
}
local seconds = Fill.Work(o, ${blood}, { look = look, ctx = { level = 20 } })
local per = {}
for _, id in ipairs(o.npcs) do
  local m = ns.Mobs:Mob(id)
  per[#per + 1] = { npc = id, kill = Fill.KillSeconds(math.floor((m.minLevel + m.maxLevel) / 2), 20) }
end
__w = { seconds = seconds, first = o.npcs[1], per = per }`);
        return globalAsJson(lua, "__w");
      },
    });
    const thunderhead = out.per.find((p) => p.npc === 3239);
    assert.notEqual(out.first, 3239, "the data lists a worse dropper first");
    assert.ok(
      Math.abs(out.seconds - ((blood * 100) / best) * thunderhead.kill) < 0.01,
      `${out.seconds} s, want ${blood} x 100 / ${best}% kills of Thunderhead`,
    );
  },
);

const turok = (() => {
  try {
    return savePath(join(loadConfig().wowRoot, "WTF"), "Turok");
  } catch {
    return null;
  }
})();

test(
  "on real data, the model splits RestedXP's experience between quests and kills as Turok's leveling tracker recorded it at 24-28",
  skipIf(noData || (turok ? false : "no Turok save")),
  async () => {
    const { TauracleCharacter } = await readGlobals(readFileSync(turok, "utf8"), [
      "TauracleCharacter",
    ]);
    const levels = Object.entries(TauracleCharacter.leveling.levels)
      .filter(([l]) => Number(l) >= 24 && Number(l) <= 28)
      .map(([, v]) => v);
    const seen =
      levels.reduce((n, v) => n + v.quest, 0) /
      levels.reduce((n, v) => n + v.quest + v.kill + v.other, 0);
    const [r] = await benchFaction("Horde", {
      frames,
      starts: [["Tauren", "DRUID"]],
      sources: ["route"],
    });
    const model = [24, 25, 26, 27, 28].map((l) => r.levels[l]);
    const share =
      model.reduce((n, v) => n + v.quest, 0) /
      model.reduce((n, v) => n + v.quest + v.kill + v.grind, 0);
    assert.ok(
      Math.abs(share - seen) <= 0.1,
      `model quest share ${share.toFixed(3)}, Turok's ${seen.toFixed(3)}`,
    );
  },
);

test(
  "on real data, the yardstick walks Turok's start (Tauren Druid) to 30 on both routes and reports each band",
  skipIf(noData),
  async (t) => {
    const runs = await benchFaction("Horde", { frames, starts: [["Tauren", "DRUID"]] });
    for (const r of runs) {
      assert.equal(r.level, 30, `${r.source} reaches 30`);
      assert.equal(r.stuck, undefined, `${r.source} never repeats a step`);
      const rows = bandRows(r);
      assert.deepEqual(
        rows.map((b) => b.band),
        ["1-9", "10-19", "20-29", "1-29"],
      );
      assert.ok(
        rows.every((b) => b.hours > 0 && b.turnins > 0),
        JSON.stringify(rows),
      );
    }
    t.diagnostic(JSON.stringify(summary(runs)));
  },
);

const druid = async (rules, { from = 28, to = 40, model, source = "aggregate" } = {}) =>
  (
    await benchFaction("Horde", {
      frames,
      starts: [["Tauren", "DRUID"]],
      sources: [source],
      from,
      to,
      rules,
      model,
    })
  )[0];
let plain;
const plainDruid = () => (plain ??= druid({}));
const totals = (r) => bandRows(r, [[r.from, r.to - 1]])[0];

test(
  "on real data, a walk that obeys the holds makes no pull over the hold limit; one that does not makes some",
  skipIf(noData),
  async () => {
    const free = await plainDruid();
    const obeyed = await druid({ holds: true });
    assert.ok(totals(free).overHold > 0, "the walk without the rule pulls past the limit");
    assert.equal(totals(obeyed).overHold, 0, JSON.stringify(obeyed.risks));
    assert.ok(totals(obeyed).deaths < totals(free).deaths);
    assert.equal(obeyed.level, 40);
    const first = new Map();
    const accepted = (r) => r.trace.filter((t) => t.kind === "accept");
    for (const t of accepted(free)) if (!first.has(t.questId)) first.set(t.questId, t.level);
    const back = accepted(obeyed).filter(
      (t) =>
        t.level > first.get(t.questId) &&
        obeyed.trace.some((d) => d.kind === "turnin" && d.questId === t.questId),
    );
    assert.ok(
      totals(obeyed).overSolo > 0 && back.length > 0,
      "a held quest comes back at its level and is done",
    );
  },
);

test(
  "on real data, a plain walk whose route runs out of steps grinds to the end and takes no later step",
  skipIf(noData),
  async () => {
    const [r] = await benchFaction("Horde", {
      frames,
      starts: [["Orc", "WARRIOR"]],
      sources: ["route"],
      from: 30,
      to: 35,
    });
    assert.equal(r.ended, 30, "the guide has no step left for an Orc at 30");
    assert.deepEqual(
      r.quests.filter((q) => q.level > r.ended).map((q) => `${q.questId} at ${q.level}`),
      [],
    );
  },
);

test(
  "on real data, a full quest log takes no more quests and the walk goes on",
  skipIf(noData),
  async () => {
    const free = await plainDruid();
    const capped = await druid({ logLimit: 5 });
    assert.ok(free.fullest > 5, `${free.fullest} quests at once without a limit`);
    assert.equal(capped.fullest, 5);
    assert.equal(capped.level, 40);
  },
);

test(
  "on real data, the chain rule takes a chapter of the Green Hills (339-342) only while 338 is in the log",
  skipIf(noData),
  async () => {
    const chapters = [339, 340, 341, 342];
    const early = (r) => {
      const log = new Set();
      const out = [];
      for (const t of r.trace) {
        if (t.kind === "accept" && chapters.includes(t.questId) && !log.has(338))
          out.push(t.questId);
        if (t.kind === "accept") log.add(t.questId);
        if (t.kind === "turnin") log.delete(t.questId);
      }
      return out;
    };
    const levels = { from: 30, to: 50 };
    assert.notDeepEqual(early(await druid({}, levels)), []);
    assert.deepEqual(early(await druid({ chains: true }, levels)), []);
  },
);

test(
  "on real data, the pace rule moves a druid at his form's speed and everyone at a mount's from the mount level",
  skipIf(noData),
  async () => {
    const warrior = async (rules, model) =>
      totals(
        (
          await benchFaction("Horde", {
            frames,
            starts: [["Orc", "WARRIOR"]],
            sources: ["aggregate"],
            from: 40,
            to: 42,
            rules,
            model,
          })
        )[0],
      ).hours;
    const foot = await warrior({});
    const riding = await warrior({ pace: true });
    assert.ok(riding < foot, `${riding} h riding, ${foot} h on foot`);
    assert.equal(await warrior({ pace: true }, { mountLevel: 61 }), foot);
    const form = { from: 30, to: 32 };
    assert.ok(
      totals(await druid({ pace: true }, form)).hours < totals(await druid({}, form)).hours,
      "Travel Form at 30",
    );
  },
);

test(
  "on real data, a death costs its seconds and changes no step of the walk",
  skipIf(noData),
  async () => {
    const free = await plainDruid();
    const paid = await druid({ deathSeconds: 3600 });
    assert.ok(totals(free).deaths > 0);
    assert.deepEqual(
      paid.trace.map((t) => [t.kind, t.questId, t.level]),
      free.trace.map((t) => [t.kind, t.questId, t.level]),
    );
    assert.ok(Math.abs(totals(paid).hours - totals(free).hours - totals(free).deaths) < 1e-6);
    const twice = await druid({}, { model: { deathShare: 2 * MODEL.deathShare.value } });
    assert.ok(Math.abs(totals(twice).deaths - 2 * totals(free).deaths) < 1e-6);
  },
);

test(
  "on real data, the ahead option sets how many levels above the character the route takes a quest",
  skipIf(noData),
  async () => {
    const level = new Map(
      readFileSync(join(STORE, "quest.jsonl"), "utf8")
        .split("\n")
        .filter(Boolean)
        .map((l) => JSON.parse(l))
        .map((r) => [r.id, r.fields.level]),
    );
    const above = (r) =>
      Math.max(
        ...r.trace
          .filter((t) => t.kind === "accept")
          .map((t) => (level.get(t.questId) ?? 0) - t.level),
      );
    assert.ok(above(await plainDruid()) > 0);
    assert.ok(above(await druid({ ahead: 0 })) <= 0);
  },
);

test(
  "the rules in use name their parameters, each with its label and check, and the store gives each form its level",
  skipIf(noData),
  () => {
    assert.deepEqual(
      RULES.filter((k) => !(k in AS_PLAYED)),
      ["deathSeconds", "ahead"],
    );
    const text = formatRules({ ...AS_PLAYED, logLimit: 40 }, { mountLevel: 61 });
    assert.match(text, /^logLimit 40 \[measured\]: .*GetMaxNumQuestsCanAccept/m);
    assert.match(text, /^mountLevel 61 \[sourced\]/m);
    assert.doesNotMatch(text, /^deathSeconds/m);
    assert.deepEqual(spellLevels([768, 783, 2645, 5487, 9634]), {
      SHAMAN: { 2645: 20 },
      DRUID: { 768: 20, 783: 30, 5487: 10, 9634: 40 },
    });
  },
);

const KIND_ORDER = { accept: 0, complete: 1, turnin: 2 };

for (const faction of ["Horde", "Alliance"]) {
  test(
    `on real data, every ${faction} aggregate quest is accepted before it is worked and turned in, by band and within a guide`,
    skipIf(
      existsSync(join(addonRoot, `Tauracle_Route${faction}`, "Aggregate.lua"))
        ? false
        : "missing Aggregate.lua",
    ),
    async () => {
      const guides = await aggregateGuides(faction);
      const steps = new Map();
      guides.forEach((g, gi) => {
        g.steps.forEach((s, si) => {
          for (const e of s.elements)
            if (e.questId && e.kind in KIND_ORDER)
              steps.set(e.questId, [
                ...(steps.get(e.questId) ?? []),
                { kind: e.kind, from: g.from, gi, si, at: `${g.name}#${si + 1}` },
              ]);
        });
      });
      const wrong = [];
      for (const [quest, list] of steps) {
        for (const a of list) {
          for (const b of list) {
            if (
              KIND_ORDER[a.kind] < KIND_ORDER[b.kind] &&
              (b.from < a.from || (b.gi === a.gi && b.si < a.si))
            )
              wrong.push(`${quest} ${b.kind}@${b.at} before ${a.kind}@${a.at}`);
          }
        }
      }
      assert.deepEqual(wrong.slice(0, 10), [], `${wrong.length} steps`);
    },
  );
}

test(
  "on real data, a walk of the aggregate turns in every quest it accepts in the 1-9 band (Orc Warrior, Undead Priest)",
  skipIf(noData),
  async () => {
    const runs = [
      ...(await benchFaction("Horde", {
        frames,
        starts: [
          ["Orc", "WARRIOR"],
          ["Scourge", "PRIEST"],
        ],
        sources: ["aggregate"],
      })),
    ];
    for (const r of runs) {
      const accepted = new Map(
        r.trace.filter((t) => t.kind === "accept").map((t) => [t.questId, t.level]),
      );
      const turnedIn = new Set(r.trace.filter((t) => t.kind === "turnin").map((t) => t.questId));
      assert.deepEqual(
        [...accepted].filter(([q, l]) => l < 10 && !turnedIn.has(q)).map(([q]) => q),
        [],
        `${r.race} ${r.class}`,
      );
      assert.deepEqual(
        dropped(r).skipped,
        [],
        `${r.race} ${r.class} accepts no quest after its turn-in band`,
      );
    }
  },
);
