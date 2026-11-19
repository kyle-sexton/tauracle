// AC32: no committed fixture carries third-party text without saying so. Each tracked file under tests/fixtures
// opens with `synthetic` (written for these tests) or `licence: <id> <source>`, in its format's comment.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { extname, join } from 'node:path';

const root = join(import.meta.dirname, '..');
const NOTICE = /^(synthetic|licence: \S+ \S.*)$/;

/** The notice a fixture opens with, or null: the first line's comment, or a JSON file's first key `licence`. */
function fixtureNotice(path, text) {
  const body = text.replace(/^﻿/, '');
  const ext = extname(path).toLowerCase();
  if (ext === '.json') {
    const [key, value] = Object.entries(JSON.parse(body))[0] ?? [];
    return key === 'licence' ? (value === 'synthetic' ? value : `licence: ${value}`) : null;
  }
  const first = body.split(/\r?\n/, 1)[0];
  const comment = ext === '.toc' ? /^#\s+(.*?)\s*$/.exec(first)
    : ext === '.xml' || ext === '.md' ? /^<!--\s+(.*?)\s+-->$/.exec(first)
      : /^--\s+(.*?)\s*$/.exec(first);
  return comment ? comment[1] : null;
}

test('the notice is read from each format\'s comment and from a JSON file\'s first key', () => {
  assert.equal(fixtureNotice('a.lua', '-- synthetic\nx = 1'), 'synthetic');
  assert.equal(fixtureNotice('a.toc', '﻿# licence: MIT GatherLite\n## Interface: 16001'), 'licence: MIT GatherLite');
  assert.equal(fixtureNotice('a.xml', '<!-- synthetic -->\n<Ui/>'), 'synthetic');
  assert.equal(fixtureNotice('a.json', '{ "licence": "GPL-3.0 QuestieDB", "x": 1 }'), 'licence: GPL-3.0 QuestieDB');
  assert.equal(fixtureNotice('a.json', '{ "x": 1, "licence": "synthetic" }'), null);
  assert.equal(fixtureNotice('a.lua', 'RXPGuides.RegisterGuide([['), null);
});

test('every fixture git tracks or would track opens with `synthetic` or `licence: <id> <source>`', () => {
  const files = execFileSync('git', ['-C', root, 'ls-files', '--cached', '--others', '--exclude-standard', 'tests/fixtures'], { encoding: 'utf8' }).split('\n').filter(Boolean);
  assert.ok(files.length > 40, `found ${files.length} fixtures`);
  const missing = files.filter((f) => !NOTICE.test(fixtureNotice(f, readFileSync(join(root, f), 'utf8')) ?? ''));
  assert.deepEqual(missing, []);
});
