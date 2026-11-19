// Parity ledgers (AC24): per source addon, every feature of its deep dive with its value and whether Tauracle has it.
// Usage: node tools/parity.mjs --check <addon> | --report   [--dir <ledger folder>, default data/parity]
// --check exits 1 while a high or medium row is `todo` (a ledger with "gate": false is a backlog and always passes);
// tools/sources.mjs --disable refuses an addon whose check fails. --report prints counts per addon, then each high or
// medium `todo` row no phase delivers (`unphased`), which are the waiver questions for the player.
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { repoRoot } from './config.mjs';

export const PARITY_DIR = join(repoRoot, 'data', 'parity');
const VALUES = ['high', 'medium', 'low'];
const STATUSES = ['todo', 'ported', 'covered', 'waived'];
// Phases that deliver ports (Phase 23 closes the ledgers, Phase 24 is an interview).
const PHASES = [16, 17, 18, 19, 20, 21, 22, 25];

const gating = (row) => row.value !== 'low' && row.status === 'todo';

/** The schema problems of one ledger, as strings; [] when it is well formed. */
export function validateLedger(ledger) {
  const errors = [];
  if (typeof ledger.addon !== 'string' || !ledger.addon) errors.push('addon is missing');
  if (typeof ledger.gate !== 'boolean') errors.push('gate is not true or false');
  if (!Array.isArray(ledger.rows) || ledger.rows.length === 0) return [...errors, 'rows is empty'];
  ledger.rows.forEach((row, i) => {
    const at = `row ${i + 1} (${row.feature ?? '?'})`;
    if (typeof row.feature !== 'string' || !row.feature) errors.push(`${at}: feature is missing`);
    if (!VALUES.includes(row.value)) errors.push(`${at}: value ${row.value} is not ${VALUES.join('|')}`);
    if (!STATUSES.includes(row.status)) errors.push(`${at}: status ${row.status} is not ${STATUSES.join('|')}`);
    if (typeof row.evidence !== 'string' || !row.evidence) errors.push(`${at}: evidence is missing`);
    if (row.phase !== null && !PHASES.includes(row.phase)) {
      errors.push(`${at}: phase ${row.phase} is not null or one of ${PHASES.join(", ")}`);
    }
    if (row.phase !== null && !gating(row)) errors.push(`${at}: only a high or medium todo row names a phase`);
  });
  return errors;
}

/** The ledger of `addon` from `dir`, or null when there is none. Throws on a malformed ledger. */
export function readLedger(addon, dir = PARITY_DIR) {
  const file = join(dir, `${addon}.json`);
  if (!existsSync(file)) return null;
  const ledger = JSON.parse(readFileSync(file, 'utf8'));
  const errors = validateLedger(ledger);
  if (ledger.addon !== addon) errors.unshift(`addon is ${ledger.addon}, file is ${addon}.json`);
  if (errors.length) throw new Error(`${file}: ${errors.join('; ')}`);
  return ledger;
}

/** Every ledger in `dir`, sorted by addon name. */
export function readLedgers(dir = PARITY_DIR) {
  return readdirSync(dir).filter((f) => f.endsWith('.json')).sort().map((f) => readLedger(f.slice(0, -5), dir));
}

/** { ok, gate, todo }: `todo` lists the high and medium rows still to port; ok unless a gating ledger has one. */
export function checkLedger(ledger) {
  const todo = ledger.rows.filter(gating);
  return { ok: !ledger.gate || todo.length === 0, gate: ledger.gate, todo };
}

/** Counts for --report: rows by value and status, `todo` (high and medium still to port), and `unphased` rows. */
export function summarize(ledger) {
  const count = (key, v) => ledger.rows.filter((r) => r[key] === v).length;
  const todo = ledger.rows.filter(gating);
  return {
    addon: ledger.addon,
    gate: ledger.gate,
    rows: ledger.rows.length,
    ...Object.fromEntries(VALUES.map((v) => [v, count('value', v)])),
    ...Object.fromEntries(STATUSES.map((s) => [s === 'todo' ? 'todoAll' : s, count('status', s)])),
    todo: todo.length,
    unphased: todo.filter((r) => r.phase === null),
  };
}

export function formatReport(ledgers) {
  const lines = [];
  const all = ledgers.map(summarize);
  for (const s of all) {
    lines.push(`addon=${s.addon} gate=${s.gate} rows=${s.rows} high=${s.high} medium=${s.medium} low=${s.low} `
      + `todo=${s.todo} low_todo=${s.todoAll - s.todo} ported=${s.ported} covered=${s.covered} waived=${s.waived} unphased=${s.unphased.length}`
      + (s.gate ? '' : ' note=backlog'));
  }
  for (const s of all) for (const r of s.unphased) lines.push(`unphased addon=${s.addon} value=${r.value} feature=${r.feature}`);
  lines.push(`unphased=${all.reduce((n, s) => n + s.unphased.length, 0)}`);
  return lines.join('\n');
}

export function formatCheck(addon, result) {
  const head = `addon=${addon} check=${result.ok ? 'pass' : 'fail'} todo=${result.todo.length}${result.gate ? '' : ' gate=false (backlog, never blocks)'}`;
  if (result.ok) return head;
  return [head, ...result.todo.map((r) => `todo value=${r.value} phase=${r.phase ?? 'none'} feature=${r.feature}`)].join('\n');
}

if (import.meta.main) {
  const args = process.argv.slice(2);
  const option = (name) => {
    const i = args.indexOf(name);
    return i === -1 ? undefined : args[i + 1];
  };
  const dir = option('--dir') ?? PARITY_DIR;
  if (args.includes('--report')) {
    console.log(formatReport(readLedgers(dir)));
  } else if (option('--check')) {
    const addon = option('--check');
    const ledger = readLedger(addon, dir);
    if (!ledger) {
      console.error(`no parity ledger for ${addon} in ${dir}`);
      process.exit(1);
    }
    const result = checkLedger(ledger);
    console.log(formatCheck(addon, result));
    process.exitCode = result.ok ? 0 : 1;
  } else {
    console.error('usage: node tools/parity.mjs --check <addon> | --report [--dir <folder>]');
    process.exit(2);
  }
}
