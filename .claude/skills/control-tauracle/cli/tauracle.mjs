#!/usr/bin/env node
// Driver CLI for control-tauracle: the read side (ready, journal, ask, config) and the floor gate (allow) that every
// in-game write step runs before the computer-use action. It cannot drive the game. Zero dependencies; loads no code
// from outside this file and writes nothing.
import { execFileSync, spawnSync } from 'node:child_process';
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { parseArgs } from 'node:util';

const SKILL = resolve(import.meta.dirname, '..');
const REPO = resolve(SKILL, '..', '..', '..');
const REL = '.claude/skills/control-tauracle/config/defaults.json';
const CHANNELS = ['say', 'whisper', 'party', 'guild', 'mail', 'invite', 'trade'];
const SAFE = {
  recipients: Object.fromEntries(CHANNELS.map((c) => [c, []])),
  signInAttempts: {},
  spendGold: false,
  trade: false,
  send: false,
};
const LEVELS = { never: 0, attended: 1, unattended: 2 };

const HELP = {
  '': `Usage: tauracle.mjs <command> [flags]

Commands:
  ready     exit 0 only when Wow.exe runs, every addon link is ok and the character's save file exists
  journal   the character's Journal (node tools/journal.mjs), saved on /reload
  ask       the character's latest gear and bag snapshot (node tools/ask.mjs)
  config    each setting with its layer; changes nothing
  allow     the floor gate for one in-game write step; exit 0 allowed, 4 refused

Global flags: --json, --environment <name>, --character <name>, --kind write|send, --help
Exit codes: 0 ok, 1 check failed, 2 usage error, 4 refused by a safety floor.
<command> --help gives that command's flags.`,
  ready: `ready [--json]: checks Wow.exe is running (tasklist), node tools/link.mjs --check exits 0, and the character's
Tauracle.lua save exists. Port, credentials, build and in-world are not exposed. Exit 0 all pass, 1 any fails.`,
  journal: `journal [--kind <journal kind>] [--last] [--boot] [--json]: runs node tools/journal.mjs --character
<character>. Here --kind is a Journal kind (auto, flight, load, error, ...). Exit: the reader's (1 when no entry matches).`,
  ask: "ask [--json]: runs node tools/ask.mjs --character <character>. Exit: the reader's.",
  config:
    'config [--json]: prints each value and its layer (defaults, local, env, flag). Exit 4 on a loosening.',
  allow: `allow --step <id> [--attended] [--yes] [--spend] [--trade] [--send --to <channel>:<name>] [--dry-run] [--json]
Grants one write step only when the committed config at HEAD lists --step in the environment's writes, at a level the
flags meet: production needs --attended and --yes. --spend, --trade, --send need the committed safety switch; --to
needs the name on the committed allowlist. Writes nothing; --dry-run prints the decision the same way.
Exit 0 allowed, 4 refused, 2 usage error.`,
};

class Refused extends Error {}
const refuse = (floor, layer, value) => {
  throw new Refused(`refused by the ${floor} floor: ${layer} ${value}`);
};

function readJson(path) {
  return existsSync(path) ? JSON.parse(readFileSync(path, 'utf8')) : null;
}

/** The config at HEAD, or null while it is not tracked (every floor then stays at its safe value). */
function committed() {
  try {
    return JSON.parse(
      execFileSync('git', ['-C', REPO, 'show', `HEAD:${REL}`], {
        encoding: 'utf8',
        stdio: ['ignore', 'pipe', 'ignore'],
      }),
    );
  } catch {
    return null;
  }
}

function envJson(name) {
  const v = process.env[name];
  if (v === undefined) return undefined;
  try {
    return JSON.parse(v);
  } catch {
    throw new Error(`${name} is not JSON`);
  }
}

/** Refuses a layer that sets a committed-only field or loosens a floor. */
function checkLayer(layer, values, floors) {
  if (!values) return;
  for (const field of ['environments', 'pins'])
    if (field in values) refuse('committed-only', layer, field);
  const s = values.safety;
  if (!s) return;
  for (const [channel, names] of Object.entries(s.recipients ?? {})) {
    for (const n of names)
      if (!(floors.recipients[channel] ?? []).includes(n))
        refuse('Recipients', layer, `safety.recipients.${channel}=${n}`);
  }
  for (const [account, n] of Object.entries(s.signInAttempts ?? {})) {
    if (n > (floors.signInAttempts[account] ?? 1))
      refuse('Sign-in', layer, `safety.signInAttempts.${account}=${n}`);
  }
  for (const key of ['spendGold', 'trade', 'send'])
    if (s[key] === true && floors[key] !== true)
      refuse('Write grants', layer, `safety.${key}=true`);
}

function load(flags) {
  const head = committed();
  const floors = {
    ...SAFE,
    ...(head?.safety ?? {}),
    recipients: { ...SAFE.recipients, ...(head?.safety?.recipients ?? {}) },
  };
  const defaults = readJson(join(SKILL, 'config', 'defaults.json')) ?? {};
  const local = readJson(join(SKILL, 'config', 'local.json'));
  const env = {
    safety: envJson('TAURACLE_SAFETY'),
    environments: envJson('TAURACLE_ENVIRONMENTS'),
    pins: envJson('TAURACLE_PINS'),
  };
  for (const k of Object.keys(env)) if (env[k] === undefined) delete env[k];
  checkLayer('config/local.json', local, floors);
  checkLayer('environment variable', env, floors);
  for (const key of ['spend', 'trade', 'send']) {
    const field = key === 'spend' ? 'spendGold' : key;
    if (flags[key] && floors[field] !== true) refuse('Write grants', 'flag', `--${key}`);
  }
  if (flags.to) {
    const [channel, name] = flags.to.split(':');
    if (!name || !(floors.recipients[channel] ?? []).includes(name))
      refuse('Recipients', 'flag', `--to ${flags.to}`);
  }
  const pick = (field) => {
    if (flags[field] !== undefined) return { value: flags[field], layer: 'flag' };
    const e = process.env[`TAURACLE_${field.toUpperCase()}`];
    if (e !== undefined) return { value: e, layer: 'env' };
    if (local?.[field] !== undefined) return { value: local[field], layer: 'local' };
    return { value: defaults[field], layer: 'defaults' };
  };
  return { head, floors, character: pick('character'), environment: pick('environment'), defaults };
}

function wowRoot() {
  const cfg = readJson(join(REPO, 'tauracle.config.json'));
  if (!cfg?.wowRoot)
    throw new Error('missing wowRoot in tauracle.config.json: copy tauracle.config.example.json');
  return cfg.wowRoot;
}

function saveExists(root, character) {
  const accounts = join(root, 'WTF', 'Account');
  const dirs = (d) => {
    try {
      return readdirSync(d, { withFileTypes: true })
        .filter((x) => x.isDirectory())
        .map((x) => x.name);
    } catch {
      return [];
    }
  };
  for (const a of dirs(accounts))
    for (const r of dirs(join(accounts, a)))
      for (const c of dirs(join(accounts, a, r))) {
        if (
          c.split('-')[0].toLowerCase() === character.toLowerCase() &&
          existsSync(join(accounts, a, r, c, 'SavedVariables', 'Tauracle.lua'))
        )
          return true;
      }
  return false;
}

function ready(cfg) {
  const checks = [];
  const out =
    process.platform === 'win32'
      ? execFileSync('tasklist', ['/FI', 'IMAGENAME eq Wow.exe', '/NH'], { encoding: 'utf8' })
      : '';
  const pids = [...out.matchAll(/^Wow\.exe\s+(\d+)/gim)].map((m) => Number(m[1]));
  checks.push({
    check: 'Wow.exe running',
    ok: pids.length > 0,
    detail: pids.length ? `pids ${pids.join(',')}` : 'not running',
  });
  const link = spawnSync(process.execPath, [join(REPO, 'tools', 'link.mjs'), '--check'], {
    cwd: REPO,
    encoding: 'utf8',
  });
  checks.push({
    check: 'addon links',
    ok: link.status === 0,
    detail: link.status === 0 ? 'all ok' : (link.stdout + link.stderr).trim(),
  });
  const save = saveExists(wowRoot(), cfg.character.value);
  checks.push({
    check: `${cfg.character.value} save file`,
    ok: save,
    detail: save ? 'found' : 'missing: log in with Tauracle enabled, then /reload',
  });
  for (const c of ['port', 'credentials', 'build', 'in-world'])
    checks.push({ check: c, ok: true, detail: 'not exposed' });
  return checks;
}

function reader(tool, cfg, extra) {
  const r = spawnSync(
    process.execPath,
    [join(REPO, 'tools', tool), '--character', cfg.character.value, ...extra],
    { cwd: REPO, encoding: 'utf8' },
  );
  return { exit: r.status ?? 1, stdout: r.stdout, stderr: r.stderr };
}

function envEntry(head, name) {
  const all = head?.environments ?? {};
  let entry = all[name];
  if (!entry) return null;
  const seen = new Set([name]);
  let merged = { ...entry };
  while (entry.extends) {
    if (seen.has(entry.extends) || !all[entry.extends])
      throw new Error(`environment ${name}: bad extends ${entry.extends}`);
    seen.add(entry.extends);
    const base = all[entry.extends];
    merged = {
      ...base,
      ...merged,
      production: base.production === true || merged.production === true,
    };
    entry = base;
  }
  return merged;
}

function allow(cfg, flags) {
  if (!flags.step) throw new Error('allow needs --step <id>; see allow --help');
  if (!cfg.head)
    refuse('Write grants', 'committed', `${REL} is not tracked at HEAD, so no write has a grant`);
  const entry = envEntry(cfg.head, cfg.environment.value);
  if (!entry) throw new Error(`unknown environment ${cfg.environment.value} at HEAD`);
  const grant = entry.writes?.[flags.step];
  if (grant === undefined)
    refuse(
      'Write grants',
      'committed',
      `--step ${flags.step} has no grant in ${cfg.environment.value}`,
    );
  if (!(grant in LEVELS) || grant === 'never')
    refuse('Write grants', 'committed', `--step ${flags.step}=${grant}`);
  if (flags.yes && !flags.attended) refuse('Production', 'flag', '--yes without --attended');
  if (!flags.attended && grant !== 'unattended')
    refuse('Unattended writes', 'flag', 'no --attended');
  if (entry.production === true && !(flags.attended && flags.yes))
    refuse('Production', 'flag', 'production write without --attended --yes');
  if (flags.kind === 'send' && !flags.to) refuse('Recipients', 'flag', '--kind send without --to');
  return {
    step: flags.step,
    grant,
    production: entry.production === true,
    dryRun: !!flags['dry-run'],
  };
}

function main() {
  const [command = '', ...rest] = process.argv.slice(2);
  if (command === '--help' || command === '-h' || command === '') return print(HELP[''], 0);
  if (!(command in HELP)) return print(`unknown command ${command}\n\n${HELP['']}`, 2, true);
  let flags;
  try {
    ({ values: flags } = parseArgs({
      args: rest,
      strict: true,
      options: {
        json: { type: 'boolean' },
        help: { type: 'boolean' },
        environment: { type: 'string' },
        character: { type: 'string' },
        kind: { type: 'string' },
        step: { type: 'string' },
        attended: { type: 'boolean' },
        yes: { type: 'boolean' },
        spend: { type: 'boolean' },
        trade: { type: 'boolean' },
        send: { type: 'boolean' },
        to: { type: 'string' },
        'dry-run': { type: 'boolean' },
        last: { type: 'boolean' },
        boot: { type: 'boolean' },
      },
    }));
  } catch (e) {
    return print(`${e.message}\n\n${HELP[command]}`, 2, true);
  }
  if (flags.help) return print(HELP[command], 0);
  // journal's --kind is a Journal kind; on every other command it is write or send, which only tightens.
  if (command === 'journal') [flags.journalKind, flags.kind] = [flags.kind, undefined];
  if (flags.kind && !['write', 'send'].includes(flags.kind))
    return print('--kind takes write or send', 2, true);
  let cfg;
  try {
    cfg = load(flags);
    const environment = cfg.environment.value;
    if (command === 'config') {
      const rows = {
        character: cfg.character,
        environment: cfg.environment,
        committedAtHead: { value: cfg.head !== null, layer: 'git' },
        safety: { value: cfg.floors, layer: cfg.head ? 'committed' : 'built-in safe values' },
      };
      return flags.json
        ? print(JSON.stringify({ environment, config: rows }), 0)
        : print(
            Object.entries(rows)
              .map(([k, v]) => `${k} = ${JSON.stringify(v.value)} (${v.layer})`)
              .join('\n'),
            0,
          );
    }
    if (command === 'ready') {
      const checks = ready(cfg);
      const ok = checks.every((c) => c.ok);
      return flags.json
        ? print(JSON.stringify({ environment, ok, checks }), ok ? 0 : 1)
        : print(
            checks
              .map(
                (c) =>
                  `${c.detail === 'not exposed' ? '--' : c.ok ? 'ok' : 'FAIL'} ${c.check}: ${c.detail}`,
              )
              .join('\n'),
            ok ? 0 : 1,
          );
    }
    if (command === 'journal' || command === 'ask') {
      const extra =
        command === 'ask'
          ? []
          : [
              ...(flags.journalKind ? ['--kind', flags.journalKind] : []),
              ...(flags.boot ? ['--boot'] : []),
              ...(flags.last ? ['--last'] : []),
            ];
      const r = reader(command === 'ask' ? 'ask.mjs' : 'journal.mjs', cfg, extra);
      if (flags.json)
        return print(
          JSON.stringify({
            environment,
            exit: r.exit,
            lines: r.stdout.split('\n').filter(Boolean),
            stderr: r.stderr.trim(),
          }),
          r.exit,
        );
      process.stdout.write(r.stdout);
      process.stderr.write(r.stderr);
      process.exitCode = r.exit;
      return;
    }
    const d = allow(cfg, flags);
    const text = `${d.dryRun ? 'dry run: would allow' : 'allowed'} --step ${d.step} (${d.grant}${d.production ? ', production' : ''}) in ${environment}`;
    return flags.json
      ? print(JSON.stringify({ environment, allowed: true, ...d }), 0)
      : print(text, 0);
  } catch (e) {
    if (e instanceof Refused) {
      return flags.json
        ? print(
            JSON.stringify({ environment: cfg?.environment.value ?? null, refused: e.message }),
            4,
          )
        : print(e.message, 4, true);
    }
    return print(`${e.message}`, 2, true);
  }
}

function print(text, code, err = false) {
  (err ? process.stderr : process.stdout).write(`${text}\n`);
  process.exitCode = code;
}

main();
