import assert from "node:assert/strict";
import { test } from "node:test";

import { globalAsJson } from "../tools/lua.mjs";
import { harness, missing } from "./route-stops/harness.mjs";
import { skipIf } from "./skip-if.mjs";

const skip = missing.length ? `missing ${missing.join(", ")}` : false;
const TN = "26-30 Ashenvale / Thousand Needles#";

test(
  "a quest a looted item starts names the mob and the item, then the item once it is in the bags",
  skipIf(skip),
  async () => {
    const h = await harness();
    try {
      await h.lua.doString("__addon_ns.MapPins.SetLines = function() end");
      const done = [4542, 1149, 4841, 5064, 4767, 4904, 4821, 4865, 4770];
      for (const [held, want] of [
        [0, "Kill Galak Messenger, loot and use Assassination Note"],
        [1, "Use Assassination Note"],
      ]) {
        await h.lua.doString(
          `__addon_ns.ClientApi.ItemCount = function(id) return id == 12564 and ${held} or 0 end`,
        );
        const r = await h.run({
          level: 28,
          xp: 40075,
          max: 41400,
          log: [],
          done,
          mark: `${TN}137`,
          doneBeforeMark: false,
          at: { uiMapId: 1441, x: 0.215, y: 0.323 },
        });
        assert.ok(r.ok, r.err);
        await h.lua.doString(`local r = __addon_ns.Facade.Route local c = r.current
__o = { id = c.value.id, text = r:View(c.value, nil, nil, c.waiting, c.note, true).text, head = __addon_ns.RouteLine.model and __addon_ns.RouteLine.model.action }`);
        const o = await globalAsJson(h.lua, "__o");
        assert.equal(o.id, `${TN}137`);
        assert.equal(o.head, want);
        assert.ok(o.text.includes(`${want}: Assassination Plot`), o.text);
        assert.doesNotMatch(o.text, /Accept Assassination Plot/);
      }
    } finally {
      h.close();
    }
  },
);
