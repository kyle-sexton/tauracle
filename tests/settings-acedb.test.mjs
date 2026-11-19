// The AceDB settings adapter over the real AceDB-3.0 copy (git-ignored; `node tools/vendor.mjs` makes it), run in
// wasmoon once per character over one saved table, as the game would after a logout and a login on another character.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { createEngine, globalAsJson } from '../tools/lua.mjs';

const addon = join(import.meta.dirname, '..', 'addon', 'Tauracle');
const libs = ['LibStub/LibStub.lua', 'CallbackHandler-1.0/CallbackHandler-1.0.lua', 'AceDB-3.0/AceDB-3.0.lua'].map((f) => join(addon, 'Vendor', 'Libs', f));
const skip = libs.every(existsSync) ? false : 'AceDB-3.0 is not vendored; run node tools/vendor.mjs';
const luaString = (s) => `[==[${s}]==]`;
const toLua = (v) => (v && typeof v === 'object'
  ? `{ ${Object.entries(v).map(([k, x]) => `[${JSON.stringify(k)}] = ${toLua(x)}`).join(', ')} }`
  : JSON.stringify(v ?? null).replace('null', 'nil'));

// The game globals AceDB reads when it loads, as this 1.x client (interface 16001) answers them.
const gameStubs = (name) => String.raw`
GetRealmName = function() return "Earthwalker" end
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
CreateFrame = function() return { RegisterEvent = function() end, SetScript = function() end } end
UnitName = function() return "${name}" end
`;

/** Logs `name` in over `saved` (TauracleSettings as data, or null), reads both options, runs `body`, returns both. */
async function asCharacter(name, saved, body) {
  const lua = await createEngine();
  try {
    await lua.doString(gameStubs(name));
    for (const file of libs) await lua.doString(`assert(load(${luaString(readFileSync(file, 'utf8'))}))()`);
    const adapter = readFileSync(join(addon, 'Adapters', 'Settings', 'AceDB.lua'), 'utf8');
    await lua.doString(`__ns = { Boot = { Step = function() end } }\nassert(load(${luaString(adapter)}))("Tauracle", __ns)`);
    await lua.doString(`TauracleSettings = ${toLua(saved)}
      __store = __ns.SettingsAdapters.AceDB.New(LibStub("AceDB-3.0"), "TauracleSettings",
        { { key = "questPins", default = true }, { key = "sellJunk", default = false } })
      __seen = { questPins = __store:Read("questPins"), sellJunk = __store:Read("sellJunk") }
      ${body}`);
    return { seen: await globalAsJson(lua, '__seen'), saved: await globalAsJson(lua, 'TauracleSettings') };
  } finally {
    lua.global.close();
  }
}

test('two characters on one saved table each get their own profile, so a change on one never shows on the other', { skip }, async () => {
  const turok = await asCharacter('Turok', null, '__store:Write("questPins", false) __store:Write("sellJunk", true)');
  assert.deepEqual(turok.seen, { questPins: true, sellJunk: false }, 'a new character reads the defaults');
  const sarkus = await asCharacter('Sarkus', turok.saved, '');
  assert.deepEqual(sarkus.seen, { questPins: true, sellJunk: false }, 'Sarkus does not see Turok\'s changes');
  const back = await asCharacter('Turok', sarkus.saved, '');
  assert.deepEqual(back.seen, { questPins: false, sellJunk: true }, 'Turok keeps his own changes');
  // AceDB names a character's profile "<name> - <realm key>"; on a 1.x client the realm key is the ruleset.
  assert.deepEqual(back.saved.profileKeys, { 'Turok - PvE': 'Turok - PvE', 'Sarkus - PvE': 'Sarkus - PvE' });
});

test('the TOC saves the settings per character, so not even a profile name can be shared', () => {
  const toc = readFileSync(join(addon, 'Tauracle.toc'), 'utf8');
  assert.match(toc, /^## SavedVariablesPerCharacter: .*\bTauracleSettings\b/m);
  assert.doesNotMatch(toc, /^## SavedVariables: .*\bTauracleSettings\b/m);
});
