import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  appendFileSync,
  copyFileSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { tail, wanted } from '../tools/chatlog.mjs';

const fixture = join(import.meta.dirname, 'fixtures', 'chatlog', 'WoWChatLog.txt');

function copy() {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-chatlog-'));
  const path = join(dir, 'WoWChatLog.txt');
  copyFileSync(fixture, path);
  return { dir, path };
}

test('the tail starts at the end of the log and returns only lines written after it', (t) => {
  const { dir, path } = copy();
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const chat = tail(path);
  assert.deepEqual(chat.read(), []);
  appendFileSync(
    path,
    '11/19 20:32:00.000  Tauracle: next talent point: Ferocity 2 (Feral Combat)\n',
  );
  assert.deepEqual(chat.read(), [
    '11/19 20:32:00.000  Tauracle: next talent point: Ferocity 2 (Feral Combat)',
  ]);
  assert.deepEqual(chat.read(), []);
});

test('a partly written line waits for its line break', (t) => {
  const { dir, path } = copy();
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const chat = tail(path);
  appendFileSync(path, '11/19 20:32:01.000  Tauracle: take ');
  assert.deepEqual(chat.read(), []);
  appendFileSync(path, 'reward 2\r\n');
  assert.deepEqual(chat.read(), ['11/19 20:32:01.000  Tauracle: take reward 2']);
});

test('a log that shrank is read again from its start, and a missing log reads as nothing', (t) => {
  const { dir, path } = copy();
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const chat = tail(path);
  writeFileSync(path, '11/19 21:00:00.000  Tauracle: chat log probe 21:00:00\n');
  assert.deepEqual(chat.read(), ['11/19 21:00:00.000  Tauracle: chat log probe 21:00:00']);
  assert.deepEqual(tail(join(dir, 'none.txt')).read(), []);
});

test('only the lines naming Tauracle or reporting an error are wanted', () => {
  const lines = readFileSync(fixture, 'utf8')
    .split(/\r?\n/)
    .filter((l) => l && !l.startsWith('--'));
  assert.deepEqual(lines.filter(wanted), [
    '11/19 20:31:05.201  Tauracle: chat log probe 20:31:05',
    '11/19 20:31:09.003  Interface\\AddOns\\Tauracle\\Display\\Window.lua:120: attempt to index a nil value',
  ]);
  assert.equal(wanted('11/19 20:31:10.000  [Lua error] something broke'), true);
  assert.equal(wanted('11/19 20:31:11.000  Terrorist of the Barrens'), false);
});
