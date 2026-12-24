import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { createEngine, globalAsJson } from "../tools/lua.mjs";
import { skipIf } from "./skip-if.mjs";

const addon = join(import.meta.dirname, "..", "addon", "Tauracle");
const libs = [
  "LibStub/LibStub.lua",
  "CallbackHandler-1.0/CallbackHandler-1.0.lua",
  "AceDB-3.0/AceDB-3.0.lua",
].map((f) => join(addon, "Vendor", "Libs", f));
const skip = libs.every(existsSync)
  ? false
  : "AceDB-3.0 is not vendored; run node tools/vendor.mjs";
const luaString = (s) => `[==[${s}]==]`;
const toLua = (v) =>
  v && typeof v === "object"
    ? `{ ${Object.entries(v)
        .map(([k, x]) => `[${JSON.stringify(k)}] = ${toLua(x)}`)
        .join(", ")} }`
    : JSON.stringify(v ?? null).replace("null", "nil");

const gameStubs = (name) => String.raw`
GetRealmName = function() return "Homerealm" end
UnitFactionGroup = function() return "Horde" end
GetLocale = function() return "enUS" end
UnitClass = function() return "Druid", "DRUID" end
UnitRace = function() return "Tauren", "Tauren" end
GetBuildInfo = function() return "1.60.1", "1", "", 16001 end
Enum = { GameRule = {} }
C_GameRules = { IsGameRuleActive = function() return false end }
GetCurrentRegionName = function() return "US" end
GetCurrentRegion = function() return 1 end
strlenutf8 = function(s) return #s end
CreateFrame = function()
  return { RegisterEvent = function() end, SetScript = function(self, _, fn) __onEvent = function(event) fn(self, event) end end }
end
UnitName = function() return "${name}" end
`;

const KEYS = ["questPins", "sellJunk"];

/**
 * Logs `name` in over `saved` (TauracleAccountSettings as data, or null), runs `body` against the adapter, reads
 * what this character sees for each key (override, else account value; nil is the option's default), logs out,
 * and returns that and the saved table.
 */
async function asCharacter(name, saved, body) {
  const lua = await createEngine();
  try {
    await lua.doString(gameStubs(name));
    for (const file of libs)
      await lua.doString(`assert(load(${luaString(readFileSync(file, "utf8"))}))()`);
    const adapter = readFileSync(join(addon, "Adapters", "Settings", "AceDB.lua"), "utf8");
    await lua.doString(
      `__ns = { Boot = { Step = function() end } }\nassert(load(${luaString(adapter)}))("Tauracle", __ns)`,
    );
    await lua.doString(`TauracleAccountSettings = ${toLua(saved)}
      __store = __ns.SettingsAdapters.AceDB.New(LibStub("AceDB-3.0"), "TauracleAccountSettings")
      ${body}
      __seen = {}
      for _, key in ipairs({ ${KEYS.map((k) => JSON.stringify(k)).join(", ")} }) do
        local value = __store:Read(key, "character")
        if value == nil then value = __store:Read(key, "account") end
        __seen[key] = value == nil and "default" or value
      end
      __onEvent("PLAYER_LOGOUT")`);
    return {
      seen: await globalAsJson(lua, "__seen"),
      saved: await globalAsJson(lua, "TauracleAccountSettings"),
    };
  } finally {
    lua.global.close();
  }
}

test(
  "two characters on one saved table share the account values and keep separate overrides across logouts",
  skipIf(skip),
  async () => {
    const turok = await asCharacter(
      "Turok",
      null,
      '__store:Write("questPins", false, "account") __store:Write("sellJunk", true, "account")',
    );
    assert.deepEqual(
      turok.seen,
      { questPins: false, sellJunk: true },
      "Turok reads the account values he wrote",
    );

    const alice = await asCharacter(
      "Alicechar",
      turok.saved,
      '__store:Write("sellJunk", false, "character")',
    );
    assert.deepEqual(
      alice.seen,
      { questPins: false, sellJunk: false },
      "Alicechar reads Turok's account value for questPins and his own override for sellJunk",
    );

    const turokAgain = await asCharacter(
      "Turok",
      alice.saved,
      '__store:Write("questPins", true, "character")',
    );
    assert.deepEqual(
      turokAgain.seen,
      { questPins: true, sellJunk: true },
      "Alicechar's override does not reach Turok",
    );

    const aliceAgain = await asCharacter("Alicechar", turokAgain.saved, "");
    assert.deepEqual(
      aliceAgain.seen,
      { questPins: false, sellJunk: false },
      "after two logouts Alicechar keeps his override, including one equal to the option's default (sellJunk off)",
    );

    assert.deepEqual(aliceAgain.saved.global, { questPins: false, sellJunk: true });
    assert.deepEqual(aliceAgain.saved.char, {
      "Turok - PvE": { questPins: true },
      "Alicechar - PvE": { sellJunk: false },
    });
  },
);

test("a cleared override is gone from the saved table after logout", skipIf(skip), async () => {
  const set = await asCharacter("Turok", null, '__store:Write("sellJunk", true, "character")');
  const cleared = await asCharacter(
    "Turok",
    set.saved,
    '__store:Write("sellJunk", nil, "character")',
  );
  assert.deepEqual(cleared.seen, { questPins: "default", sellJunk: "default" });
  assert.equal(cleared.saved.char, undefined, "AceDB drops the empty character section at logout");
});

test("the TOC saves the settings account-wide and no longer names the per-character table", () => {
  const toc = readFileSync(join(addon, "Tauracle.toc"), "utf8");
  assert.match(toc, /^## SavedVariables: .*\bTauracleAccountSettings\b/m);
  assert.doesNotMatch(toc, /^## SavedVariablesPerCharacter: .*\bTauracle(Account)?Settings\b/m);
  assert.doesNotMatch(toc, /\bTauracleSettings\b/);
});
