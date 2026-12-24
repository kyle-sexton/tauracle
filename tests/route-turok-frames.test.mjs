import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

import { globalAsJson } from "../tools/lua.mjs";
import { harness, missing, toLua } from "./route-stops/harness.mjs";
import { recordedDone, TUROK } from "./route-walk/run.mjs";

const skipOpts = { skip: missing.length ? `missing ${missing.join(", ")}` : false };

const FRAME_BUDGET_LUA = String.raw`
local ns, H = __addon_ns, __harness
local api, route, holds, T = ns.ClientApi, ns.Facade.Route, ns.ThreatHolds, ns.Threat
local CHECK_MS = 3
api.WatchWorldMap = function() end
api.QuestObjectiveProgress = function() return nil end
TauracleCharacter = { mode = "fast", safe = false, schema = 1, flights = {}, route = { abandoned = {}, red = {} } }
for _, q in ipairs(__done) do H.log.done[q] = true end
for _, g in ipairs(ns.GeneratedAggregate.factions.Horde) do
  if g.to < 42 then for _, s in ipairs(g.steps) do for _, e in ipairs(s.elements) do if e.questId then H.log.done[e.questId] = true end end end end
end
local m = __maps[1441]
H.player.map, H.player.x, H.player.y, H.player.inst = 1441, m[3] - m[1] * 0.5, m[4] - m[2] * 0.5, m[5]
local clock, checks, frames = 0, 0, {}
local quest = T.Quest
T.Quest = function(...) checks, clock = checks + 1, clock + CHECK_MS return quest(...) end
local function order()
  local ids = {}
  for _, s in ipairs(ns.SourceAdapters.Aggregate.provides.RouteSource:StepsFor(route:Context())) do ids[#ids + 1] = s.id end
  return table.concat(ids, " ")
end
local function shown() return route.current and (route.current.guided or route.current.value).id or "none" end
local now, later = api.Milliseconds, api.After
local function play(level, spread)
  H.log.level = level
  if not spread then
    api.Milliseconds, api.After = now, later
    ns.Events:Dispatch("PLAYER_LEVEL_UP", level)
    return { shown = shown(), order = order() }
  end
  api.Milliseconds = function() return clock end
  api.After = function(_, fn) frames[#frames + 1] = fn end
  local out = { most = 0, first = nil, frames = 0, steps = {} }
  local function frame(fn)
    local before = checks
    fn()
    out.most, out.frames = math.max(out.most, checks - before), out.frames + 1
    out.steps[#out.steps + 1] = shown()
  end
  ns.Events:Dispatch("PLAYER_LEVEL_UP", level)
  while frames[1] do frame(table.remove(frames, 1)) end
  out.shown, out.order, out.checks = shown(), order(), checks
  return out
end
holds:Forget()
__spread = { login = play(45, true), up = play(46, true) }
route.current, route.lastId = nil, false
holds:Forget()
__whole = { login = play(45), up = play(46) }`;

test(
  "a level-up and a first look check only a few pulls a frame, and the order once all are checked is the one a single frame gives",
  skipOpts,
  async () => {
    const h = await harness();
    try {
      await h.lua.doString(
        `__done = ${toLua(recordedDone(JSON.parse(readFileSync(TUROK, "utf8"))))}\n${FRAME_BUDGET_LUA}`,
      );
      const spread = await globalAsJson(h.lua, "__spread");
      const whole = await globalAsJson(h.lua, "__whole");
      for (const when of ["login", "up"]) {
        const s = spread[when];
        assert.ok(s.frames > 10, `${when}: the checks take ${s.frames} frames`);
        assert.ok(s.most <= 5, `${when}: at most 5 checks in one frame (${s.most})`);
        assert.equal(s.shown, whole[when].shown, `${when}: the step shown in the end`);
        assert.equal(s.order, whole[when].order, `${when}: the whole order in the end`);
      }
      assert.deepEqual(
        [...new Set(Object.values(spread.up.steps))],
        [whole.login.shown],
        "the step he is on stays up while the new level is checked",
      );
    } finally {
      h.close();
    }
  },
);
