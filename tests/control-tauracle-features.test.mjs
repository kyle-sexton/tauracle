import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

const root = join(import.meta.dirname, '..');
const skillDir = join(root, '.claude', 'skills', 'control-tauracle');

/** Each `- <name> | <readme> | entry points: <n> | sources: <a>, <b>` line under ## Features. */
function featureMap() {
  const text = readFileSync(join(skillDir, 'SKILL.md'), 'utf8');
  const section = text.split(/^## Features$/m)[1].split(/^## /m)[0];
  return section
    .split('\n')
    .filter((l) => l.startsWith('- '))
    .map((line) => {
      const [name, readme, , sources] = line.slice(2).split(' | ');
      return { name, readme, sources: sources.replace(/^sources: /, '').split(', ') };
    });
}

test("every addon/Tauracle/Features folder has an entry in the control skill's feature map", () => {
  const sources = featureMap().flatMap((f) => f.sources);
  const folders = readdirSync(join(root, 'addon', 'Tauracle', 'Features'), { withFileTypes: true })
    .filter((d) => d.isDirectory())
    .map((d) => d.name);
  assert.ok(folders.length > 0);
  const unmapped = folders.filter(
    (folder) => !sources.some((s) => s.startsWith(`addon/Tauracle/Features/${folder}/`)),
  );
  assert.deepEqual(unmapped, []);
});

test('every feature map entry names a README that exists and sources that exist', () => {
  for (const { name, readme, sources } of featureMap()) {
    assert.ok(existsSync(join(skillDir, readme)), `${name}: ${readme}`);
    for (const source of sources) {
      const path = source.endsWith('/*.lua') ? source.slice(0, -'/*.lua'.length) : source;
      assert.ok(existsSync(join(root, path)), `${name}: ${source}`);
    }
  }
});
