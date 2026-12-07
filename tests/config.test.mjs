import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { checkKnobs } from '../tools/config.mjs';
import { DEFAULTS as FOREVERDB_DEFAULTS, collect } from '../tools/forever/foreverdb.mjs';

const example = JSON.parse(readFileSync(join(import.meta.dirname, '..', 'tauracle.config.example.json'), 'utf8'));

test('the example config\'s ForeverDB knobs are the collector\'s DEFAULTS, and its apiKey is empty', () => {
  const { apiKey, ...knobs } = example.foreverdb;
  assert.equal(apiKey, '');
  assert.ok(Object.keys(knobs).length > 0);
  for (const [key, value] of Object.entries(knobs)) assert.equal(value, FOREVERDB_DEFAULTS[key], `foreverdb.${key}`);
  assert.deepEqual(checkKnobs('foreverdb', example.foreverdb, FOREVERDB_DEFAULTS, { apiKey: 'string' }), example.foreverdb);
});

test('checkKnobs takes known knobs of the default\'s type and rejects a typo, a quoted number, a negative and a non-string key', () => {
  const defaults = { perMinute: 30, dailyLimit: 5000 };
  const extra = { apiKey: 'string' };
  assert.deepEqual(checkKnobs('foreverdb', { perMinute: 10, apiKey: 'k' }, defaults, extra), { perMinute: 10, apiKey: 'k' });
  assert.deepEqual(checkKnobs('foreverdb', { maxRetries: 0 }, { maxRetries: 5 }), { maxRetries: 0 });
  assert.deepEqual(checkKnobs('foreverdb', undefined, defaults, extra), {});
  assert.throws(() => checkKnobs('foreverdb', { perMinutes: 10 }, defaults, extra), /foreverdb\.perMinutes .* is not a setting/);
  assert.throws(() => checkKnobs('foreverdb', { perMinute: '30' }, defaults, extra), /foreverdb\.perMinute .* must be a number/);
  assert.throws(() => checkKnobs('foreverdb', { dailyLimit: -1 }, defaults, extra), /foreverdb\.dailyLimit .* must be a number/);
  assert.throws(() => checkKnobs('foreverdb', { apiKey: 42 }, defaults, extra), /foreverdb\.apiKey .* must be a string/);
  assert.throws(() => checkKnobs('foreverdb', [], defaults, extra), /foreverdb in tauracle\.config\.json must be an object/);
});

test('the collector refuses a config whose ForeverDB knob has the wrong shape before any request', async () => {
  let requests = 0;
  const transport = async () => { requests += 1; return { status: 200, text: '{}' }; };
  await assert.rejects(collect({ config: { foreverdb: { apiKey: 'k', perMinute: '30' } }, transport, log: () => {} }), /foreverdb\.perMinute/);
  assert.equal(requests, 0);
});
