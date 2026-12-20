import { copyFileSync, existsSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { loadConfig, refuseWhileGameRuns, repoRoot } from './config.mjs';
import { PARITY_DIR, checkLedger, readLedger } from './parity.mjs';

const BACKUP = 'AddOns.txt.tauracle-backup-';

/** Every character folder under WTF/Account/<account>/<realm>/<character> that has an AddOns.txt. */
function characterDirs(wtfRoot) {
  const out = [];
  const list = (dir) =>
    readdirSync(dir, { withFileTypes: true })
      .filter((d) => d.isDirectory())
      .map((d) => join(dir, d.name));
  for (const account of list(join(wtfRoot, 'Account'))) {
    for (const realm of list(account)) {
      for (const character of list(realm))
        if (existsSync(join(character, 'AddOns.txt'))) out.push(character);
    }
  }
  return out;
}

function state(text, name) {
  const enabled = `${name}: enabled`;
  const disabled = `${name}: disabled`;
  for (const raw of text.split('\n')) {
    const line = raw.endsWith('\r') ? raw.slice(0, -1) : raw;
    if (line === enabled) return 'enabled';
    if (line === disabled) return 'disabled';
  }
  return undefined;
}

function disableEnabledLine(text, name) {
  const target = `${name}: enabled`;
  let done = false;
  return text
    .split('\n')
    .map((raw) => {
      if (done) return raw;
      const cr = raw.endsWith('\r') ? '\r' : '';
      const line = cr ? raw.slice(0, -1) : raw;
      if (line === target) {
        done = true;
        return `${name}: disabled${cr}`;
      }
      return raw;
    })
    .join('\n');
}
const label = (dir) => dir.split(/[\\/]/).pop();

/** [{ character, enabled }]: the replaced addons each character still loads (no line counts as enabled). */
export function checkSources(wtfRoot, replaced) {
  return characterDirs(wtfRoot).map((dir) => {
    const text = readFileSync(join(dir, 'AddOns.txt'), 'utf8');
    return {
      character: label(dir),
      enabled: replaced.filter((name) => state(text, name) !== 'disabled').sort(),
    };
  });
}

/** Writes `name: disabled` for each replaced addon, after a first-time backup stamped `stamp`. */
export function disableSources(wtfRoot, replaced, stamp) {
  for (const dir of characterDirs(wtfRoot)) {
    const file = join(dir, 'AddOns.txt');
    if (!readdirSync(dir).some((f) => f.startsWith(BACKUP)))
      copyFileSync(file, join(dir, BACKUP + stamp));
    let text = readFileSync(file, 'utf8');
    const eol = text.includes('\r\n') ? '\r\n' : '\n';
    for (const name of replaced) {
      if (state(text, name)) text = disableEnabledLine(text, name);
      else text = `${text}${text.endsWith('\n') ? '' : eol}${name}: disabled${eol}`;
    }
    writeFileSync(file, text);
  }
}

/** Copies each character's oldest backup back over its AddOns.txt. */
export function restoreSources(wtfRoot) {
  for (const dir of characterDirs(wtfRoot)) {
    const oldest = readdirSync(dir)
      .filter((f) => f.startsWith(BACKUP))
      .sort()[0];
    if (oldest) copyFileSync(join(dir, oldest), join(dir, 'AddOns.txt'));
  }
}

/** Why `addon` may not be turned off yet, or null: it must be a replaced addon whose parity ledger passes. */
export function disableRefusal(addon, replaced, parityDir = PARITY_DIR) {
  if (!addon)
    return '--disable needs --addon <name>: addons are turned off one at a time, each after its parity check';
  if (!replaced.includes(addon))
    return `${addon} is not in data/sources.json replaced (${replaced.join(', ')})`;
  const ledger = readLedger(addon, parityDir);
  if (!ledger)
    return `${addon} has no parity ledger in ${parityDir}; node tools/parity.mjs --check ${addon} must pass first`;
  const result = checkLedger(ledger);
  if (!result.ok)
    return `node tools/parity.mjs --check ${addon} fails: ${result.todo.length} high or medium rows are still todo`;
  return null;
}

if (import.meta.main) {
  const args = process.argv.slice(2);
  const option = (name) => {
    const i = args.indexOf(name);
    return i === -1 ? undefined : args[i + 1];
  };
  const wtf = option('--wtf') ?? join(loadConfig().wowRoot, 'WTF');
  const { replaced } = JSON.parse(readFileSync(join(repoRoot, 'data', 'sources.json'), 'utf8'));
  const action = args[0];
  if (action === '--disable') {
    const addon = option('--addon');
    const refusal = disableRefusal(addon, replaced, option('--parity') ?? PARITY_DIR);
    if (refusal) {
      console.error(`refused: ${refusal}`);
      process.exit(1);
    }
    refuseWhileGameRuns(`turn ${addon} off`);
    disableSources(wtf, [addon], new Date().toISOString().replace(/[:.]/g, '-'));
  } else if (action === '--restore') {
    refuseWhileGameRuns('restore AddOns.txt');
    restoreSources(wtf);
  } else if (action !== '--check') {
    throw new Error(
      'usage: node tools/sources.mjs --check | --disable --addon <name> | --restore [--wtf <folder>] [--parity <folder>]',
    );
  }
  const rows = checkSources(wtf, replaced);
  for (const r of rows)
    console.log(
      `character=${r.character} duplicates=${r.enabled.length}${r.enabled.length ? ` enabled=${r.enabled.join(',')}` : ''}`,
    );
  console.log(`duplicates=${rows.reduce((n, r) => n + r.enabled.length, 0)}`);
}
