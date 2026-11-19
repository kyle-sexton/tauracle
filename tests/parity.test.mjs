import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { join } from 'node:path';
import { PARITY_DIR, checkLedger, formatCompare, formatReport, readLedger, readLedgers, summarize, validateLedger } from '../tools/parity.mjs';

const fixtures = join(import.meta.dirname, 'fixtures', 'parity');
const tool = join(import.meta.dirname, '..', 'tools', 'parity.mjs');
const run = (...args) => spawnSync(process.execPath, [tool, ...args], { encoding: 'utf8' });

test('a ledger passes only when no high or medium row is todo; low rows never block', () => {
  assert.equal(checkLedger(readLedger('Done', fixtures)).ok, true);
  const open = checkLedger(readLedger('Open', fixtures));
  assert.equal(open.ok, false);
  assert.deepEqual(open.todo.map((r) => r.feature), ['Verdict', 'Overlay']);
});

test('a backlog ledger (gate false) never blocks, whatever it holds', () => {
  const result = checkLedger(readLedger('Backlog', fixtures));
  assert.deepEqual({ ok: result.ok, gate: result.gate, todo: result.todo.length }, { ok: true, gate: false, todo: 1 });
});

test('--check exits 1 and lists the open rows while a high or medium row is todo, 0 once none is', () => {
  const open = run('--check', 'Open', '--dir', fixtures);
  assert.equal(open.status, 1);
  assert.match(open.stdout, /^addon=Open check=fail todo=2$/m);
  assert.match(open.stdout, /^todo value=high phase=16 feature=Verdict$/m);
  assert.match(open.stdout, /^todo value=medium phase=none feature=Overlay$/m);
  const done = run('--check', 'Done', '--dir', fixtures);
  assert.equal(done.status, 0);
  assert.match(done.stdout, /^addon=Done check=pass todo=0$/m);
  assert.equal(run('--check', 'Backlog', '--dir', fixtures).status, 0);
});

test('--check refuses an addon with no ledger', () => {
  const r = run('--check', 'Nobody', '--dir', fixtures);
  assert.equal(r.status, 1);
  assert.match(r.stderr, /no parity ledger for Nobody/);
});

test('--report prints counts per addon and every unphased high or medium todo row', () => {
  const r = run('--report', '--dir', fixtures);
  assert.equal(r.status, 0);
  assert.deepEqual(r.stdout.trim().split('\n'), [
    'addon=Backlog gate=false rows=1 high=1 medium=0 low=0 todo=1 low_todo=0 ported=0 covered=0 waived=0 unphased=1 note=backlog',
    'addon=Done gate=true rows=4 high=1 medium=2 low=1 todo=0 low_todo=1 ported=1 covered=1 waived=1 unphased=0',
    'addon=Open gate=true rows=3 high=1 medium=1 low=1 todo=2 low_todo=1 ported=0 covered=0 waived=0 unphased=1',
    'unphased addon=Backlog value=high feature=Icons',
    'unphased addon=Open value=medium feature=Overlay',
    'unphased=2',
  ]);
});

test('the schema check rejects unknown values, phases outside 16..22 and 25, and a phase on a waived or low row', () => {
  const row = { feature: 'X', value: 'high', status: 'todo', phase: 16, evidence: 'e' };
  const ledger = (r) => ({ addon: 'A', gate: true, rows: [{ ...row, ...r }] });
  assert.deepEqual(validateLedger(ledger({})), []);
  assert.match(validateLedger(ledger({ value: 'H' })).join(), /value H/);
  assert.match(validateLedger(ledger({ status: 'done' })).join(), /status done/);
  assert.match(validateLedger(ledger({ phase: 23 })).join(), /phase 23/);
  assert.deepEqual(validateLedger(ledger({ phase: 25 })), []);
  assert.deepEqual(validateLedger(ledger({ status: 'ported' })), [], 'a ported row keeps the phase that delivered it');
  assert.deepEqual(validateLedger(ledger({ status: 'covered' })), []);
  assert.match(validateLedger(ledger({ status: 'waived' })).join(), /only a high or medium todo, ported or covered row names a phase/);
  assert.match(validateLedger(ledger({ value: 'low' })).join(), /only a high or medium todo, ported or covered row names a phase/);
  assert.match(validateLedger(ledger({ evidence: '' })).join(), /evidence is missing/);
});

// The fixture saves hold, per character, the pawn-compare entries Sources/Pawn/Live.lua writes: Turok compared item 1
// twice (disagree, then agree after a change), disagreed on item 2 and skipped item 3; Sarkus agreed on item 1.
// Turok's item 2 has two item-stats entries (the later one is the one the verdicts used); Sarkus has its own.
const compareWtf = join(fixtures, '..', 'parity-compare', 'WTF');

test('--compare Pawn counts each character\'s latest verdict per item and lists every disagreement', () => {
  const r = run('--compare', 'Pawn', '--wtf', compareWtf);
  assert.equal(r.status, 0, r.stderr);
  assert.deepEqual(r.stdout.trim().split('\n'), [
    'addon=Pawn items=3 agree=2 disagree=1 skipped=1',
    'disagree character=Turok item=2 scale="Classic":DRUID2 tauracle=true pawn=false tauracleScore=12 pawnValue=11 '
      + 'scored=AGILITY:5,ATTACK_POWER:14,DPS:7.47,STAMINA:3 raw=AGILITY:5,STAMINA:3',
  ]);
});

test('--compare prints one scored set when it matches the raw stats, and raw alone for an entry written without one', () => {
  const disagreement = (stats) => ({ items: 1, agree: 0, disagree: 1, skipped: 0, disagreements: [{ character: 'Turok',
    entry: { subject: 'item:4', data: { tauracle: true, pawn: false } }, stats }] });
  assert.equal(formatCompare('Pawn', disagreement({ stats: { ITEM_MOD_SPIRIT_SHORT: 2 }, scored: { ITEM_MOD_SPIRIT_SHORT: 2 } })).split('\n')[1],
    'disagree character=Turok item=4 tauracle=true pawn=false scored=SPIRIT:2');
  assert.equal(formatCompare('Pawn', disagreement({ stats: { ITEM_MOD_SPIRIT_SHORT: 2 } })).split('\n')[1],
    'disagree character=Turok item=4 tauracle=true pawn=false raw=SPIRIT:2');
});

test('--compare Pawn --character reads one character\'s save only', () => {
  const r = run('--compare', 'Pawn', '--wtf', compareWtf, '--character', 'Sarkus');
  assert.equal(r.stdout.trim(), 'addon=Pawn items=1 agree=1 disagree=0 skipped=0');
});

test('--compare refuses an addon with no compare journal, and a folder with no Tauracle save', () => {
  assert.match(run('--compare', 'Questie', '--wtf', compareWtf).stderr, /no compare journal for Questie/);
  const none = run('--compare', 'Pawn', '--wtf', fixtures);
  assert.equal(none.status, 1);
  assert.match(none.stderr, /no Tauracle save/);
});

test('the committed ledgers cover the five deep-dive addons, are well formed, and only Questie\'s is a backlog', () => {
  const ledgers = readLedgers(PARITY_DIR);
  assert.deepEqual(ledgers.map((l) => l.addon), ['GatherLite', 'Pawn', 'Questie', 'RXPGuides', 'WhatsTraining']);
  for (const l of ledgers) {
    assert.equal(l.gate, l.addon !== 'Questie', l.addon);
    assert.equal(l.deepDive, `.work/wow-forever-addon/deepdive/${l.addon}.md`);
  }
  assert.match(readLedger('Questie').note, /backlog/i);
  assert.ok(ledgers.every((l) => summarize(l).rows >= 20), 'each deep dive lists at least 20 features');
  assert.match(formatReport(ledgers), /^unphased=\d+$/m);
});
