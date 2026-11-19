// Machine-local settings (tauracle.config.json, git-ignored) and the game-running guard.
import { execFileSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

export const repoRoot = join(import.meta.dirname, '..');
export const addonRoot = join(repoRoot, 'addon');
const configPath = join(repoRoot, 'tauracle.config.json');

/** Reads tauracle.config.json; `wowRoot` is the game flavor folder (the one holding Interface/ and WTF/). */
export function loadConfig() {
  if (!existsSync(configPath)) {
    throw new Error(`missing ${configPath}: copy tauracle.config.example.json and set wowRoot`);
  }
  const config = JSON.parse(readFileSync(configPath, 'utf8'));
  if (typeof config.wowRoot !== 'string' || !existsSync(join(config.wowRoot, 'Interface', 'AddOns'))) {
    throw new Error(`wowRoot in ${configPath} must be the game folder that holds Interface/AddOns`);
  }
  return config;
}

/** True while Wow.exe runs; game files written then are overwritten on logout. */
export function isGameRunning() {
  if (process.platform !== 'win32') return false;
  const out = execFileSync('tasklist', ['/FI', 'IMAGENAME eq Wow.exe', '/NH'], { encoding: 'utf8' });
  return /^Wow\.exe\s/im.test(out);
}

/** Throws when the game is running, for tools that write game settings files. */
export function refuseWhileGameRuns(action) {
  if (isGameRunning()) throw new Error(`close the game before you ${action}: it rewrites these files on logout`);
}
