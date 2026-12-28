import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { after, before, describe, test } from "node:test";

import { addonRoot } from "../tools/config.mjs";
import { globalAsJson } from "../tools/lua.mjs";
import { XP_TO_LEVEL } from "../tools/route-bench.mjs";
import { loadRoute } from "./route-lua.mjs";
import { harness, missing, turokLog } from "./route-stops/harness.mjs";
import { missingFiles, skipIf } from "./skip-if.mjs";

const skip = missing.length ? `missing ${missing.join(", ")}` : false;
const G = "26-30 Ashenvale / Thousand Needles";
const grind = turokLog("turok-28-grind.json");
const ashenvale = turokLog("turok-28-ashenvale.json");
const TURNED_IN_BEFORE_181 = [4904, 5064, 4767, 4966];
const FREEWIND = { uiMapId: 1441, x: 0.46, y: 0.515 };
const THUNDER_BLUFF = { uiMapId: 1456, x: 0.45, y: 0.55 };
const FROSTMAW_GIVER = { uiMapId: 1456, x: 0.612, y: 0.806 };
const FATE_GIVER = { uiMapId: 1456, x: 0.362, y: 0.598 };

const fills = (r) =>
  r.journal.filter((j) => j.kind === "route-fill").map((j) => ({ quest: j.subject, ...j.data }));

describe("the real route service on Turok's saved state", { skip }, () => {
  let h;
  before(async () => {
    h = await harness();
  });
  after(() => h?.close());

  const alliance = join(addonRoot, "Tauracle_RouteAlliance", "Aggregate.lua");
  test(
    "without local mobs the side-work threshold uses the median camp rate across both factions",
    skipIf(missingFiles([alliance])),
    async () => {
      const { lua } = h;
      await loadRoute(lua, readFileSync(alliance, "utf8"), "__alliance", "GeneratedAggregate");
      await lua.doString(`
local __need = {${XP_TO_LEVEL.join(",")}}
local ns = __addon_ns
local Fill, api = ns.RouteFill, ns.ClientApi
__ratios = {}
local sets = { Horde = ns.GeneratedAggregate.factions.Horde, Alliance = __alliance.factions.Alliance }
for faction, guides in pairs(sets) do
  for level = 10, 55 do
    local seen = {}
    for _, g in ipairs(guides) do
      if g.uiMapId and g.from <= level and level <= g.to and not seen[g.uiMapId] then
        seen[g.uiMapId] = true
        local camp = Fill.GrindCamp({ source = ns.Mobs, size = api.MapSize, uiMapId = g.uiMapId, x = 0.5, y = 0.5, level = level, faction = faction,
          toGo = __need[level + 1], risky = function() return false end })
        local rate = camp and Fill.GrindAt({ source = ns.Mobs, size = api.MapSize, level = level, faction = faction, uiMapId = g.uiMapId, x = camp.point.x, y = camp.point.y })
        if rate then __ratios[#__ratios + 1] = rate / Fill.EvenRate(level) end
      end
    end
  end
end
local ctx = { level = 28, faction = "Horde" }
local current = { value = { id = "unplaced", elements = {} } }
local player = __harness.player
local map = player.map
player.map = nil
local weighed = ns.RouteStops.Weighing(current, ctx, player)
player.map = map
__fallback = weighed.grind / Fill.EvenRate(ctx.level, ns.RoutePace:Kill())
__alliance = nil`);
      const rates = (await globalAsJson(lua, "__ratios")).sort((a, b) => a - b);
      assert.ok(rates.length > 500, `zone-levels with a camp (${rates.length})`);
      const mid = (rates.length - 1) / 2;
      const median = (rates[Math.floor(mid)] + rates[Math.ceil(mid)]) / 2;
      const expected = Math.round(median / 0.05) * 0.05;
      const fallback = lua.global.get("__fallback");
      assert.ok(Math.abs(fallback - expected) < 1e-9, `expected ${expected}, got ${fallback}`);
    },
  );

  const atGrind = (o = {}) =>
    h.run({
      level: 28,
      xp: grind.fixture.xp,
      max: grind.fixture.max,
      mark: grind.fixture.mark,
      at: grind.fixture.position,
      log: grind.log,
      ...o,
    });

  test("a grind step measures grinding: the fill offers only quests that beat it, and side work faces the same bar", async (t) => {
    const r = await atGrind();
    const fill = fills(r).at(-1);
    t.diagnostic(
      `shown ${r.shown}; fill ${JSON.stringify(fill)}; notes ${JSON.stringify(r.notes)}`,
    );
    assert.equal(r.guided, `${G}#134`);
    assert.ok(
      fill.rate >= 250 && fill.rate <= 400,
      `the grind rate at Thousand Needles #134 is measured (${fill.rate})`,
    );
    assert.ok(
      fill.offered < fill.weighed,
      `${fill.offered} of ${fill.weighed} quests beat grinding, not all`,
    );
    const low = r.work.filter((w) => !(w.bar >= fill.rate - 0.001));
    assert.ok(r.work.length > 0);
    assert.deepEqual(low, [], "every side-work bar is at least the grind rate");
    assert.ok(
      r.notes.some((n) => n.startsWith("Grinding at the guide's spot: about ")),
      "the hover gives the estimate",
    );
  });

  test("in a town the grind is measured at the guide's grind spot, not where the player stands", async () => {
    const spot = fills(await atGrind()).at(-1).rate;
    const r = await atGrind({ at: THUNDER_BLUFF });
    assert.equal(
      fills(r).at(-1).rate,
      spot,
      "Thunder Bluff has no mob to grind; the rate is the step's",
    );
    assert.deepEqual([...new Set(r.work.map((w) => Math.round(w.bar)))], [spot]);
    assert.equal(
      r.shownMap,
      1441,
      `the stop shown (${r.shown}) is in Thousand Needles, where the grind is`,
    );
    assert.ok(
      !r.work.some((w) => r.shown === `tauracle:work:${w.questId}`),
      "no side work passes a zero bar",
    );
  });

  test("a fill pays for the trip back to the grind: no flight to Thunder Bluff for one turn-in the guide makes later", async () => {
    const r = await atGrind({
      at: { uiMapId: 1441, x: 0.456, y: 0.504 },
      log: [...grind.log, { id: 5062, complete: true }],
      done: TURNED_IN_BEFORE_181,
    });
    assert.equal(r.shown, `${G}#134`, `shown ${r.shown} (${r.plan?.text})`);
  });

  test("at #181 the fill weighs a quest by the time it adds to the trip to the grind spot", async (t) => {
    const at181 = (o) => atGrind({ mark: `${G}#181`, done: TURNED_IN_BEFORE_181, ...o });
    const short = { xp: grind.fixture.max - 6000 };
    const long = await at181({ at: FREEWIND });
    assert.equal(
      long.shown,
      "30-32 Thousand Needles#14",
      `a long grind gives way to the quests there (shown ${long.shown})`,
    );
    const freewind = await at181({ ...short, at: FREEWIND });
    assert.equal(
      freewind.shown,
      `${G}#181`,
      `from Freewind no Barrens quest beats grinding at the spot (shown ${freewind.shown})`,
    );
    const border = { ...short, level: 29, at: { uiMapId: 1444, x: 0.889, y: 0.412 } };
    const untaken = await at181(border);
    const harvester = fills(untaken).filter((f) => String(f.quest) === "897");
    assert.ok(
      untaken.shown !== "tauracle:fill:897" && harvester.length === 0,
      `The Harvester starts from a rare mob's drop, so it is no stop (shown ${untaken.shown})`,
    );
    const feralas = await at181({ ...border, log: [...grind.log, { id: 897, complete: true }] });
    t.diagnostic(`shown ${feralas.shown}; fill ${JSON.stringify(fills(feralas).at(-1))}`);
    assert.equal(
      feralas.shown,
      "tauracle:fill:897",
      "from the Feralas border The Harvester lies on the way and still pays",
    );
  });

  test("open work by the straight line of a long flight, in a third zone, is no stop on the way", async (t) => {
    const r = await h.run({
      level: 28,
      mark: `${G}#101`,
      at: ashenvale.fixture.position,
      log: ashenvale.log.filter((q) => !q.complete),
      skipped: { "6442:o": true },
      worthAll: true,
    });
    const third = r.work.filter((w) => w.yards <= 400 && !r.maps.includes(w.map));
    t.diagnostic(
      `third-map work within 400 yd: ${third.map((w) => `${w.questId}@${w.map} ${w.yards}yd`).join(", ")}`,
    );
    assert.ok(
      third.some((w) => w.questId === 1062) && third.some((w) => w.questId === 868),
      "Goblin Invaders and Egg Hunt sit by the line",
    );
    assert.ok(
      !third.some((w) => r.shown === `tauracle:work:${w.questId}`),
      `shown ${r.shown}: ${r.reason}`,
    );
  });

  test("a passed red quest comes back while green and is let go once gray", async () => {
    const green = await h.run({
      level: 34,
      mark: grind.fixture.mark,
      at: FATE_GIVER,
      log: [],
      red: [1102],
    });
    assert.equal(green.shown, "tauracle:red:1102");
    const gray = await h.run({
      level: 55,
      mark: grind.fixture.mark,
      at: FATE_GIVER,
      log: [],
      red: [1102],
    });
    assert.notEqual(gray.shown, "tauracle:red:1102");
    assert.deepEqual(gray.savedRed, [], "A Vengeful Fate (34) at 55 leaves the saved red set");
  });

  test("a passed red quest the walk would leave out as too dangerous is not offered, and is kept for later", async () => {
    assert.ok((await h.element("accept", 1136, 34)).back, "Frostmaw (37) is held at 34");
    const r = await h.run({
      level: 34,
      mark: grind.fixture.mark,
      at: FROSTMAW_GIVER,
      log: [],
      red: [1136],
    });
    assert.notEqual(r.shown, "tauracle:red:1136");
    assert.deepEqual(r.savedRed, [1136]);
  });

  test("a follow-up the guide names only behind the quest before it is kept when that quest is passed red: The Escape (863) after Ignition (858)", async () => {
    const B = "12-17 The Barrens";
    const sludge = { uiMapId: 1413, x: 0.56, y: 0.08 };
    const passed = await h.run({
      level: 14,
      mark: `${B}#194`,
      at: sludge,
      log: [],
      undone: [858, 863],
    });
    assert.deepEqual(passed.savedRed, [858, 863], `shown ${passed.shown}`);
    const back = await h.run({
      level: 16,
      mark: `${B}#232`,
      at: sludge,
      log: [],
      undone: [863],
      waits: [863],
    });
    assert.equal(back.shown, "tauracle:red:863");
    assert.equal(
      back.reason,
      "Pick up The Escape (passed while another quest came first; on your way)",
    );
  });

  test("turning off quest stops on the way leaves the open-work stops, not the passed red quests", async () => {
    const off = { routeTurnIns: false };
    const red = await h.run({
      level: 34,
      mark: grind.fixture.mark,
      at: FATE_GIVER,
      log: [],
      red: [1102],
      settings: off,
    });
    assert.equal(red.shown, "tauracle:red:1102");
    const work = {
      level: 28,
      mark: `${G}#101`,
      at: ashenvale.fixture.position,
      log: ashenvale.log.filter((q) => !q.complete),
      worthAll: true,
    };
    assert.equal((await h.run(work)).shown, "tauracle:work:6442");
    assert.notEqual((await h.run({ ...work, settings: off })).shown, "tauracle:work:6442");
  });

  test("an accept no level in reach frees is passed; one held for a while stays", async () => {
    const guard = await h.element("accept", 556, 30);
    assert.equal(
      guard.why,
      "threat",
      "quest 556 at 30: its arrow leads beside a level 55 Kirin Tor Guard",
    );
    assert.equal(guard.back, true, "no level in reach frees it");
    const prison = await h.assess(544, 30);
    assert.equal(
      prison.held,
      true,
      `Prison Break In (544) at 30: Ricter stands in the internment camp among its Dalaran guards: ${prison.text}`,
    );
    const reaver = await h.element("accept", 1104, 30);
    assert.equal(
      reaver.status,
      "open",
      "Salt Flat Venom (1104) is no longer held past gray: Vile Sting, its pull's worst add, is a rare elite (store classification 2), one creature over its points",
    );
    assert.ok(!(await h.assess(1104, 30)).adds.some((a) => a.name === "Vile Sting"));
    const thistlefur = await h.element("accept", 216, 22);
    assert.equal(
      thistlefur.status,
      "open",
      "Between a Rock and a Thistlefur (216) at 22 stays on the route",
    );
    assert.ok(
      thistlefur.back > 22 && !thistlefur.gray,
      `Between a Rock and a Thistlefur (216) is held until ${thistlefur.back}, before it turns gray (Turok turned it in at 28)`,
    );
  });

  test("a threat hold counts no summoned ward, scores a scaled minion at its neighbors' level and no invasion elite", async () => {
    const arnak = await h.assess(5147, 28);
    assert.ok(!arnak.adds.some((a) => /Healing Ward/.test(a.name)), arnak.text);
    assert.ok(
      !arnak.adds.some((a) => a.name === "Arnak Grimtotem"),
      `one Arnak to kill (the store's Wowhead tooltip: Arnak's Hoof, no amount) is not his own add: ${arnak.text}`,
    );
    const hammer = await h.assess(676, 30);
    assert.ok(
      hammer.adds.every((a) => a.level <= 35),
      hammer.text,
    );
    const bump = await h.assess(1175, 30);
    assert.equal(bump.held, true, bump.text);
    assert.ok(!bump.adds.some((a) => /Qiraji|Anubisath/.test(a.name)), bump.text);
  });
  test("an event quest is never held by a static pull: Protect Kanati Greycloud (4966), which Turok finished at 28", async () => {
    const kanati = await h.assess(4966, 28);
    assert.equal(kanati.held ?? false, false, kanati.text);
    const accept = await h.element("accept", 4966, 28);
    assert.equal(accept.back ?? null, null);
  });
  const grindCampLua = [
    "local ns, api = __addon_ns, __addon_ns.ClientApi",
    'local camp = ns.RouteFill.GrindCamp({ source = ns.Mobs, size = api.MapSize, uiMapId = 1424, x = 0.3, y = 0.7, level = 30, faction = "Horde",',
    "  toGo = 40000, risky = function() return false end })",
    "local rares = {}",
    'for i, r in ipairs(camp and camp.rares or {}) do rares[i] = r.name .. " " .. r.level .. " " .. r.rank end',
    'return camp and (camp.name .. ": " .. table.concat(rares, ", ")) or "no camp"',
  ].join("\n");
  test("the Hillsbrad grind camp of Torn Fin Coastrunners at 30 names Scargil, the level 30 rare listed beside it", () => {
    const named = h.lua.doStringSync(grindCampLua);
    assert.equal(named, "Torn Fin Coastrunner: Scargil 30 rare");
  });
});
