import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { addonRoot } from "../tools/config.mjs";
import { readArrowQuestData } from "../tools/route.mjs";
import { aggregateGuides } from "../tools/route-audit.mjs";
import { skipIf } from "./skip-if.mjs";

const built = join(addonRoot, "Tauracle_RouteHorde", "Aggregate.lua");
const skip = existsSync(built) ? false : `missing ${built} (node tools/route.mjs --aggregate)`;

const loaded = {};
const guidesOf = (faction) => (loaded[faction] ??= aggregateGuides(faction));

const texts = (guides, questId, kind) => [
  ...new Set(
    guides.flatMap((g) =>
      g.steps
        .filter((s) => s.elements.some((e) => e.questId === questId && e.kind === kind))
        .map((s) => s.text),
    ),
  ),
];

test(
  "on real data, a step asks for what the quest wants done, in the quest's own words where no verb fits",
  skipIf(skip),
  async () => {
    const guides = await guidesOf("Horde");
    const cases = [
      [94481, /^Feed 8 Rog'mar Trainees\b.*training grounds.*use Hearty Stew/],
      [
        95951,
        /^Collect Wood Bundles.*Peasant Woodpiles.*Turner's Logging Camp.*fletch.*\b20 Makeshift Stickin' Spears/,
      ],
      [
        95955,
        /^Impale 10 Freshwater Crocolisks.*return to Tran'jani.*Rog'mar.*use Makeshift Stickin' Spear/,
      ],
      [93429, /^Slay 10 Lost Ones.*Fallow Sanctuary/],
      [
        5581,
        /^Banish 6 Portals.*Mannoroc Coven.*return to Taiga Wisemane.*Shadowprey Village.*use Hand of Iruxos/,
      ],
      [5381, /^Collect Demon Box.*use Demon Pick/],
      [6134, /^Collect Ghost-o-plasm.*use Crate of Ghost Magnets/],
      [
        6621,
        /^Collect Murgut's Totem.*in Murgut's Totem Basket.*use Karang's Banner.*Place Karang's Banner.*Foulweald Totem Mound.*Do not let the furbolgs destroy the banner.*Defeat Chief Murgut.*bring Murgut's Totem.*Karang Amakkar.*Zoram'gar/,
      ],
      [6142, /^Collect Soft-shelled Clam Meat.*in Giant Softshell Clam/],
      [
        5386,
        /^Collect Bloodbelly Fish.*reward of Fish in a Bucket.*bring 10 Shellfish.*in Shellfish Trap/,
      ],
      [
        97331,
        /^Escort Zimmix Sputterspark.*Ruins of Zul'Kunda.*tell Wharfmaster Lozgil.*Booty Bay.*rescue/,
      ],
      [1273, /^Go with Ogron.*speak with Reethe.*return to Krog.*Brackenwall Village/],
      [6132, /^Escort Melizza Brimbuzzle.*speak with Hornizz Brimbuzzle.*Kodo Graveyard.*Desolace/],
      [1201, /^Kill Theramore Infiltrator\b/],
      [95534, /^Collect Singed Note\b/, /^Discover the fiery mystery of Strahnbrad\b/],
    ];
    for (const [id, ...expected] of cases) {
      const actual = texts(guides, id, "complete");
      assert.equal(actual.length, expected.length, String(id));
      for (const [i, pattern] of expected.entries()) assert.match(actual[i], pattern, String(id));
    }
  },
);

test(
  "on real data, the one objective of a quest takes the one amount the log asks, however it words it",
  skipIf(skip),
  async () => {
    const quests = new Map(
      (await readArrowQuestData(join(addonRoot, "Tauracle_Data"), "Horde"))
        .flatMap((m) => m.quests ?? [])
        .map((q) => [q.id, q]),
    );
    assert.deepEqual(
      [94481, 95955, 5581, 95951].map((id) =>
        quests.get(id).objectives.map((o) => [o.name, o.required]),
      ),
      [
        [["Rog'mar Trainee", 8]],
        [["Freshwater Crocolisk", 10]],
        [["Demon Portal Guardian", 6]],
        [["Makeshift Stickin' Spear", 20]],
      ],
    );
  },
);

test("on real data, an accept at an object names the object", skipIf(skip), async () => {
  const guides = await guidesOf("Horde");
  for (const [id, object] of [
    [97328, "Thoroughly Scavenged Supplies"],
    [1268, "Hoofprints"],
    [1251, "Black Shield"],
  ]) {
    const steps = texts(guides, id, "accept");
    assert.equal(steps.length, 1, String(id));
    assert.match(steps[0], /^Accept\b/);
    assert.ok(steps[0].includes(object), steps[0]);
  }
});

test(
  "on real data, a credit the client names as an order is not something to kill",
  skipIf(skip),
  async () => {
    const told = [];
    for (const faction of ["Horde", "Alliance"]) {
      for (const g of await guidesOf(faction))
        for (const s of g.steps)
          if (/^Kill (Credit|Discover|Find|Light|Relieve|Rescue|Speak)\b/.test(s.text ?? ""))
            told.push(s.text);
    }
    assert.deepEqual(told, []);
  },
);

test(
  "on real data, a quest whose start item is its objective keeps the step that asks for it",
  skipIf(skip),
  async () => {
    const guides = await guidesOf("Horde");
    assert.deepEqual(
      Object.fromEntries(
        [95384, 95385, 93644, 93568].map((id) => [id, texts(guides, id, "complete").length]),
      ),
      { 95384: 1, 95385: 1, 93644: 1, 93568: 1 },
    );
  },
);
