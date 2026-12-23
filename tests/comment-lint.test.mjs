import assert from 'node:assert/strict';
import { test } from 'node:test';
import { lintSource } from '../tools/comment-lint.mjs';

test('preserves Lua spec directives, LuaDoc, opening headers, URL invariants, and license lines', () => {
  const lua = [
    '-- Opening file header.',
    '-- loads: addon/Tauracle/Core/Namespace.lua',
    '-- json: data/specs.json __specs',
    '-- defer: addon/Tauracle/Core/Init.lua',
    'local x = 1',
    '--- Public LuaDoc comment.',
    'function f()',
    '  -- Watch type 0: https://warcraft.wiki.gg/wiki/API_C_QuestLog.GetQuestWatchType',
    '  -- cant-fail-ok: visible player text',
    '  return x',
    'end',
  ].join('\n');
  assert.deepEqual(
    lintSource('tests/lua/sample.spec.lua', lua, {
      addedLines: new Set([1, 2, 3, 4, 6, 8, 9]),
    }),
    [],
  );
});

test('allows selene directives that name their lints, and still flags prose that imitates one', () => {
  const lua = [
    '--- Public LuaDoc comment.',
    '--# selene: allow(unused_variable)',
    'local x = 1',
    '-- selene: allow(shadowing, unused_variable) required by the callback signature',
    '-- selene complains about the next line',
    '-- selene: this rule is too strict',
    '-- selene: allow( the caller passes nil here',
    '-- selene: allow(the caller passes nil here)',
  ].join('\n');
  const findings = lintSource('addon/Tauracle/sample.lua', lua, {
    addedLines: new Set([1, 2, 4, 5, 6, 7, 8]),
  });
  assert.deepEqual(
    findings.map((f) => [f.line, f.rule]),
    [5, 6, 7, 8].map((line) => [line, 'added-inline-comment']),
  );
});

test('flags section dividers, provenance residue, and newly added inline narration', () => {
  const js = [
    '// Opening header.',
    'export const a = 1;',
    '// ---- Section banner.',
    '// Owner, 2026-12-03: temporary note',
    '// Plain narration comment.',
  ].join('\n');
  const findings = lintSource('tools/sample.mjs', js, { addedLines: new Set([5]) });
  assert.deepEqual(
    findings.map((f) => [f.line, f.rule]),
    [
      [3, 'section-divider'],
      [4, 'provenance-residue'],
      [5, 'added-inline-comment'],
    ],
  );
});
