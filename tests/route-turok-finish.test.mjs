import assert from "node:assert/strict";
import { test } from "node:test";

import { globalAsJson } from "../tools/lua.mjs";
import { harness, missing } from "./route-stops/harness.mjs";
import { skipIf } from "./skip-if.mjs";

const skip = missing.length ? `missing ${missing.join(", ")}` : false;
const TN = "26-30 Ashenvale / Thousand Needles#";
const ARNAK = { id: 5147, complete: false, objectives: [{ have: 0, need: 1, done: false }] };
const CHAIN = [4542, 1149, 4841, 5064, 4767, 4904, 4821, 4865, 5062, 5088, 4770, 4881, 4966];

test(
  "at level 30, when Wanted: Arnak Grimtotem is safe again, the route leads to Arnak and not to the turn-in",
  skipIf(skip),
  async () => {
    const h = await harness();
    try {
      await h.lua.doString(
        '__addon_ns.MapPins.SetLines = function() end __addon_ns.ClientApi.QuestObjectiveProgress = function() return "", 0, 1 end',
      );
      for (const [x, y] of [
        [0.45, 0.49],
        [0.676, 0.64],
        [0.39, 0.28],
      ]) {
        const r = await h.run({
          level: 30,
          xp: 409,
          max: 47300,
          log: [ARNAK],
          done: CHAIN,
          mark: `${TN}178`,
          doneBeforeMark: false,
          at: { uiMapId: 1441, x, y },
        });
        assert.ok(r.ok, r.err);
        await h.lua.doString(`local r = __addon_ns.Facade.Route local c = r.current
__o = { id = c.value.id, mark = r:Mark("standard").id, text = r:View(c.value, nil, nil, c.waiting, c.note, true).text, aim = r:Aim(c.value), plan = r.plan and r.plan.kind }`);
        const o = await globalAsJson(h.lua, "__o");
        assert.deepEqual(
          [o.id, o.mark, o.plan, o.aim?.name],
          [`${TN}178`, `${TN}178`, "step", "Arnak Grimtotem"],
        );
        assert.ok(
          Math.hypot(o.aim.point.x - 0.386, o.aim.point.y - 0.274) < 0.02 &&
            o.aim.point.uiMapId === 1441,
          JSON.stringify(o.aim.point),
        );
        assert.match(o.text, /Finish Wanted - Arnak Grimtotem/);
        assert.doesNotMatch(o.text, /Turn in Wanted/);
      }
    } finally {
      h.close();
    }
  },
);
