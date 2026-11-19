// A minimal describe/it/expect harness for addon specs, run in wasmoon.
import { createEngine, globalAsJson } from './lua.mjs';

const HARNESS = String.raw`
__spec_results = {}
local prefix = {}

function describe(name, body)
  prefix[#prefix + 1] = name
  body()
  prefix[#prefix] = nil
end

function it(name, body)
  local full = table.concat(prefix, " ") .. (#prefix > 0 and " " or "") .. name
  local ok, err = pcall(body)
  __spec_results[#__spec_results + 1] = { name = full, ok = ok, message = (not ok) and tostring(err) or nil }
end

local function same(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return a == b end
  for k, v in pairs(a) do if not same(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

function expect(actual)
  return {
    to_equal = function(expected)
      if not same(actual, expected) then
        error(string.format("expected %s, got %s", tostring(expected), tostring(actual)), 2)
      end
    end,
    to_be_nil = function()
      if actual ~= nil then error("expected nil, got " .. tostring(actual), 2) end
    end,
  }
end
`;

/**
 * Runs one spec's source with the harness and returns [{ name, ok, message? }].
 * `setup` is optional Lua run first (stubs, files under test).
 */
export async function runSpec(source, setup = '') {
  const lua = await createEngine();
  try {
    await lua.doString(HARNESS);
    if (setup) await lua.doString(setup);
    await lua.doString(source);
    return await globalAsJson(lua, '__spec_results');
  } finally {
    lua.global.close();
  }
}
