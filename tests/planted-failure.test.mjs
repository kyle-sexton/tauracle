import assert from 'node:assert/strict';
import test from 'node:test';

test('planted failure: CI Status must block this pull request', () => {
  assert.fail('planted on purpose; the next commit removes this file');
});
