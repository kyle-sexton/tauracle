import { execFileSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

export const repoRoot = join(import.meta.dirname, '..');
export const addonRoot = join(repoRoot, 'addon');
export const defaultStoreDir = join(repoRoot, 'data', 'forever', 'store');
const configPath = join(repoRoot, 'tauracle.config.json');

/** tauracle.config.json, or {} when it is absent. */
export const localConfig = () =>
  existsSync(configPath) ? JSON.parse(readFileSync(configPath, 'utf8')) : {};

/** Reads tauracle.config.json; `wowRoot` is the game flavor folder (the one holding Interface/ and WTF/). */
export function loadConfig() {
  if (!existsSync(configPath)) {
    throw new Error(`missing ${configPath}: copy tauracle.config.example.json and set wowRoot`);
  }
  const config = JSON.parse(readFileSync(configPath, 'utf8'));
  if (
    typeof config.wowRoot !== 'string' ||
    !existsSync(join(config.wowRoot, 'Interface', 'AddOns'))
  ) {
    throw new Error(`wowRoot in ${configPath} must be the game folder that holds Interface/AddOns`);
  }
  return config;
}

/** The client interface number of the addon's TOC, the newest when it lists several, which every generated addon and
 *  headless load takes. */
export function tocInterface(path = join(addonRoot, 'Tauracle', 'Tauracle.toc')) {
  const m = /^## Interface: (\d+(?:, *\d+)*)\r?$/m.exec(readFileSync(path, 'utf8'));
  if (!m) throw new Error(`no ## Interface line in ${path}`);
  return Math.max(...m[1].split(',').map(Number));
}

/**
 * Checks the tauracle.config.json section `name` against its tool's defaults: each key is a default's name, with the
 * default's type (a number finite and not negative), or one of `extra` (key -> typeof, null allowed). Throws naming the
 * bad key; returns the section, {} when absent.
 */
export function checkKnobs(name, section, defaults, extra = {}) {
  if (section == null) return {};
  if (typeof section !== 'object' || Array.isArray(section))
    throw new Error(`${name} in tauracle.config.json must be an object`);
  const known = [...Object.keys(defaults), ...Object.keys(extra)];
  for (const [key, value] of Object.entries(section)) {
    const at = `${name}.${key} in tauracle.config.json`;
    if (Object.hasOwn(extra, key)) {
      if (value != null && typeof value !== extra[key])
        throw new Error(`${at} must be a ${extra[key]}, not ${JSON.stringify(value)}`);
    } else if (!Object.hasOwn(defaults, key)) {
      throw new Error(`${at} is not a setting (${known.join(', ')})`);
    } else if (
      typeof value !== typeof defaults[key] ||
      (typeof value === 'number' && !(Number.isFinite(value) && value >= 0))
    ) {
      throw new Error(
        `${at} must be a ${typeof defaults[key] === 'number' ? 'number 0 or more' : typeof defaults[key]}, not ${JSON.stringify(value)}`,
      );
    }
  }
  return section;
}

/** True while Wow.exe runs; game files written then are overwritten on logout. */
export function isGameRunning() {
  if (process.platform !== 'win32') return false;
  const out = execFileSync('tasklist', ['/FI', 'IMAGENAME eq Wow.exe', '/NH'], {
    encoding: 'utf8',
  });
  return /^Wow\.exe\s/im.test(out);
}

/** Throws when the game is running, for tools that write game settings files. */
export function refuseWhileGameRuns(action) {
  if (isGameRunning())
    throw new Error(`close the game before you ${action}: it rewrites these files on logout`);
}
