import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, mkdirSync, writeFileSync, existsSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { checkLinks, createLinks } from '../tools/link.mjs';

function sandbox() {
  const base = mkdtempSync(join(tmpdir(), 'tauracle-link-'));
  const addonRoot = join(base, 'addon');
  for (const name of ['Tauracle', 'Tauracle_QuestieDB']) {
    mkdirSync(join(addonRoot, name), { recursive: true });
    writeFileSync(join(addonRoot, name, `${name}.toc`), '## Interface: 16001\n');
  }
  const wowRoot = join(base, 'wow');
  mkdirSync(join(wowRoot, 'Interface', 'AddOns'), { recursive: true });
  return { base, addonRoot, wowRoot };
}

test('createLinks links every addon folder into the game AddOns folder, and checkLinks passes', (t) => {
  const { base, addonRoot, wowRoot } = sandbox();
  t.after(() => rmSync(base, { recursive: true, force: true }));
  assert.deepEqual(checkLinks(addonRoot, wowRoot).map((r) => r.status), ['missing', 'missing']);
  createLinks(addonRoot, wowRoot);
  assert.deepEqual(checkLinks(addonRoot, wowRoot).map((r) => `${r.name}:${r.status}`), ['Tauracle:ok', 'Tauracle_QuestieDB:ok']);
  assert.ok(existsSync(join(wowRoot, 'Interface', 'AddOns', 'Tauracle', 'Tauracle.toc')));
});

test('createLinks links the per-faction route data addons tools/route.mjs writes, beside the others', (t) => {
  const { base, addonRoot, wowRoot } = sandbox();
  t.after(() => rmSync(base, { recursive: true, force: true }));
  for (const name of ['Tauracle_RouteHorde', 'Tauracle_RouteAlliance']) {
    mkdirSync(join(addonRoot, name));
    writeFileSync(join(addonRoot, name, `${name}.toc`), '## LoadOnDemand: 1\n');
  }
  createLinks(addonRoot, wowRoot);
  assert.deepEqual(checkLinks(addonRoot, wowRoot).map((r) => `${r.name}:${r.status}`),
    ['Tauracle:ok', 'Tauracle_QuestieDB:ok', 'Tauracle_RouteAlliance:ok', 'Tauracle_RouteHorde:ok']);
});

test('createLinks refuses to replace a real folder already in the game AddOns folder', (t) => {
  const { base, addonRoot, wowRoot } = sandbox();
  t.after(() => rmSync(base, { recursive: true, force: true }));
  mkdirSync(join(wowRoot, 'Interface', 'AddOns', 'Tauracle'));
  assert.throws(() => createLinks(addonRoot, wowRoot), /not a link to this repository/);
  assert.equal(checkLinks(addonRoot, wowRoot)[0].status, 'foreign');
});
