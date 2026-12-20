import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { decide } from '../tools/consensus.mjs';
import { validateAuthority } from '../tools/forever/vet.mjs';

const P = (uiMapId, x, y) => ({ uiMapId, x, y });
const at = (source, value, extra = {}) => ({
  value,
  url: `https://src/${source}`,
  checkedAt: 't',
  ...extra,
});

const KINDS = [
  ['npc', 240, 'Marshal Dughan'],
  ['object', 35, "Captain's Footlocker"],
  ['item', 1307, 'Gold Pickup Schedule'],
];

for (const field of ['start', 'end']) {
  for (const [kind, id, name] of KINDS) {
    test(`${field} ${kind}: a seen ForeverDB winner without a name takes Wowhead's name for the same ${kind} and keeps its own spots`, () => {
      const d = decide(field, {
        foreverdb: at('foreverdb', { kind, id, points: [P(1429, 0.421, 0.66)] }, { seen: true }),
        wowhead: at('wowhead', {
          kind,
          id,
          name,
          points: [P(1429, 0.422, 0.658), P(1429, 0.9, 0.1)],
        }),
        questie: { value: { kind: null, id: null, points: [P(1429, 0.2, 0.2)] }, file: 'q' },
      });
      assert.equal(d.winner, 'foreverdb');
      assert.deepEqual(d.override.value, { kind, id, name, points: [P(1429, 0.421, 0.66)] });
    });
  }
}

test('end: a winner naming another entity than the loser takes nothing from it', () => {
  const d = decide('end', {
    foreverdb: at('foreverdb', { kind: 'npc', id: 3, points: [P(1429, 0.5, 0.5)] }, { seen: true }),
    wowhead: at('wowhead', { kind: 'npc', id: 4, name: 'Other', points: [P(1429, 0.5, 0.5)] }),
    questie: { value: { kind: null, id: null, points: [P(1429, 0.2, 0.2)] }, file: 'q' },
  });
  assert.deepEqual(d.override.value, { kind: 'npc', id: 3, points: [P(1429, 0.5, 0.5)] });
});

test("end: a winner with its own name keeps it over the loser's", () => {
  const d = decide('end', {
    foreverdb: at('foreverdb', { kind: 'item', id: 9, name: 'Own', points: [] }, { seen: true }),
    wowhead: at('wowhead', { kind: 'item', id: 9, name: 'Other', points: [] }),
  });
  assert.equal(d.value.name, 'Own');
});

test("end with fillPoints: the loser's spots beyond the radius join the winner's, the near ones do not", () => {
  const json = JSON.parse(
    readFileSync(join(import.meta.dirname, '..', 'data', 'authority.json'), 'utf8'),
  );
  json.types.quest.end.fillPoints = true;
  const d = decide(
    'end',
    {
      foreverdb: at(
        'foreverdb',
        { kind: 'npc', id: 240, points: [P(1429, 0.421, 0.66)] },
        { seen: true },
      ),
      wowhead: at('wowhead', {
        kind: 'npc',
        id: 240,
        name: 'Marshal Dughan',
        points: [P(1429, 0.422, 0.658), P(1429, 0.9, 0.1)],
      }),
    },
    validateAuthority(json),
  );
  assert.deepEqual(d.value, {
    kind: 'npc',
    id: 240,
    name: 'Marshal Dughan',
    points: [P(1429, 0.421, 0.66), P(1429, 0.9, 0.1)],
  });
});
