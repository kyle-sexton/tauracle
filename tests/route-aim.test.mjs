import assert from "node:assert/strict";
import { after, before, test } from "node:test";

import { harness, missing } from "./route-aim/harness.mjs";
import { skipIf } from "./skip-if.mjs";

const skipHorde =
  missing("Horde").length > 0 && `real data missing: ${missing("Horde").join(", ")}`;
const skipAlliance =
  missing("Alliance").length > 0 && `real data missing: ${missing("Alliance").join(", ")}`;
let horde;
let alliance;
before(async () => {
  if (!skipHorde) horde = await harness("Horde");
  if (!skipAlliance) alliance = await harness("Alliance");
});
after(() => {
  horde?.close();
  alliance?.close();
});

const PAOKA = { uiMapId: 1441, x: 0.178, y: 0.406 };

test(
  "an escort giver's arrow goes to where he stands at the guide point, not to a sighting on his escort path",
  skipIf(skipHorde),
  async () => {
    for (const from of [
      { uiMapId: 1441, x: 0.139, y: 0.317 },
      { uiMapId: 1441, x: 0.132, y: 0.397 },
    ]) {
      const r = await horde.probe("26-30 Ashenvale / Thousand Needles#127", {
        level: 29,
        from,
        near: PAOKA,
      });
      assert.equal(r.aim?.name, "Pao'ka Swiftmountain");
      assert.ok(
        r.aimYards <= 40,
        `from ${from.x},${from.y}: ${JSON.stringify(r.aim.point)} is ${r.aimYards?.toFixed(0)} yd off`,
      );
    }
  },
);

const ESCORTS = `table.insert(__ns.GeneratedAggregate.factions.Horde, { name = "Escorts", faction = "Horde", from = 33, to = 34, zone = "Desolace", uiMapId = 1443, steps = {
  { elements = { { kind = "accept", questId = 5821, text = "Bodyguard for Hire" } }, guards = {}, warnings = {}, point = { space = "map", uiMapId = 1443, zx = 0.665, zy = 0.375 }, text = "Accept" },
  { elements = { { kind = "accept", questId = 7481, text = "Elven Legends" } }, guards = {}, warnings = {}, point = { space = "map", uiMapId = 1444, zx = 0.75, zy = 0.438 }, text = "Accept" },
} })`;

test(
  "the arrow waits where a caravan stops, and follows a giver on a short walk",
  skipIf(skipHorde),
  async () => {
    await horde.run(ESCORTS);
    const cork = await horde.probe("Escorts#1", {
      level: 36,
      from: { uiMapId: 1443, x: 0.581, y: 0.636 },
    });
    assert.deepEqual(
      [cork.plan?.aim, cork.aim?.point.x, cork.aim?.point.y],
      ["Cork Gizelton gives the quest at the arrow: if nobody is there, wait", 0.665, 0.375],
    );
    const sage = await horde.probe("Escorts#2", { level: 58, atGuide: true });
    assert.equal(sage.aim?.name, "Sage Korolusk");
    assert.ok(!/if nobody is there/.test(sage.plan?.aim ?? ""), sage.plan?.aim);
  },
);

const EYES_ON_THE_SKY = `table.insert(__ns.GeneratedAggregate.factions.Horde, { name = "Eyes on the Sky", faction = "Horde", from = 33, to = 34, zone = "Thousand Needles", uiMapId = 1441, steps = {
  { elements = { { kind = "accept", questId = 79364, text = "Eyes on the Sky" } }, filter = "Shaman", guards = { { kind = "minlevel", level = 30 }, { kind = "anyTurnedIn", questIds = { 79360 } } }, warnings = {}, point = { space = "map", uiMapId = 1441, zx = 0.46, zy = 0.514 }, text = "Accept" },
  { elements = { { kind = "turnin", questId = 79364, text = "Eyes on the Sky" } }, filter = "Shaman", guards = {}, warnings = {}, point = { space = "map", uiMapId = 1441, zx = 0.536, zy = 0.428 }, text = "Turn in" },
} })`;

test(
  "one patrolling giver does not take the arrow from the giver standing at the step",
  skipIf(skipHorde),
  async () => {
    await horde.run(EYES_ON_THE_SKY);
    for (const id of ["Eyes on the Sky#1", "Eyes on the Sky#2"]) {
      const r = await horde.probe(id, { class: "SHAMAN", level: 33, atGuide: true });
      assert.equal(r.questId, 79364, `${id} is Eyes on the Sky`);
      assert.equal(r.aim?.point.uiMapId, 1441, `${id}: ${JSON.stringify(r.aim)}`);
      assert.ok(!r.aim.patrol && r.aimYards <= 40, `${id}: ${r.aim.name} ${r.aimYards}`);
    }
  },
);

test(
  "inside the only nearby spot the arrow leads on only within the zone; across a zone it stays",
  skipIf(skipHorde),
  async () => {
    const binding = await horde.probe("6-12 Tirisfal Glades#188", {
      class: "WARLOCK",
      race: "Scourge",
      level: 10,
      atGuide: true,
    });
    assert.equal(binding.aim?.point.uiMapId, 1458, JSON.stringify(binding.aim));
    const prowlers = await horde.probe("12-17 The Barrens#192", {
      level: 14,
      from: { uiMapId: 1413, x: 0.554, y: 0.158 },
      near: { uiMapId: 1413, x: 0.594, y: 0.345 },
    });
    assert.ok(
      prowlers.aim?.area &&
        prowlers.aim.point.uiMapId === 1413 &&
        prowlers.aim.name === "Savannah Prowler",
      `the same-zone lead-on stays: ${JSON.stringify(prowlers.aim)}`,
    );
    assert.equal(prowlers.plan?.kind, "step", prowlers.plan?.text);
  },
);

test(
  "a spawn tagged to a city map over the zone does not turn a step in the zone into a walk into the city",
  skipIf(skipHorde),
  async () => {
    for (const [id, uiMapId, opts] of [
      ["6-12 Tirisfal Glades#179", 1420, { race: "Scourge", level: 9 }],
      ["6-12 Mulgore#221", 1412, { level: 9 }],
    ]) {
      const r = await horde.probe(id, opts);
      assert.equal(r.plan?.kind, "step", `${id}: ${r.plan?.text}`);
      assert.equal(r.aim?.point.uiMapId, uiMapId, id);
    }
    const gate = await horde.probe("6-10 Durotar#210", { race: "Orc", class: "WARRIOR", level: 8 });
    assert.deepEqual([gate.plan?.kind, gate.plan?.text], ["crossing", "Walk into Orgrimmar"]);
  },
);

test(
  "a mob with spawns tagged to the city over its zone plans no walk into the city from anywhere near the step",
  skipIf(skipHorde),
  async () => {
    const r = await horde.run(`
local id, api = "6-12 Mulgore#217", __ns.ClientApi
local g = H.point(H.step(id))
local gx, gy, inst = api.MapToWorld(g.uiMapId, g.x, g.y)
__out = { total = 0, crossings = {} }
for dx = -120, 120, 40 do for dy = -120, 120, 40 do
  local x, y = api.WorldToMap(inst, gx + dx, gy + dy, g.uiMapId)
  local r = H.probe(id, { level = 9, from = { uiMapId = g.uiMapId, x = x, y = y } })
  __out.total = __out.total + 1
  if not (r.plan and r.plan.kind == "step") then __out.crossings[#__out.crossings + 1] = dx .. "," .. dy .. " " .. tostring(r.plan and r.plan.text) end
end end`);
    assert.equal(r.total, 49);
    assert.deepEqual(r.crossings ?? [], []);
  },
);

test(
  "a collect bought from the step target aims at the guide point, not at where the item drops",
  skipIf(skipHorde),
  async () => {
    const r = await horde.probe("6-12 Mulgore#210", { level: 9 });
    assert.equal(r.aim, undefined, JSON.stringify(r.aim));
    assert.ok(r.arrowYards < 1, `${JSON.stringify(r.plan?.arrow)}`);
  },
);

test(
  "an item override that misses the guide's zone does not send the arrow to another zone",
  skipIf(skipHorde),
  async () => {
    const fireTar = await horde.probe("12-17 The Barrens#33", {
      class: "SHAMAN",
      race: "Orc",
      level: 12,
      atGuide: true,
    });
    assert.equal(fireTar.aim?.point.uiMapId, 1413, JSON.stringify(fireTar.aim));
    assert.ok(fireTar.aimYards <= 60, `${fireTar.aimYards}`);
    const horn = await horde.probe("17-22 Stonetalon/Barrens/Ashenvale#55", {
      level: 17,
      atGuide: true,
    });
    assert.equal(horn.aim?.point.uiMapId, 1413, JSON.stringify(horn.aim));
    assert.equal(horn.plan?.kind, "step");
  },
);

test(
  "an item whose droppers near the guide point are none keeps the arrow on the guide's own waypoints",
  skipIf(skipAlliance),
  async () => {
    const r = await alliance.probe("11-12 Elwynn (Dwarf/Gnome)#78", {
      race: "Dwarf",
      class: "PALADIN",
      level: 11,
      atGuide: true,
    });
    assert.equal(r.plan?.kind, "step", r.plan?.text);
    assert.equal(r.plan.arrow?.uiMapId, 1429, JSON.stringify(r.plan.arrow));
    assert.ok(r.arrowYards <= 120, `${JSON.stringify(r.aim)} ${r.arrowYards}`);
  },
);

test(
  "an item a vendor sells keeps the arrow on the vendor where the guide buys it, not on to the next seller",
  skipIf(skipAlliance),
  async () => {
    const helbrek = { uiMapId: 1437, x: 0.106, y: 0.608 };
    const r = await alliance.probe("23-24 Wetlands#37", {
      race: "Human",
      class: "WARRIOR",
      level: 23,
    });
    assert.equal(r.plan?.arrow?.uiMapId, 1437, JSON.stringify(r.plan));
    assert.ok(
      Math.hypot(r.plan.arrow.x - helbrek.x, r.plan.arrow.y - helbrek.y) < 0.002,
      `Innkeeper Helbrek, whose stock lists Flagon of Dwarven Honeymead: ${JSON.stringify(r.plan.arrow)}`,
    );
    assert.ok(r.arrowYards <= 40, `${r.arrowYards}`);
  },
);

test(
  "a giver listed in two coordinate frames gets the same arrow from either side of town",
  skipIf(skipAlliance),
  async () => {
    const conacher = { uiMapId: 1433, x: 0.245, y: 0.443 };
    for (const from of [
      { uiMapId: 1433, x: 0.4, y: 0.4 },
      { uiMapId: 1433, x: 0.15, y: 0.5 },
    ]) {
      const r = await alliance.probe("24-27 Redridge/Duskwood#28", {
        race: "Human",
        class: "WARRIOR",
        level: 24,
        from,
        near: conacher,
      });
      assert.equal(r.aim?.name, "Bailiff Conacher");
      assert.ok(r.aimYards <= 40, `from ${from.x}: ${JSON.stringify(r.aim.point)} ${r.aimYards}`);
    }
  },
);

test(
  "Alliance: the Voidwalker spot in Stormwind keeps the arrow; a Stormwind auctioneer collect aims at the guide point",
  skipIf(skipAlliance),
  async () => {
    const binding = await alliance.probe("6-11 Elwynn Forest#172", {
      race: "Human",
      class: "WARLOCK",
      level: 10,
      variant: "survival",
      from: { uiMapId: 1453, x: 0.391, y: 0.843 },
    });
    assert.equal(binding.aim?.point.uiMapId, 1453, JSON.stringify(binding.aim));
    const jaxon = await alliance.probe("11-13 Loch Modan#54", {
      race: "Human",
      class: "WARRIOR",
      level: 12,
      variant: "survival",
    });
    assert.equal(jaxon.plan?.kind, "step", jaxon.plan?.text);
    assert.ok(jaxon.arrowYards < 1, JSON.stringify(jaxon.plan?.arrow));
  },
);

const TUROK_FLIGHTS = {
  "Sun Rock Retreat, Stonetalon Mountains": { x: 1040.2, y: 967.5, inst: 1 },
  "Zoram'gar Outpost, Ashenvale": { x: 995.1, y: 3371.5, inst: 1 },
  "Freewind Post, Thousand Needles": { x: -2416.4, y: -5409.5, inst: 1 },
  "Ratchet, The Barrens": { x: -3771.4, y: -900.9, inst: 1 },
  "Orgrimmar, Durotar": { x: -4315.8, y: 1675.9, inst: 1 },
  "Splintertree Post, Ashenvale": { x: -2523.2, y: 2308.6, inst: 1 },
  "Camp Taurajo, The Barrens": { x: -1882.7, y: -2380.7, inst: 1 },
  "Thunder Bluff, Mulgore": { x: 28.5, y: -1200.4, inst: 1 },
  "Crossroads, The Barrens": { x: -2599.7, y: -436.7, inst: 1 },
};
const TUROK_KNOWN = Object.fromEntries(
  [...Object.keys(TUROK_FLIGHTS), "Splintertree"].map((k) => [k, true]),
);

test(
  "from Ashenvale a druid's key training stop flies to a Thunder Bluff trainer, not to one a long walk from the landing",
  skipIf(skipHorde),
  async () => {
    for (const n of [40, 45, 53, 66]) {
      const id = `26-30 Ashenvale / Thousand Needles#${n}`;
      const r = await horde.train(id, { known: TUROK_KNOWN, at: TUROK_FLIGHTS });
      assert.equal(r?.trip, "fly", `${id}: ${JSON.stringify(r)}`);
      assert.equal(r.point.uiMapId, 1456, `${id}: ${r.text}`);
    }
  },
);

test(
  "a Darkshore step RestedXP wrote on the Felwood map plans no walk out through Ashenvale from Auberdine",
  skipIf(skipAlliance),
  async () => {
    const auberdine = { uiMapId: 1439, x: 0.37, y: 0.44 };
    for (const [id, variant] of [
      ["15-18 Darkshore#14", "survival"],
      ["11-13 Darkshore (Night Elf)#22", "survival"],
      ["20-21 Darkshore/Ashenvale#40", "survival"],
    ]) {
      const r = await alliance.probe(id, {
        race: "NightElf",
        class: "WARRIOR",
        level: 15,
        variant,
        from: auberdine,
      });
      assert.equal(r.guide?.uiMapId, 1439, id);
      assert.equal(r.plan?.kind, "step", `${id}: ${r.plan?.text}`);
    }
  },
);

test(
  "a druid in Moonglade is sent to the free flight out, named by where it lands",
  skipIf(skipAlliance),
  async () => {
    const text = await alliance.run(`
H.class, H.race, H.level = "DRUID", "NightElf", 20
__ns.ClientApi.PlayerClass = function() return "DRUID" end
__ns.Flights.ready = true
H.stand(1450, 0.48, 0.67)
local known = {}
TauracleCharacter.flights = { seen = true, known = known, at = {} }
for _, m in ipairs(__ns.Flights:Masters()) do
  local n = m.names[1]
  if n and (n:find("Auberdine") or n:find("Rut'theran")) then known[n] = true end
end
local trip = __ns.Facade.Route:Voyage({ uiMapId = 1455, x = 0.68, y = 0.42 }, 99999)
__out = { text = trip and trip.text }`);
    assert.match(
      text.text ?? "",
      /^Fly to Rut'theran Village from Silva Fil'naveth, Moonglade, then take the boat at /,
    );
  },
);
