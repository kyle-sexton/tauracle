import assert from "node:assert/strict";
import { test } from "node:test";

import {
  againstRun,
  flights,
  kills,
  moves,
  playedLevels,
  routeModel,
} from "../tools/calibrate.mjs";

test("a kill line is measured against Fill.MobXp without its rested bonus, and chained kills give seconds an even mob", async () => {
  const { mobXp, killSamples } = await routeModel();
  const even = mobXp(20, 20);
  const entries = [
    {
      time: 100,
      kind: "kill-xp",
      subject: "Gnoll",
      data: { xp: even * 2, rested: even, level: 20 },
    },
    { time: 130, kind: "kill-xp", subject: "Gnoll", data: { xp: even, rested: 0, level: 20 } },
    { time: 1000, kind: "kill-xp", subject: "Unknown", data: { xp: 50, rested: 0, level: 20 } },
  ];
  const k = kills(entries, {
    mobXp,
    killSamples,
    mobLevels: (name) => (name === "Gnoll" ? [20] : null),
  });
  assert.equal(even, 5 * 20 + 45);
  assert.deepEqual(k, {
    n: 3,
    xpRatio: { n: 2, median: 1 },
    chainedSeconds: { n: 1, median: 30 },
    groupSeconds: { n: 0, median: null },
  });
});

test("a flight is measured against its expected time, and moves during a logged flight are left out", () => {
  const entries = [
    { time: 0, kind: "route-step", data: { at: "1:0.100,0.100" } },
    { time: 100, kind: "route-step", data: { at: "1:0.800,0.100" } },
    { time: 350, kind: "flight", subject: "B", data: { from: "A", expected: 100, took: 98 } },
    { time: 300, kind: "route-step", data: { at: "1:0.100,0.100" } },
  ];
  assert.deepEqual(flights(entries), {
    n: 1,
    meanError: 2,
    rows: [{ from: "A", to: "B", expected: 100, took: 98 }],
  });
  const frames = { toWorld: (_, x, y) => ({ x: x * 1000, y: y * 1000, inst: 0 }) };
  assert.deepEqual(moves(entries, frames), [{ yards: 700, seconds: 100, speed: 7 }]);
});

test("the played time of each finished level comes from the guide tracking, then the leveling tracker, and is set beside a walk of the same levels", () => {
  const tracking = {
    profiles: {
      a: {
        levels: {
          11: { deaths: 1, groupExperience: 479, timestamp: { started: 1, finished: 3601 } },
          12: { deaths: 2, groupExperience: 0, timestamp: { started: 3601, finished: 7201 } },
          13: { deaths: 0, timestamp: { started: 7201 } },
        },
      },
    },
  };
  const leveling = {
    snap: { level: 15 },
    levels: {
      12: { seconds: 9, deaths: 9, quest: 8800, kill: 0, other: 0 },
      13: { seconds: 1800, deaths: 1, quest: 10000, kill: 1300, other: 100 },
      14: { seconds: 60, deaths: 0, quest: 100, kill: 0, other: 0 },
      15: { seconds: 99, deaths: 1, quest: 14400, kill: 0, other: 0 },
    },
  };
  const played = playedLevels(tracking, leveling);
  assert.deepEqual(
    played,
    [
      { from: 1, to: 11, seconds: 3600, deaths: 1, grouped: 479 },
      { from: 12, to: 12, seconds: 3600, deaths: 2, grouped: 0 },
      { from: 13, to: 13, seconds: 1800, deaths: 1, grouped: null },
    ],
    "a level still under way (the second 13, 14 with part of its experience, 15) is left out",
  );
  const a = againstRun(played, {
    levels: {
      10: { seconds: 900, overSolo: 2, deaths: 0.5 },
      11: { seconds: 900 },
      12: { seconds: 900, overSolo: 1, deaths: 1 },
      14: { seconds: 5000 },
    },
  });
  assert.deepEqual(
    [a.hours, a.modelHours, a.ratio, a.deaths, a.overSolo, a.expected, a.rows.length],
    [2, 0.75, 2 / 0.75, 3, 3, 1.5, 2],
  );
});
