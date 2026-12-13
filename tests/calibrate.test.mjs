import { test } from 'node:test';
import assert from 'node:assert/strict';
import { flights, kills, moves, routeModel } from '../tools/calibrate.mjs';

test('a kill line is measured against Fill.MobXp without its rested bonus, and chained kills give seconds an even mob', async () => {
  const { mobXp, killSamples } = await routeModel();
  const even = mobXp(20, 20);
  const entries = [
    { time: 100, kind: 'kill-xp', subject: 'Gnoll', data: { xp: even * 2, rested: even, level: 20 } },
    { time: 130, kind: 'kill-xp', subject: 'Gnoll', data: { xp: even, rested: 0, level: 20 } },
    { time: 1000, kind: 'kill-xp', subject: 'Unknown', data: { xp: 50, rested: 0, level: 20 } },
  ];
  const k = kills(entries, { mobXp, killSamples, mobLevels: (name) => (name === 'Gnoll' ? [20] : null) });
  assert.equal(even, 5 * 20 + 45);
  assert.deepEqual(k, { n: 3, xpRatio: { n: 2, median: 1 }, chainedSeconds: { n: 1, median: 30 }, groupSeconds: { n: 0, median: null } });
});

test('a flight is measured against its expected time, and moves during a logged flight are left out', () => {
  const entries = [
    { time: 0, kind: 'route-step', data: { at: '1:0.100,0.100' } },
    { time: 100, kind: 'route-step', data: { at: '1:0.800,0.100' } },
    { time: 350, kind: 'flight', subject: 'B', data: { from: 'A', expected: 100, took: 98 } },
    { time: 300, kind: 'route-step', data: { at: '1:0.100,0.100' } },
  ];
  assert.deepEqual(flights(entries), { n: 1, meanError: 2, rows: [{ from: 'A', to: 'B', expected: 100, took: 98 }] });
  const frames = { toWorld: (_, x, y) => ({ x: x * 1000, y: y * 1000, inst: 0 }) };
  assert.deepEqual(moves(entries, frames), [{ yards: 700, seconds: 100, speed: 7 }]);
});
