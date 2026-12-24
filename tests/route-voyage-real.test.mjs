import assert from "node:assert/strict";
import { test } from "node:test";

import { globalAsJson } from "../tools/lua.mjs";
import { harness, missing, toLua } from "./route-stops/harness.mjs";
import { skipIf } from "./skip-if.mjs";

const GUIDE = String.raw`
local ns, H = __addon_ns, __harness
local route = ns.Facade.Route
local NOW = 5000
function __leg(s)
  NOW = NOW + 100
  ns.ClientApi.Now = function() return NOW end
  local known = {}
  for _, name in ipairs(s.known) do known[name] = true end
  H.log.level = s.level
  TauracleCharacter = { mode = "fast", schema = 1, flights = { seen = true, known = known }, route = {} }
  local w = H.world(s.from)
  H.player.x, H.player.y, H.player.inst, H.player.map = w.x, w.y, w.inst, s.from.uiMapId
  local plan = route:Guide({ id = "voyage", variant = "standard", elements = {}, point = { uiMapId = s.to.uiMapId, zx = s.to.x, zy = s.to.y } })
  return { kind = plan.kind, to = plan.to, text = plan.text }
end`;

const at = (uiMapId, x, y) => ({ uiMapId, x: x / 100, y: y / 100 });
const [ORG, GADGETZAN, ZORAMGAR, STONARD, GROMGOL, TARREN, HAMMERFALL, CROSSROADS, FREEWIND] = [
  "Orgrimmar, Durotar",
  "Gadgetzan, Tanaris",
  "Zoram'gar Outpost, Ashenvale",
  "Stonard, Swamp of Sorrows",
  "Grom'gol, Stranglethorn",
  "Tarren Mill, Hillsbrad",
  "Hammerfall, Arathi",
  "Crossroads, The Barrens",
  "Freewind Post, Thousand Needles",
];

const LEGS = [
  [
    "from Zoram'gar he flies to the zeppelin for Stranglethorn",
    {
      level: 30,
      from: at(1440, 11.8, 34.6),
      to: at(1434, 35.6, 10.4),
      known: [ZORAMGAR, ORG, CROSSROADS],
    },
    {
      kind: "flight",
      to: ORG,
      text: "Fly to Orgrimmar from Andruk, Zoram'gar Outpost, then take the zeppelin to Grom'gol",
    },
  ],
  [
    "from Stonard he flies to Grom'gol for the zeppelin to Kalimdor",
    { level: 32, from: at(1435, 46, 54.4), to: at(1443, 52, 28.8), known: [STONARD, GROMGOL, ORG] },
    {
      kind: "flight",
      to: GROMGOL,
      text: "Fly to Grom'gol from Breyk, Stonard, then take the zeppelin to Orgrimmar",
    },
  ],
  [
    "from Grom'gol to Hillsbrad he takes the zeppelin up the same continent",
    { level: 30, from: at(1434, 32.2, 28.8), to: at(1424, 61.6, 20.4), known: [GROMGOL] },
    { kind: "dock", text: "Take the zeppelin at Grom'gol to Undercity" },
  ],
  [
    "Riverglades is reached by the boat from Steamwheedle Port, no road leading there",
    { level: 35, from: at(1446, 51.6, 27.8), to: at(2548, 59.4, 45.4), known: [GADGETZAN] },
    { kind: "dock", text: "Take the boat at Steamwheedle Port to Powderfuse Port" },
  ],
  [
    "from Booty Bay to Riverglades, past a continent he is already on",
    {
      level: 35,
      from: at(1434, 27, 77.2),
      to: at(2548, 59.4, 45.4),
      known: [GADGETZAN, "Ratchet, The Barrens"],
    },
    { kind: "dock", text: "Take the boat at Booty Bay to Ratchet" },
  ],
  [
    "he walks to Badlands round the Burning Steppes, and not through it, at 36",
    {
      level: 36,
      from: at(1434, 32.2, 28.8),
      to: at(1418, 2.6, 46),
      known: [GROMGOL, HAMMERFALL, TARREN, "Undercity, Tirisfal"],
    },
    { kind: "dock", text: "Take the zeppelin at Grom'gol to Undercity" },
  ],
  [
    "he walks from Thousand Needles to Desolace by Stonetalon, not through Feralas, at 29",
    { level: 29, from: at(1441, 21.6, 32.6), to: at(1443, 52, 28.8), known: [FREEWIND] },
    { kind: "crossing", text: "Walk into The Barrens, then Stonetalon Mountains, then Desolace" },
  ],
  [
    "beside Rog'mar's flight master he goes to the boat, not on a flight to where he stands",
    {
      level: 37,
      from: at(2548, 59.4, 45),
      to: at(1445, 36.6, 35.4),
      known: ["Rog'mar, Riverglades", "Kargath, Badlands"],
    },
    { kind: "dock", text: "Take the boat at Powderfuse Port to Steamwheedle Port" },
  ],
  [
    "beside Grom'gol's flight master he takes the zeppelin",
    {
      level: 32,
      from: at(1434, 32.6, 29.2),
      to: at(1443, 52, 28.8),
      known: [GROMGOL, ORG, "Kargath, Badlands"],
    },
    { kind: "dock", text: "Take the zeppelin at Grom'gol to Orgrimmar" },
  ],
  [
    "a stop beside him stays a plain arrow",
    { level: 30, from: at(1434, 35.6, 10.4), to: at(1434, 35.6, 10.8), known: [GROMGOL] },
    { kind: "step" },
  ],
];

const skip = missing.length
  ? `needs the locally built data addons (missing ${missing.join(", ")})`
  : false;

test(
  "a far step is reached by the quickest mix of walks, flights, boats and zeppelins",
  skipIf(skip),
  async (t) => {
    const h = await harness();
    try {
      await h.lua.doString(GUIDE);
      for (const [name, leg, want] of LEGS) {
        await t.test(name, async () => {
          await h.lua.doString(`__got = __leg(${toLua(leg)})`);
          assert.deepEqual(await globalAsJson(h.lua, "__got"), want);
        });
      }
    } finally {
      h.close();
    }
  },
);
