// tools/forever/values.mjs: per field type, values that differ only in formatting compare equal and real disagreements
// do not. Each row names where its values come from: a committed fixture or data file, or (marked "at <source>
// precision/format") a fixture value written the way another source's parser writes that field.

import assert from "node:assert/strict";
import { test } from "node:test";

import { mergeEntity } from "../tools/forever/normalize.mjs";
import { compareKeys, copper, sameValue } from "../tools/forever/values.mjs";
import { byCodeUnit } from "../tools/order.mjs";

const ROWS = [
  [
    "text",
    "name",
    "Wolves Across the Border",
    "Wolves Across The Border",
    true,
    "wowhead-tooltip/quest-33.txt, case only",
  ],
  [
    "text",
    "name",
    "Wolves Across the Border",
    " Wolves  Across the Border",
    true,
    "wowhead-tooltip/quest-33.txt, whitespace only",
  ],
  [
    "text",
    "name",
    "Grik'nir the Cold",
    "Grik’nir the Cold",
    true,
    "consensus/wowhead-item-750.html, typographic apostrophe",
  ],
  [
    "text",
    "name",
    "The Watchers",
    "Watchers",
    true,
    "wowhead-list/factions.html id 2819, leading article",
  ],
  [
    "text",
    "extra.description",
    "Hurls a fiery ball.",
    "Hurls a fiery ball",
    true,
    "db2/Spell.csv id 133, final period",
  ],
  [
    "text",
    "name",
    "Testotar",
    "Durotar",
    false,
    "db2/AreaTable.csv against wowhead-tooltip/zone-14.txt, zone 14",
  ],
  [
    "text",
    "extra.description",
    "Hurls a fiery ball.",
    "Hurls a fiery ball that causes 15 to 23 Fire damage and an additional 2 Fire damage over 4 sec.",
    false,
    "db2/Spell.csv against wowhead-tooltip/spell-133.txt",
  ],
  [
    "text",
    "extra.description",
    "The Watchers",
    "Watchers",
    false,
    "a leading article is formatting on names only",
  ],
  [
    "code",
    "faction",
    "H",
    " H",
    true,
    "wowhead-tooltip/zone-14.txt Territory: Horde, whitespace only",
  ],
  [
    "code",
    "faction",
    "H",
    "A",
    false,
    "wowhead-tooltip/zone-14.txt against the Alliance side code",
  ],
  [
    "code",
    "envChange",
    "new",
    "unchanged",
    false,
    "wowhead-list/factions.html id 2819 against an unchanged row",
  ],
  [
    "number",
    "expected",
    "23,854",
    23854,
    true,
    'wowhead-list/items.html note "23,854 items found"',
  ],
  ["number", "extra.speed", "1.90", 1.9, true, 'wowhead-tooltip/item-19019.txt "Speed 1.90"'],
  ["number", "level", "10", 10, true, "wowhead-tooltip/zone-14.txt Level 1-10, as text"],
  [
    "number",
    "expected",
    "23,854",
    5310,
    false,
    "wowhead-list/items.html against objects.html totals",
  ],
  ["number", "level", 10, 9, false, "wowhead-tooltip/zone-14.txt against npc-3100.txt levels"],
  [
    "money",
    "extra.sellPrice",
    "41s 64c",
    4164,
    true,
    'wowhead-tooltip/item-12040.txt "Sell Price: 41s 64c"',
  ],
  ["money", "extra.sellPrice", "1g 2s 3c", 10203, true, "gold, silver and copper in one string"],
  [
    "money",
    "extra.sellPrice",
    "41s 64c",
    67,
    false,
    "wowhead-tooltip/item-12040.txt against item-2580.txt",
  ],
  [
    "coords",
    "spawns",
    [{ uiMapId: 1429, x: 41.8, y: 67 }],
    [{ uiMapId: 1429, x: 41.84, y: 66.96 }],
    true,
    "wowhead-page/npc-66.html spawn at observed precision (2 decimals)",
  ],
  [
    "coords",
    "extra.poi",
    { uiMapId: 1421, x: 29.6, y: 29.4 },
    { uiMapId: 1421, x: 29.57, y: 29.42 },
    true,
    "data/overrides/quests.json quest 30 spot at observed precision",
  ],
  [
    "coords",
    "spawns",
    [{ uiMapId: 1429, x: 42, y: 66 }],
    [{ uiMapId: 1429, x: 41.8, y: 67 }],
    false,
    "observed quest 33 poi (fixtures/observed) against wowhead-page/npc-66.html: 66 against 67",
  ],
  [
    "coords",
    "spawns",
    [{ uiMapId: 1429, x: 41.8, y: 67 }],
    [{ uiMapId: 1429, x: 41.9, y: 67 }],
    false,
    "wowhead-page/npc-66.html spawn a tenth away at the same precision",
  ],
  [
    "coords",
    "spawns",
    [{ uiMapId: 1411, x: 35.5, y: 56.2 }],
    [{ uiMapId: 1429, x: 35.5, y: 56.2 }],
    false,
    "wowhead-tooltip/npc-3100.txt point on another map",
  ],
  [
    "set",
    "spawns",
    [
      { uiMapId: 1411, x: 35.5, y: 56.2 },
      { uiMapId: 1411, x: 37.5, y: 54.9 },
    ],
    [
      { uiMapId: 1411, x: 37.5, y: 54.9 },
      { uiMapId: 1411, x: 35.5, y: 56.2 },
    ],
    true,
    "wowhead-tooltip/npc-3100.txt first two spawns, either order",
  ],
  [
    "set",
    "objectives",
    [
      { kind: "item", id: 15882 },
      { kind: "item", id: 15883 },
    ],
    [
      { kind: "item", id: 15883 },
      { kind: "item", id: 15882 },
    ],
    true,
    "data/overrides/quests.json quest 30 halves, either order",
  ],
  [
    "set",
    "spawns",
    [
      { uiMapId: 1411, x: 35.5, y: 56.2 },
      { uiMapId: 1411, x: 37.5, y: 54.9 },
    ],
    [
      { uiMapId: 1411, x: 35.5, y: 56.2 },
      { uiMapId: 1411, x: 37.7, y: 28.4 },
    ],
    false,
    "wowhead-tooltip/npc-3100.txt spawns 1-2 against 1 and 3",
  ],
  [
    "set",
    "objectives",
    [{ kind: "item", id: 15885 }],
    [
      { kind: "item", id: 15882 },
      { kind: "item", id: 15883 },
    ],
    false,
    "data/overrides/quests.json quest 30: QuestieDB pendant against the Forever halves",
  ],
  ["set", "zoneIds", [14], [14, 14], false, "a set field still counts repeats"],
  [
    "set",
    "extra.lines",
    ["Level 9 Beast", "Durotar"],
    ["Durotar", "Level 9 Beast"],
    false,
    "tooltip lines are ordered: not a set",
  ],
];

for (const [type, field, a, b, same, from] of ROWS) {
  test(`${type}: ${field} ${JSON.stringify(a)} against ${JSON.stringify(b)} is ${same ? "formatting only" : "a disagreement"} (${from})`, () => {
    assert.equal(sameValue(field, a, b), same);
    assert.equal(sameValue(field, b, a), same, "the comparison is symmetric");
  });
}

test("every field type has a formatting-only row and a disagreement row", () => {
  const kinds = new Set(ROWS.map(([type]) => type));
  assert.deepEqual([...kinds].sort(byCodeUnit), [
    "code",
    "coords",
    "money",
    "number",
    "set",
    "text",
  ]);
  for (const k of kinds)
    assert.deepEqual(
      [...new Set(ROWS.filter(([type]) => type === k).map((r) => r[4]))].sort(byCodeUnit),
      [false, true],
      k,
    );
});

test("copper reads coin strings and refuses anything else", () => {
  assert.equal(copper("41s 64c"), 4164);
  assert.equal(copper("2 gold 5 copper"), 20005);
  assert.equal(copper("Sell Price"), undefined);
  assert.equal(copper(""), undefined);
});

test("a label and a number are different encodings: neither equal nor compared", () => {
  assert.equal(sameValue("slot", "Main Hand", 21), false);
  assert.deepEqual(compareKeys("slot", ["Main Hand", 21]).kinds, ["string", "number"]);
});

test("mergeEntity: a formatting-only difference is no conflict and the winner keeps its own text", () => {
  const { record, conflictFields, formatOnlyFields } = mergeEntity("faction", 2819, {
    db2: { name: "Watchers" },
    "wowhead-list": { name: "The Watchers" },
  });
  assert.deepEqual([record.fields.name, record.sources.name], ["Watchers", "db2"]);
  assert.deepEqual([record.conflicts, conflictFields, formatOnlyFields], [[], [], ["name"]]);
});

test("mergeEntity: a real disagreement still conflicts, naming every source value as given", () => {
  const { record, formatOnlyFields } = mergeEntity("item", 12040, {
    "wowhead-tooltip": { extra: { sellPrice: 4164 } },
    "wowhead-list": { extra: { sellPrice: "41s 46c" } },
  });
  assert.deepEqual(record.conflicts, [
    { field: "extra.sellPrice", values: { "wowhead-tooltip": 4164, "wowhead-list": "41s 46c" } },
  ]);
  assert.deepEqual(formatOnlyFields, []);
});

test("compareKeys: a key is JSON with every object key sorted, arrays in order and null kept", () => {
  assert.deepEqual(
    compareKeys("extra.data", [
      { b: { d: 1, c: null }, a: [2, { z: 1, y: "q" }] },
      { a: [2, { y: "q", z: 1 }], b: { c: null, d: 1 } },
      null,
    ]),
    {
      kinds: ["object", "object", "null"],
      keys: [
        '{"a":[2,{"y":"q","z":1}],"b":{"c":null,"d":1}}',
        '{"a":[2,{"y":"q","z":1}],"b":{"c":null,"d":1}}',
        "null",
      ],
    },
  );
});

test("compareKeys: a value alone is not rounded, beside a coarser one it is", () => {
  assert.deepEqual(compareKeys("spawns", [[{ x: 1.25, y: 2 }]]).keys, ['[{"x":1.25,"y":2}]']);
  assert.deepEqual(compareKeys("spawns", [[{ x: 1.25, y: 2 }], [{ x: 1.3, y: 2 }]]).keys, [
    '[{"x":1.3,"y":2}]',
    '[{"x":1.3,"y":2}]',
  ]);
});
