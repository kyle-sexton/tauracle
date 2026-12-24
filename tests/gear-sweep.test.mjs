import assert from "node:assert/strict";
import { after, test } from "node:test";

import {
  clientItem,
  forClass,
  gearAdvisor,
  missing,
  readGearItems,
} from "./gear-sweep/harness.mjs";
import { skipIf } from "./skip-if.mjs";

const skip = missing.length > 0 && `needs ${missing.join(", ")}`;
const items = skip ? new Map() : await readGearItems();
const upTo = (level) =>
  [...items].filter(([, r]) => (r.fields.minLevel ?? 0) <= level).map(([id]) => id);
const name = (id) => items.get(id).fields.name;
const isUpgrade = ({ verdict }) => verdict.isUpgrade || verdict.fromLevel !== undefined;
const hasEffect = (id) =>
  clientItem(items.get(id)).lines.some((l) => /^(Use|Chance on hit): /.test(l.left));
/** Whether the verdict sets the item's own score beside the score of what is worn in its place. */
const isWeighed = ({ verdict: v }) =>
  v.usable && v.score !== undefined && !(v.trinket || v.wrongArmor || v.needs || v.equipped);
const namesEffect = ({ line }) => /its effect is not counted/.test(line);

const AUTO_SHOT = 75;
const STAVES = 136;
const THROWN = 16;
const MAIL = 3;
const WEAPON = 2;
const ARMOR = 4;
const WHO = {
  druid: { class: "DRUID", classId: 11, spec: 2 },
  mage: { class: "MAGE", classId: 8, spec: 3 },
  hunter: { class: "HUNTER", classId: 3, spec: 1, spells: [AUTO_SHOT], dualWields: true },
  warrior: { class: "WARRIOR", classId: 1, spec: 3, dualWields: true },
};
const LEVEL_28_TAUREN_AS_WORN = {
  ...WHO.druid,
  level: 28,
  skills: { [STAVES]: 130 },
  worn: {
    2: 273088,
    3: 270023,
    5: 270043,
    8: 6335,
    9: 6902,
    10: 270008,
    11: 5351,
    12: 6414,
    16: 271203,
    18: 263411,
  },
};

const advisor = skip ? null : await gearAdvisor(items);
after(() => advisor?.close());

async function judged(who, ids) {
  await advisor.wear(who);
  return [...(await advisor.judge(ids))].filter(([, v]) => v);
}

test(
  "a level 28 feral druid with a staff hears what each find is worth to him, and what the score leaves open",
  skipIf(skip),
  async () => {
    const ids = {
      gloves: 4509,
      harness: 10583,
      polearm: 13058,
      dirk: 279474,
      proc: 937,
      trinket: 1404,
    };
    const said = Object.fromEntries(
      (await judged(LEVEL_28_TAUREN_AS_WORN, Object.values(ids))).map(([id, v]) => [id, v.line]),
    );
    assert.match(said[ids.gloves], /^Tauracle: upgrade \+\d+\.\d% vs Heat Resistant Mitts/);
    assert.match(said[ids.harness], /^Tauracle: upgrade from level 34 /);
    assert.match(said[ids.polearm], /; train Polearms first$/);
    assert.match(
      said[ids.dirk],
      /^Tauracle: one-hand scores \d+\.\d, your two-hand weapon \d+\.\d; not compared/,
    );
    assert.match(said[ids.proc], /^Tauracle: upgrade from level 33 .*; its effect is not counted$/);
    assert.match(
      said[ids.trinket],
      /^Tauracle: trinkets get no verdict, but a slot for it is empty/,
    );
  },
);

for (const [key, who] of Object.entries(WHO)) {
  for (const level of [20, 45]) {
    test(
      `a level ${level} ${key} is offered nothing made for another class, and told of every effect on what is compared`,
      skipIf(skip),
      async () => {
        const all = await judged({ ...who, level }, upTo(level + 10));
        assert.deepEqual(
          all
            .filter(([id, v]) => isUpgrade(v) && !forClass(items.get(id), who.classId))
            .map(([id]) => name(id)),
          [],
        );
        assert.deepEqual(
          all
            .filter(([id, v]) => isWeighed(v) && hasEffect(id) && !namesEffect(v))
            .map(([id]) => name(id)),
          [],
        );
      },
    );
  }
}

const KHOOS_POINT = 13058;
const DUSTWALLOW_DIRK = 279474;
const HULKING_SHIELD = 15891;
for (const [holding, who] of [
  ["druid with a staff", LEVEL_28_TAUREN_AS_WORN],
  [
    "warrior with a two-hand weapon",
    { ...WHO.warrior, spec: 1, level: 28, worn: { 16: KHOOS_POINT } },
  ],
  [
    "warrior with a one-hand weapon and a shield",
    { ...WHO.warrior, spec: 1, level: 28, worn: { 16: DUSTWALLOW_DIRK, 17: HULKING_SHIELD } },
  ],
]) {
  test(
    `a ${holding} in hand hears of every effect on what is weighed, and no item with one counts as settled`,
    skipIf(skip),
    async () => {
      const withEffect = (await judged(who, upTo(60))).filter(
        ([id, v]) => isWeighed(v) && hasEffect(id),
      );
      assert.ok(withEffect.some(([, { verdict: v }]) => v.wrongHand && v.score <= v.equippedScore));
      assert.deepEqual(
        withEffect.filter(([, v]) => !namesEffect(v)).map(([id]) => name(id)),
        [],
      );
      assert.deepEqual(
        withEffect.filter(([, v]) => !v.verdict.unsettled).map(([id]) => name(id)),
        [],
      );
    },
  );
}

test(
  "a hunter gets mail only from level 40, and never a thrown weapon in the place of the bow Auto Shot needs",
  skipIf(skip),
  async () => {
    const type = (id) => {
      const { class: c, subclass } = items.get(id).fields;
      return c * 100 + subclass;
    };
    const offered = async (level) =>
      (await judged({ ...WHO.hunter, level }, upTo(level + 10)))
        .filter(([, v]) => isUpgrade(v))
        .map(([id]) => type(id));
    const [young, old] = [await offered(39), await offered(40)];
    assert.ok(!young.includes(ARMOR * 100 + MAIL));
    assert.ok(old.includes(ARMOR * 100 + MAIL));
    for (const list of [young, old]) assert.ok(!list.includes(WEAPON * 100 + THROWN));
  },
);

test("a mage hears how hard a wand hits, which no caster scale weighs", skipIf(skip), async () => {
  const [[, { line }]] = await judged({ ...WHO.mage, level: 45, worn: { 18: 5215 } }, [18301]);
  assert.match(line, /wand damage is not counted: \d+\.\d a second, yours \d+\.\d/);
});
