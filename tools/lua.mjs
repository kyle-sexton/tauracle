import { LuaFactory } from 'wasmoon';

const factory = new LuaFactory();

const TO_JSON = String.raw`
local function encode(v, seen)
  local t = type(v)
  if t == "nil" then return "null" end
  if t == "boolean" then return tostring(v) end
  if t == "number" then
    if v ~= v or v == math.huge or v == -math.huge then return "null" end
    return string.format("%.17g", v)
  end
  if t == "string" then
    return '"' .. v:gsub('[%c"\\]', function(c) return string.format("\\u%04x", c:byte()) end) .. '"'
  end
  if t ~= "table" then error("cannot encode a " .. t) end
  if seen[v] then error("cannot encode a table that contains itself") end
  seen[v] = true
  local n, count = #v, 0
  for _ in pairs(v) do count = count + 1 end
  local parts = {}
  if count == n then
    for i = 1, n do parts[i] = encode(v[i], seen) end
    seen[v] = nil
    return "[" .. table.concat(parts, ",") .. "]"
  end
  for k, val in pairs(v) do
    parts[#parts + 1] = encode(tostring(k), seen) .. ":" .. encode(val, seen)
  end
  table.sort(parts)
  seen[v] = nil
  return "{" .. table.concat(parts, ",") .. "}"
end
__tauracle_to_json = function(v) return encode(v, {}) end
`;

/** Creates a fresh Lua engine with the JSON encoder installed. Close it when done. */
export async function createEngine() {
  const lua = await factory.createEngine();
  await lua.doString(TO_JSON);
  return lua;
}

/** Converts a Lua value held in a global to plain JSON data. */
export async function globalAsJson(lua, name) {
  await lua.doString(`__tauracle_out = __tauracle_to_json(${name})`);
  return JSON.parse(lua.global.get('__tauracle_out'));
}

/** The values of a Lua table that globalAsJson gave as an array or, when its keys have gaps, as an object. */
export const luaValues = (value) => (Array.isArray(value) ? value : Object.values(value ?? {}));

/** Runs a Lua chunk and returns the named globals it defines, as plain data. */
export async function readGlobals(source, names) {
  const lua = await createEngine();
  try {
    await lua.doString(source);
    const out = {};
    for (const name of names) out[name] = await globalAsJson(lua, name);
    return out;
  } finally {
    lua.global.close();
  }
}
