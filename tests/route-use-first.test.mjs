import assert from "node:assert/strict";
import { test } from "node:test";

import { globalAsJson } from "../tools/lua.mjs";
import { harness, missing } from "./route-stops/harness.mjs";
import { skipIf } from "./skip-if.mjs";

const skip = missing.length ? `missing ${missing.join(", ")}` : false;
const TN = "26-30 Ashenvale / Thousand Needles#";

test(
  "a step that uses an item on an object leads to the object before the mob",
  skipIf(skip),
  async () => {
    const h = await harness();
    try {
      await h.lua.doString(
        '__addon_ns.MapPins.SetLines = function() end __addon_ns.ClientApi.QuestObjectiveProgress = function() return "", 0, 1 end',
      );
      const done = [4542, 1149, 4841, 5064, 4767, 4904, 4821, 4865, 4770, 5062];
      for (const [lit, want] of [
        [false, "Sacred Fire of Life"],
        [true, "Arikara"],
      ]) {
        const log = [
          {
            id: 5088,
            complete: false,
            objectives: [
              { have: 0, need: 1, done: false },
              { have: lit ? 1 : 0, need: 1, done: lit },
            ],
          },
        ];
        const r = await h.run({
          level: 29,
          xp: 1817,
          max: 44300,
          log,
          done,
          mark: `${TN}165`,
          doneBeforeMark: false,
          at: { uiMapId: 1441, x: 0.36, y: 0.31 },
        });
        assert.ok(r.ok, r.err);
        await h.lua.doString(
          "local r = __addon_ns.Facade.Route __o = { id = r.current.value.id, name = (r:Aim(r.current.value) or {}).name }",
        );
        assert.deepEqual(await globalAsJson(h.lua, "__o"), { id: `${TN}165`, name: want });
      }
    } finally {
      h.close();
    }
  },
);
