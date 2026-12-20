import {
  existsSync,
  lstatSync,
  readdirSync,
  readlinkSync,
  statSync,
  symlinkSync,
  unlinkSync,
} from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { addonRoot as defaultAddonRoot, loadConfig } from './config.mjs';

function linksTo(dest, source) {
  if (!isLink(dest)) return false;
  const actual = resolve(dirname(dest), readlinkSync(dest));
  const expected = resolve(source);
  return process.platform === 'win32'
    ? actual.toLowerCase() === expected.toLowerCase()
    : actual === expected;
}

/** Folders the tools read at build time that the game must not load (#31 D74). */
export const BUILD_INPUTS = new Set(['Tauracle_QuestieDB']);

function addonNames(addonRoot) {
  return readdirSync(addonRoot)
    .filter((d) => !BUILD_INPUTS.has(d))
    .filter((d) => statSync(join(addonRoot, d)).isDirectory())
    .filter((d) => readdirSync(join(addonRoot, d)).some((f) => f.toLowerCase().endsWith('.toc')))
    .sort();
}

/** One row per addon folder: ok (links here), missing, or foreign (something else holds the name). */
export function checkLinks(addonRoot, wowRoot) {
  return addonNames(addonRoot).map((name) => {
    const source = join(addonRoot, name);
    const dest = join(wowRoot, 'Interface', 'AddOns', name);
    if (!existsSync(dest) && !isLink(dest)) return { name, dest, status: 'missing' };
    const ok = linksTo(dest, source);
    return { name, dest, status: ok ? 'ok' : 'foreign' };
  });
}

function isLink(p) {
  try {
    return lstatSync(p).isSymbolicLink();
  } catch {
    return false;
  }
}

/** Creates the missing junctions; refuses when a folder of that name is not one of ours. */
export function createLinks(addonRoot, wowRoot) {
  const rows = checkLinks(addonRoot, wowRoot);
  const foreign = rows.filter((r) => r.status === 'foreign');
  if (foreign.length) {
    throw new Error(
      `${foreign.map((r) => r.dest).join(', ')} is not a link to this repository; move it aside first`,
    );
  }
  for (const r of rows.filter((r) => r.status === 'missing'))
    symlinkSync(join(addonRoot, r.name), r.dest, 'junction');
  for (const name of BUILD_INPUTS) {
    const dest = join(wowRoot, 'Interface', 'AddOns', name);
    if (linksTo(dest, join(addonRoot, name))) unlinkSync(dest);
  }
  return checkLinks(addonRoot, wowRoot);
}

if (import.meta.main) {
  const { wowRoot } = loadConfig();
  const rows = process.argv.includes('--check')
    ? checkLinks(defaultAddonRoot, wowRoot)
    : createLinks(defaultAddonRoot, wowRoot);
  for (const r of rows) console.log(`${r.name} ${r.status} ${r.dest}`);
  process.exitCode = rows.every((r) => r.status === 'ok') ? 0 : 1;
}
