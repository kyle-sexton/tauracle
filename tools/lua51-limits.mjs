// Lua 5.1 compile limits the 5.4 test engine does not enforce. Each file is compiled by wasmoon (5.4) and its
// bytecode read back, per function: upvalues (5.1 limit 60, 5.4 allows 255), most locals alive at once (200),
// registers (5.1 MAXSTACK 250) and constants (2^18 - 1). 5.4 keeps small integers out of the constant table
// where 5.1 keeps every number, so the file's distinct literals and names stand in as 5.1's count.
import { readFileSync } from 'node:fs';
import { relative } from 'node:path';
import { createEngine, globalAsJson } from './lua.mjs';
import { loadedFiles } from './addon-scan.mjs';

export const LIMITS = { upvalues: 60, locals: 200, registers: 250, constants: 262143 };

// Reads a 5.4 string.dump (lundump.c layout) and returns one row per function prototype.
const READER = String.raw`
function __lua51_stats(src, name)
  local chunk, err = load(src, "@" .. name)
  if not chunk then return { error = err } end
  local s, pos = string.dump(chunk), 1
  local function byte() local b = s:byte(pos); pos = pos + 1; return b end
  local function size()
    local x = 0
    repeat local b = byte(); x = x * 128 + (b % 128) until b >= 128
    return x
  end
  local function skip(n) pos = pos + n end
  local function str() local n = size(); if n == 0 then return nil end; local v = s:sub(pos, pos + n - 2); skip(n - 1); return v end
  skip(4 + 1 + 1 + 6)
  local isize, intsize, numsize = byte(), byte(), byte()
  skip(intsize + numsize)
  byte()
  local rows = {}
  local function fn()
    str()
    local line = size(); size()
    skip(2)
    local registers = byte()
    skip(size() * isize)
    local constants = size()
    for _ = 1, constants do
      local t = byte()
      if t == 3 then skip(intsize) elseif t == 19 then skip(numsize) elseif t == 4 or t == 20 then str() end
    end
    local nup = size(); skip(nup * 3)
    local row = { line = line, registers = registers, constants = constants }
    rows[#rows + 1] = row
    for _ = 1, size() do fn() end
    skip(size())
    for _ = 1, size() do size(); size() end
    local starts, ends = {}, {}
    for _ = 1, size() do str(); starts[#starts + 1] = size(); ends[#ends + 1] = size() end
    local peak = 0
    for i = 1, #starts do
      local alive = 0
      for j = 1, #starts do if starts[j] <= starts[i] and ends[j] > starts[i] then alive = alive + 1 end end
      if alive > peak then peak = alive end
    end
    row.locals = peak
    local upvalues = 0
    for _ = 1, size() do if str() ~= "_ENV" then upvalues = upvalues + 1 end end
    row.upvalues = upvalues
  end
  fn()
  return { rows = rows }
end
`;

/** Distinct string, number and name tokens in a Lua source, near what 5.1 would hold as constants. */
export function literalCount(src) {
  const TOKEN = /--\[(=*)\[[\s\S]*?\]\1\]|--[^\n]*|\[(=*)\[[\s\S]*?\]\2\]|"(?:\\[\s\S]|[^"\\\n])*"|'(?:\\[\s\S]|[^'\\\n])*'|0[xX][0-9a-fA-F]+|\d+\.?\d*(?:[eE][+-]?\d+)?|\.\d+(?:[eE][+-]?\d+)?|[A-Za-z_]\w*/g;
  const tokens = [...src.matchAll(TOKEN)].map((m) => m[0]).filter((t) => !t.startsWith('--'));
  return new Set(tokens).size;
}

/** Per-function counts for one source, and each count over its Lua 5.1 limit. */
export async function checkSource(lua, src, name) {
  lua.global.set('__lua51_src', src);
  await lua.doString(`__lua51_out = __lua51_stats(__lua51_src, ${JSON.stringify(name)})`);
  const out = await globalAsJson(lua, '__lua51_out');
  if (out.error) return { name, error: out.error, over: [`does not compile: ${out.error}`] };
  const literals = literalCount(src);
  const over = [];
  for (const f of out.rows) {
    for (const key of ['upvalues', 'locals', 'registers']) {
      if (f[key] > LIMITS[key]) over.push(`function at line ${f.line}: ${key} ${f[key]} > ${LIMITS[key]}`);
    }
    if (Math.max(f.constants, literals) > LIMITS.constants) {
      over.push(`function at line ${f.line}: constants ${f.constants} (file literals ${literals}) > ${LIMITS.constants}`);
    }
  }
  const peak = (key) => Math.max(0, ...out.rows.map((f) => f[key]));
  return { name, functions: out.rows.length, upvalues: peak('upvalues'), locals: peak('locals'), registers: peak('registers'), constants: peak('constants'), literals, over };
}

/** Checks every Lua file an addon folder's TOC loads. */
export async function checkAddon(addonDir) {
  const lua = await createEngine();
  await lua.doString(READER);
  try {
    const results = [];
    for (const file of loadedFiles(addonDir).filter((f) => f.toLowerCase().endsWith('.lua'))) {
      const src = readFileSync(file, 'utf8').replace(/^﻿/, '');
      results.push(await checkSource(lua, src, relative(addonDir, file).replaceAll('\\', '/')));
    }
    return results;
  } finally {
    lua.global.close();
  }
}

/** A fresh engine with the reader installed, for checking single sources. Close it when done. */
export async function createChecker() {
  const lua = await createEngine();
  await lua.doString(READER);
  return lua;
}

if (import.meta.main) {
  const dir = process.argv[2];
  if (!dir) throw new Error('usage: node tools/lua51-limits.mjs <addon folder>');
  let bad = 0;
  for (const r of await checkAddon(dir)) {
    console.log(`${r.name} fns=${r.functions} upvalues=${r.upvalues} locals=${r.locals} registers=${r.registers} constants=${r.constants} literals=${r.literals}`);
    for (const o of r.over) { console.log(`  OVER ${o}`); bad += 1; }
  }
  process.exitCode = bad ? 1 : 0;
}
