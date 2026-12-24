import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { addonRoot, repoRoot } from "../tools/config.mjs";
import { recordsIn } from "../tools/forever/lib/jsonl.mjs";
import { readForeverFacts, readQuestXp, unopened } from "../tools/route.mjs";
import { storeFacts } from "../tools/route-bench.mjs";
import { guidesOf } from "./aggregate-guides.mjs";
import { skipIf } from "./skip-if.mjs";

const STORE = join(repoRoot, "data", "forever", "store");
const QUEST_XP = join(addonRoot, "Tauracle_QuestieDB", "support", "Forever", "QuestXP");
const aggregate = (faction) => join(addonRoot, `Tauracle_Route${faction}`, "Aggregate.lua");
const noData =
  ["Horde", "Alliance"].every((f) => existsSync(aggregate(f))) &&
  existsSync(join(STORE, "quest.jsonl")) &&
  existsSync(QUEST_XP)
    ? false
    : "missing Aggregate.lua, the store or QuestieDB QuestXP (node tools/route.mjs --aggregate)";

let facts;
const foreverFacts = () => (facts ??= readForeverFacts(STORE));
let xpFacts;
const questFacts = () => (xpFacts ??= storeFacts(STORE));

const solo = (step) => !(step.guards ?? []).some((g) => g.kind === "group");
const questsOf = (guides) =>
  new Set(guides.flatMap((g) => g.steps.flatMap((s) => s.elements.map((e) => e.questId))));

const DUSKWOOD_MISSION_VII = 81736;
const TIRISFAL_22_27_QUEST = 91858;
const PROVING_YOUR_WORTH = 323;

test(
  "on real data, the Alliance aggregate leaves out Duskwood Mission VII, which no Forever source gives experience for, and keeps Proving Your Worth from the same guide",
  skipIf(noData),
  async () => {
    const { xp } = questFacts();
    const questXp = await readQuestXp(QUEST_XP);
    assert.equal(
      xp[DUSKWOOD_MISSION_VII],
      undefined,
      "the store names no experience for Duskwood Mission VII",
    );
    assert.equal(
      questXp.get(DUSKWOOD_MISSION_VII),
      undefined,
      "QuestieDB QuestXP names none either",
    );
    assert.equal(xp[PROVING_YOUR_WORTH], 2300, "Proving Your Worth pays 2300 xp (store)");
    const guides = await guidesOf("Alliance");
    const duskwood = guides.find((g) => g.name === "27-29 Duskwood");
    assert.ok(duskwood, "the Alliance aggregate has its 27-29 Duskwood guide");
    assert.ok(
      questsOf([duskwood]).has(PROVING_YOUR_WORTH),
      "Proving Your Worth stays in 27-29 Duskwood",
    );
    assert.ok(
      !questsOf(guides).has(DUSKWOOD_MISSION_VII),
      "a quest that pays nothing costs the walk to it and back: left out",
    );
  },
);

test(
  "on real data, the Horde aggregate leaves out 22-27 Tirisfal Glades, a zone the band's research does not name whose one quest pays less than the trip there, and keeps 10-17 Durotar",
  skipIf(noData),
  async () => {
    const leveling = JSON.parse(
      readFileSync(join(repoRoot, "data", "research", "leveling-zones.json"), "utf8"),
    );
    const band = (from) => leveling.factions.Horde.find((b) => b.from === from);
    assert.ok(
      !band(22).zones.includes("Tirisfal Glades") && !band(10).zones.includes("Durotar"),
      "both zones are outside their band's researched zones",
    );
    assert.equal(questFacts().xp[TIRISFAL_22_27_QUEST], 435, "its quest pays 435 xp (store)");
    const names = (await guidesOf("Horde")).filter((g) => g.steps.some(solo)).map((g) => g.name);
    assert.ok(
      names.includes("10-17 Durotar"),
      "Durotar's 10-17 quests pay more than the trip: kept",
    );
    assert.ok(
      !names.includes("22-27 Tirisfal Glades"),
      "a quarter hour to reach it (RoutePort.REALIGN_FAR) grinding at 22 pays 3986 xp (155 a kill, a kill every 35 s): left out",
    );
  },
);

const UNOPENED_BEFORE = {
  Horde: [
    521, 592, 645, 864, 1388, 1792, 1952, 1957, 2338, 2340, 2440, 2479, 3442, 3454, 3908, 3913,
    4002, 4148, 4781, 4786, 4787, 4964, 4975, 4976, 7633, 7847, 8316, 8377, 8378, 8379, 8380, 8381,
    8382, 78307, 78699, 79364, 79442, 80453, 91316, 91317, 93072, 93122, 93196, 93394, 93546, 93601,
    95278, 95483,
  ],
  Alliance: [
    1643, 1647, 1650, 1782, 1792, 1952, 1957, 2361, 2439, 2943, 2992, 3442, 3454, 3843, 3908, 3913,
    4144, 4183, 4781, 4786, 4787, 4964, 4975, 4976, 7633, 7646, 7648, 8316, 8377, 8378, 8379, 8381,
    8382, 78699, 79358, 80453, 81762, 93072, 93394, 93546, 93601, 94891, 94997, 95264, 96016,
  ],
};

for (const faction of ["Horde", "Alliance"]) {
  test(
    `on real data, every ${faction} aggregate accept waits only on turn-ins the aggregate routes, beyond the accepts it could not open before`,
    skipIf(noData),
    async () => {
      const extra = unopened(await guidesOf(faction)).filter(
        (o) => !UNOPENED_BEFORE[faction].includes(o.questId),
      );
      assert.deepEqual(
        extra.map((o) => `${o.questId} needs ${o.needs.join("|")}`),
        [],
      );
    },
  );
}

test(
  "on real data, a class quest teaches an ability when the store names it in a spell's questTaught or it rewards a class spell's tool; a weapon reward does not",
  skipIf(noData),
  async () => {
    const facts = await foreverFacts();
    assert.equal(
      facts.quests.get(6002)?.ability,
      true,
      'Body and Heart (6002): Wowhead\'s Forever page, "You will learn: Bear Form"',
    );
    assert.equal(
      facts.quests.get(1518)?.ability,
      true,
      'Call of Earth (1518): Wowhead\'s Forever page, "You will learn: Stoneskin Totem"',
    );
    assert.equal(
      facts.quests.get(1532)?.ability,
      true,
      "Call of Air (1532): Wowhead's Forever page, \"You will receive: Air Totem\", the tool Grounding Totem's tooltip names",
    );
    assert.equal(
      facts.quests.get(1792)?.ability,
      undefined,
      "Whirlwind Weapon (1792): Wowhead's Forever page offers a choice of weapons and teaches nothing",
    );
    assert.ok(
      facts.quests.get(6002).teaches.includes("spell:5487"),
      "Body and Heart (6002) teaches Bear Form (spell 5487)",
    );
    assert.ok(
      facts.quests.get(1532).teaches.includes("item:5178"),
      "Call of Air (1532) teaches through the Air Totem (item 5178)",
    );
    assert.deepEqual(
      facts.quests.get(1819).teaches,
      facts.quests.get(1498).teaches,
      "Ulag the Cleaver (1819) and Path of Defense (1498) are one lesson: the store's Defensive Stance questTaught lists both, one per start",
    );
  },
);

test(
  "on real data, the Horde aggregate keeps the Tauren's and the Skyborne's way to Cat Form (98362), where one of several quests opens it",
  skipIf(noData),
  async () => {
    const accepts = new Set(
      (await guidesOf("Horde")).flatMap((g) =>
        g.steps.filter((s) => s.elements[0].kind === "accept").map((s) => s.elements[0].questId),
      ),
    );
    assert.ok(accepts.has(98362), "To Thunder Bluff (98362) teaches Cat Form");
    assert.ok(
      accepts.has(98739),
      "Blessings of the Great Cat Spirit (98739, Tauren only in QuestieDB) opens it for a Tauren",
    );
    assert.ok(
      accepts.has(98738),
      "Blessings of the Great Windborne Cat Spirit (98738, Skyborne only in QuestieDB) opens it for a Skyborne",
    );
  },
);

test(
  "on real data, the Skyborne's own pet and Bear Form chains are sole; one that leaves its zone, is taught elsewhere or is open to more races is not",
  skipIf(noData),
  async () => {
    const bySide = {
      Alliance: (await guidesOf("Alliance")).flatMap((g) => g.steps),
      Horde: (await guidesOf("Horde")).flatMap((g) => g.steps),
    };
    const sole = (q, side = "Alliance") =>
      bySide[side]
        .filter((s) => s.elements[0].questId === q)
        .map((s) => typeof s.sole === "boolean" && s.sole);
    for (const [side, quests] of [
      ["Horde", [94978, 94979, 94013, 94050, 94006, 94638]],
      ["Alliance", [94006, 94638]],
    ]) {
      for (const q of quests)
        assert.ok(
          sole(q, side).length > 0 && sole(q, side).every(Boolean),
          `${side} ${q}, Skyborne only, is the one way to its lesson`,
        );
    }
    const others = {
      94914: "Moonglade, Skyborne only, leads out of its zone",
      94003: "another quest teaches the same Skyborne its lesson",
      94013: "Elwynn's Taming the Beast (94864) is open to every Alliance race",
      1688: "Surena Caledon is open to more than one race",
    };
    for (const [q, why] of Object.entries(others))
      assert.ok(sole(Number(q)).length > 0 && !sole(Number(q)).some(Boolean), `${q}: ${why}`);
  },
);

test(
  "on real data, a night elf hunter who tamed his beasts in Teldrassil is not sent to Elwynn Forest for the same lessons",
  skipIf(noData),
  async () => {
    const accepts = (await guidesOf("Alliance"))
      .flatMap((g) => g.steps)
      .filter((s) => s.elements[0].kind === "accept");
    const closed = (q, done) => {
      const { taught } =
        accepts.find((s) => s.elements[0].questId === q).guards.find((g) => g.kind === "lesson") ??
        {};
      return Boolean(taught?.every((list) => list.some((id) => done.includes(id))));
    };
    for (const q of [94792, 94863, 94864, 94793]) {
      assert.ok(
        closed(q, [6063, 6101, 6102, 6103]),
        `${q} teaches nothing Taming the Beast (6102) and Training the Beast (6103) did not`,
      );
      assert.ok(!closed(q, [6063, 6101, 6102]), `${q} still leads to Training the Beast`);
    }
  },
);

test(
  "on real data, the paladin tome chains open: each tome is read where the quest that hands it is turned in, after that turn-in, and the chain's ability quests are routed",
  skipIf(noData),
  async () => {
    const facts = await foreverFacts();
    const guides = await guidesOf("Alliance");
    const steps = guides.flatMap((g) => g.steps);
    const index = (kind, q) =>
      steps.findIndex((s) => s.elements[0].kind === kind && s.elements[0].questId === q);
    const spawns = new Map(
      recordsIn(join(STORE, "npc.jsonl"), {
        wanted: (line) => /^\{"id":(6171|6179),/.test(line),
      }).map((r) => [r.id, r.fields.spawns]),
    );
    for (const [ability, name] of [
      [1788, "The Tome of Divinity (Human)"],
      [1785, "The Tome of Divinity (Dwarf)"],
      [1652, "The Tome of Valor"],
    ]) {
      assert.equal(
        facts.quests.get(ability)?.ability,
        true,
        `${name} (${ability}) teaches an ability`,
      );
      assert.ok(
        index("accept", ability) >= 0 && index("turnin", ability) >= 0,
        `Alliance routes ${name} (${ability})`,
      );
    }
    for (const [tome, handedBy, giver, item, itemId] of [
      [1642, 1641, 6171, "Tome of Divinity", 6775],
      [1646, 1645, 6179, "Tome of Divinity", 6916],
      [1649, 1793, 6171, "Tome of Valor", 6776],
    ]) {
      assert.equal(
        facts.quests.get(handedBy)?.handsStartItem,
        true,
        `${handedBy} hands the ${item} (store item sources)`,
      );
      const accept = steps[index("accept", tome)];
      assert.ok(accept, `Alliance accepts ${tome}`);
      assert.deepEqual(
        accept.guards.filter((g) => g.kind === "itemcount" || g.kind === "anyTurnedIn"),
        [{ kind: "itemcount", items: [itemId], count: 1 }],
        `${tome} waits for the ${item} (item ${itemId}, store) in the bags, not for a turn-in of a repeatable quest`,
      );
      assert.ok(
        index("turnin", handedBy) >= 0 && index("turnin", handedBy) < index("accept", tome),
        `${tome} is accepted after ${handedBy} hands the ${item}`,
      );
      assert.match(
        accept.text,
        new RegExp(`^Starts from ${item} \\(reward of The Tome of (Divinity|Valor)\\)$`),
      );
      const near = spawns
        .get(giver)
        .some(
          (p) =>
            p.uiMapId === accept.point.uiMapId &&
            Math.hypot(p.x / 100 - accept.point.zx, p.y / 100 - accept.point.zy) <= 0.01,
        );
      assert.ok(
        near,
        `${tome} is accepted at ${giver}'s store spawn, not ${JSON.stringify(accept.point)}`,
      );
    }
  },
);

test(
  "on real data, the paladin Tome of Valor kept in 20-26 Westfall pays for no other quest's trip there: Westfall's quests for every class stay out",
  skipIf(noData),
  async () => {
    const leveling = JSON.parse(
      readFileSync(join(repoRoot, "data", "research", "leveling-zones.json"), "utf8"),
    );
    assert.ok(
      !leveling.factions.Alliance.find((b) => b.from === 20).zones.includes("Westfall"),
      "Westfall is outside the 20-26 band's researched zones",
    );
    const westfall = (await guidesOf("Alliance")).find((g) => g.name === "20-26 Westfall");
    assert.ok(westfall, "the Alliance aggregate keeps a 20-26 Westfall guide for its class quests");
    const accepts = westfall.steps.filter((s) => solo(s) && s.elements[0].kind === "accept");
    assert.ok(
      accepts.some((s) => s.elements[0].questId === 1650),
      "The Tome of Valor (1650) is done in Westfall",
    );
    assert.deepEqual(
      accepts
        .filter((s) => !/\b(Paladin|Rogue)\b/.test(s.filter ?? ""))
        .map((s) => s.elements[0].questId),
      [],
      "The Coastal Menace (104), Devils in Westfall (1076) and the like pay less than the trip on their own",
    );
  },
);

test(
  "on real data, the aggregate keeps the riding, mount and ability class quests of every band that the worth rule would weigh, and weighs a weapon reward",
  skipIf(noData),
  async () => {
    const accepts = async (faction) =>
      new Set(
        (await guidesOf(faction)).flatMap((g) =>
          g.steps.filter((s) => s.elements[0].kind === "accept").map((s) => s.elements[0].questId),
        ),
      );
    const horde = await accepts("Horde");
    const alliance = await accepts("Alliance");
    for (const [q, name] of [
      [97203, "Learning to Ride"],
      [97200, "Learning to Ride"],
      [96982, "Your First Riding Kodo"],
      [96994, "Your First Riding Wolf"],
      [96989, "Your First Riding Raptor"],
      [94971, "A Paladin's Steed"],
      [3631, "Summon Felsteed"],
      [96136, "Call of Air"],
      [1532, "Call of Air"],
      [6002, "Body and Heart"],
      [1518, "Call of Earth"],
    ]) {
      assert.ok(horde.has(q), `Horde routes ${name} (${q})`);
    }
    for (const [q, name] of [
      [97205, "Learning to Ride"],
      [1661, "The Tome of Nobility"],
      [4487, "Summon Felsteed"],
      [94789, "Call of Air"],
      [6001, "Body and Heart"],
    ]) {
      assert.ok(alliance.has(q), `Alliance routes ${name} (${q})`);
    }
    const facts = await foreverFacts();
    assert.equal(
      facts.quests.get(5648)?.ability,
      undefined,
      "Garments of Spirituality (5648) teaches nothing",
    );
    assert.ok(
      horde.has(5648),
      "Horde routes Garments of Spirituality (5648), a priest quest that teaches nothing, on its worth",
    );
    for (const [faction, routed] of [
      ["Horde", horde],
      ["Alliance", alliance],
    ]) {
      assert.ok(
        !routed.has(1792),
        `${faction}: Whirlwind Weapon (1792), a weapon reward whose chain the aggregate cannot open, is weighed and left out`,
      );
    }
  },
);
