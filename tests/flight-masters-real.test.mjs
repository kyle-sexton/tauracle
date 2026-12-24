import assert from "node:assert/strict";
import { test } from "node:test";

import { globalAsJson } from "../tools/lua.mjs";
import { byCodeUnit } from "../tools/order.mjs";
import { harness, missing } from "./route-stops/harness.mjs";
import { skipIf } from "./skip-if.mjs";

/** Taxi names the data times that no flight path is learned at. */
const NO_MASTER = {};

const READ = String.raw`
local ns = __addon_ns
local F = ns.Flights
TauracleCharacter = { mode = "fast", schema = 1, flights = { seen = true, known = { ["Grom'gol, Stranglethorn"] = true } }, route = {} }
local out = { masters = {}, named = {}, unlearned = {} }
for _, m in ipairs(F:Masters()) do
  out.masters[#out.masters + 1] = { id = m.id, name = m.name, names = m.names, to = m.to }
end
for name in pairs(ns.Sources:Ask("TravelSource", "FlightTimes", "Horde").value) do out.named[#out.named + 1] = name end
for _, m in ipairs(F:Unlearned()) do out.unlearned[#out.unlearned + 1] = { id = m.id, town = m.town, location = m.location } end
out.booty = F:Knows("Booty Bay, Stranglethorn")
__masters = out`;

const skip = missing.length
  ? `needs the locally built data addons (missing ${missing.join(", ")})`
  : false;

test(
  "every Horde flight master is the taxi node it stands at, and every timed node has one",
  skipIf(skip),
  async () => {
    const h = await harness();
    try {
      await h.lua.doString(READ);
      const { masters, named, unlearned, booty } = await globalAsJson(h.lua, "__masters");
      assert.deepEqual(
        masters
          .filter((m) => !m.to && m.names.length !== 1)
          .map((m) => `${m.id} ${m.name}: ${m.names}`),
        [],
      );
      const at = Object.fromEntries(masters.map((m) => [m.id, m.names[0]]));
      assert.deepEqual(
        [1387, 2858, 3615, 255993].map((id) => at[id]),
        [
          "Grom'gol, Stranglethorn",
          "Booty Bay, Stranglethorn",
          "Crossroads, The Barrens",
          "Rog'mar, Riverglades",
        ],
      );
      const served = new Set(masters.map((m) => m.names[0]));
      assert.deepEqual(
        named.filter((n) => !served.has(n)).sort(),
        Object.keys(NO_MASTER).sort(byCodeUnit),
      );
      const offered = Object.fromEntries(unlearned.map((m) => [m.id, [m.town, m.location]]));
      assert.deepEqual(
        offered[2858],
        ["Booty Bay", "Booty Bay, Stranglethorn"],
        "knowing Grom'gol does not stand for Booty Bay",
      );
      assert.equal(booty, false, "nor does its zone settle the step that names Booty Bay");
      assert.equal(offered[1387], undefined, "Grom'gol is known");
    } finally {
      h.close();
    }
  },
);
