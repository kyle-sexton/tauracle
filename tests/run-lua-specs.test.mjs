// Runs every tests/lua/*.spec.lua. A spec names the addon files it needs on `-- loads:` lines (and data files on
// `-- json:` lines);
// each is run the way the game runs it, with (addonName, addonTable) as its varargs.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { runSpec } from '../tools/lua-spec.mjs';

const root = join(import.meta.dirname, '..');
const specDir = join(import.meta.dirname, 'lua');
const luaString = (s) => `[==[${s}]==]`;
// A JSON value as a Lua constructor: arrays become sequences, objects string-keyed tables, null nil.
const toLua = (v) => {
  if (Array.isArray(v)) return `{ ${v.map(toLua).join(', ')} }`;
  if (v && typeof v === 'object') return `{ ${Object.entries(v).map(([k, x]) => `[${JSON.stringify(k)}] = ${toLua(x)}`).join(', ')} }`;
  return v === null ? 'nil' : typeof v === 'string' ? JSON.stringify(v) : String(v);
};

function setupFor(specSource) {
  const files = [...specSource.matchAll(/^-- loads: (\S+)$/gm)].map((m) => m[1]);
  const lines = ['__addon_ns = {}'];
  for (const file of files) {
    const [addonName] = file.split('/').slice(1, 2);
    const chunk = readFileSync(join(root, file), 'utf8');
    lines.push(`assert(load(${luaString(chunk)}, ${luaString('@' + file)}))(${luaString(addonName)}, __addon_ns)`);
  }
  // `-- json: <path> <global>` sets the global to the JSON file's content (data the addon gets through a generated file).
  for (const [, file, name] of specSource.matchAll(/^-- json: (\S+) (\w+)$/gm)) {
    lines.push(`${name} = ${toLua(JSON.parse(readFileSync(join(root, file), 'utf8')))}`);
  }
  // `-- defer: <path>` compiles a file without running it: the spec calls __deferred[path](addonName, ns).
  lines.push('__deferred = {}');
  for (const [, file] of specSource.matchAll(/^-- defer: (\S+)$/gm)) {
    const chunk = readFileSync(join(root, file), 'utf8');
    lines.push(`__deferred[ ${luaString(file)} ] =assert(load(${luaString(chunk)}, ${luaString('@' + file)}))`);
  }
  return lines.join('\n');
}

for (const file of readdirSync(specDir).filter((f) => f.endsWith('.spec.lua')).sort()) {
  test(file, async (t) => {
    const source = readFileSync(join(specDir, file), 'utf8');
    const results = await runSpec(source, setupFor(source));
    assert.ok(results.length > 0, `${file} ran no cases`);
    for (const r of results) {
      await t.test(r.name, () => assert.ok(r.ok, r.message));
    }
  });
}
