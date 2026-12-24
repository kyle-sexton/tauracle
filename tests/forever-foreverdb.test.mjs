import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import {
  existsSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  renameSync,
  rmSync,
  statSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";

import { parseForeverDb } from "../tools/consensus.mjs";
import { collect, questAnswers } from "../tools/forever/foreverdb.mjs";
import { byCodeUnit } from "../tools/order.mjs";

const root = join(import.meta.dirname, "..");
const FIXTURE = JSON.parse(
  readFileSync(join(import.meta.dirname, "fixtures", "forever", "foreverdb", "api.json"), "utf8"),
);
const KEY = "fdb_SECRET_test";
const HOUR = 3600000;
const DAY = 24 * HOUR;
const BIS_QUERIES_OF_ONE_SPEC = 24;
const REQUESTS_AT_PAGE_SIZE_2 = {
  meta: 1,
  items: 3,
  quests: 2,
  spells: 1,
  zones: 1,
  vendors: 1,
  itemsets: 1,
  dungeons: 2,
  professions: 2,
  classes: 2,
  gathering: 5,
  poisons: 1,
  disenchant: 1,
  merchantsFavor: 1,
  battlegrounds: 1,
  endgame: 1,
  builds: 2,
  buffsNerfs: 1,
  bis: 1 + BIS_QUERIES_OF_ONE_SPEC,
  changesSeen: 1,
};
const FULL_PULL = Object.values(REQUESTS_AT_PAGE_SIZE_2).reduce((sum, n) => sum + n);
const LEVELS = [10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60];

function fakeApi(fixture = FIXTURE) {
  const calls = [];
  const state = {
    build: fixture.build,
    lists: structuredClone(fixture.lists),
    details: structuredClone(fixture.details),
    etags: {},
    reply: null,
  };
  const page = (rows, q) => {
    const limit = Number(q.limit ?? 25);
    const offset = Number(q.offset ?? 0);
    const next = offset + limit < rows.length ? offset + limit : null;
    return {
      slice: rows.slice(offset, offset + limit),
      meta: { build: state.build, total: rows.length, next, attribution: fixture.attribution },
    };
  };
  const transport = async (url, init = {}) => {
    calls.push({ url, headers: { ...init.headers } });
    if (state.reply) {
      const r = state.reply(url, calls.length);
      if (r) return r;
    }
    const u = new URL(url);
    assert.equal(u.origin + u.pathname.slice(0, 7), "https://api.foreverdb.net/api/v1");
    const path = u.pathname.slice("/api/v1".length);
    const q = Object.fromEntries(u.searchParams);
    const rest = Object.entries(q)
      .filter(([k]) => k !== "limit" && k !== "offset")
      .sort(([a], [b]) => a.localeCompare(b));
    const key = rest.length ? `${path}?${rest.map(([k, v]) => `${k}=${v}`).join("&")}` : path;
    const etag = state.etags[url];
    const json = (body) => ({ status: 200, text: JSON.stringify(body), etag });
    if (etag && init.headers?.["If-None-Match"] === etag) return { status: 304, text: "", etag };
    if (path === "/meta")
      return json({ data: { build: state.build, levelCap: 60 }, meta: { build: state.build } });
    if (state.lists[key]) {
      const { slice, meta } = page(state.lists[key], q);
      return json({ data: slice, meta });
    }
    if (state.details[key])
      return json({
        data: state.details[key],
        meta: { build: state.build, attribution: fixture.attribution },
      });
    const bis = /^\/bis\/([^/]+)$/.exec(path);
    if (bis && fixture.bis[decodeURIComponent(bis[1])]) {
      const spec = fixture.bis[decodeURIComponent(bis[1])];
      return json({
        data: { ...spec, mode: q.mode, level: Number(q.level), hideHardToGet: q.easy === "1" },
        meta: { build: state.build, attribution: fixture.attribution },
      });
    }
    const paged = fixture.pagedDetails[key];
    if (paged) {
      const { slice, meta } = page(paged.items, q);
      return json({ data: { ...paged.data, [paged.rows]: slice }, meta });
    }
    return { status: 404, text: '{"error":"not_found"}' };
  };
  return { calls, state, transport };
}

function fakeTime(start = "2026-12-03T12:00:00Z") {
  let t = Date.parse(start);
  const sleeps = [];
  return {
    now: () => new Date(t),
    sleep: async (ms) => {
      sleeps.push(ms);
      t += ms;
    },
    advance: (ms) => {
      t += ms;
    },
    elapsed: () => t - Date.parse(start),
    sleeps,
  };
}

function sandbox(t, { apiKey = KEY, foreverdb = {}, ...rest } = {}) {
  const dir = mkdtempSync(join(tmpdir(), "tauracle-foreverdb-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const api = fakeApi();
  const time = fakeTime(rest.start);
  const lines = [];
  const run = (extra = {}) =>
    collect({
      root: join(dir, "forever"),
      config: { foreverdb: { apiKey, ...foreverdb } },
      transport: api.transport,
      now: time.now,
      sleep: time.sleep,
      log: (line) => lines.push(line),
      pageSize: 2,
      ...extra,
    });
  const out = (type) => join(dir, "forever", "out", "foreverdb", `${type}.jsonl`);
  const records = (type) =>
    readFileSync(out(type), "utf8")
      .trim()
      .split("\n")
      .map((l) => JSON.parse(l));
  const record = (type, id) => records(type).find((r) => r.id === id);
  const manifest = () =>
    JSON.parse(readFileSync(join(dir, "forever", "out", "foreverdb", "manifest.json"), "utf8"));
  const state = () =>
    JSON.parse(readFileSync(join(dir, "forever", "state", "foreverdb.json"), "utf8"));
  return { dir, api, time, lines, run, out, records, record, manifest, state };
}

function filesUnder(dir) {
  return readdirSync(dir, { recursive: true })
    .map((f) => join(dir, f))
    .filter((f) => statSync(f).isFile());
}

test("without an API key the CLI prints one skipped line, writes a manifest saying so and exits 0", (t) => {
  const dir = mkdtempSync(join(tmpdir(), "tauracle-foreverdb-cli-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  writeFileSync(join(dir, "config.json"), JSON.stringify({ foreverdb: { apiKey: "" } }));
  const res = spawnSync(
    process.execPath,
    [
      join(root, "tools", "forever", "foreverdb.mjs"),
      "--config",
      join(dir, "config.json"),
      "--out",
      join(dir, "forever"),
    ],
    { encoding: "utf8", timeout: 30000 },
  );
  assert.equal(res.status, 0, res.stderr);
  assert.equal(res.stdout, "skipped source=foreverdb reason=no-api-key\n");
  const manifest = JSON.parse(
    readFileSync(join(dir, "forever", "out", "foreverdb", "manifest.json"), "utf8"),
  );
  assert.equal(manifest.source, "foreverdb");
  assert.deepEqual(manifest.skipped, { reason: "no-api-key" });
  assert.deepEqual(manifest.types, {});
  assert.equal(existsSync(join(dir, "forever", "raw")), false, "no request was made");
});

test("refuses an option it does not have, one without its value, and a --max that is no whole number", (t) => {
  const dir = mkdtempSync(join(tmpdir(), "tauracle-foreverdb-args-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  writeFileSync(join(dir, "config.json"), JSON.stringify({ foreverdb: { apiKey: "" } }));
  const refusal = (...args) => {
    const cli = join(root, "tools", "forever", "foreverdb.mjs");
    const base = ["--dry-run", "--out", dir, "--config", join(dir, "config.json")];
    const res = spawnSync(process.execPath, [cli, ...base, ...args], {
      encoding: "utf8",
      timeout: 30000,
    });
    return `${res.status} ${res.stderr}`;
  };
  assert.match(refusal("--types", "item"), /^1 failed .*code=ERR_PARSE_ARGS_UNKNOWN_OPTION /);
  assert.match(refusal("--config"), /^1 failed .*code=ERR_PARSE_ARGS_INVALID_OPTION_VALUE /);
  for (const max of ["ten", "1.5", ""])
    assert.ok(refusal("--max", max).includes(`reason="--max '${max}' is not a whole number`), max);
  assert.equal(refusal("--max", "0"), "0 ");
});

test("a config with no foreverdb section is the same skip as an empty key", async (t) => {
  const s = sandbox(t);
  const result = await s.run({ config: {} });
  assert.equal(result.skipped, "no-api-key");
  assert.equal(s.api.calls.length, 0);
  assert.deepEqual(s.lines, ["skipped source=foreverdb reason=no-api-key"]);
});

test("list endpoints are paged by limit and offset until the total, 100 rows a page by default", async (t) => {
  const s = sandbox(t);
  await s.run();
  const items = s.api.calls
    .map((c) => new URL(c.url))
    .filter((u) => u.pathname === "/api/v1/items")
    .map((u) => u.search);
  assert.deepEqual(items, ["?limit=2&offset=0", "?limit=2&offset=2", "?limit=2&offset=4"]);
  assert.deepEqual(
    s.records("item").map((r) => r.id),
    [25, 2070, 2589, 6948, 19019],
  );
  assert.equal(s.manifest().types.item.expected, 5);
  assert.equal(s.manifest().types.item.collected, 5);
  assert.equal(s.api.calls.length, FULL_PULL);

  const d = sandbox(t);
  await d.run({ pageSize: undefined });
  const first = d.api.calls.map((c) => new URL(c.url)).find((u) => u.pathname === "/api/v1/items");
  assert.equal(first.search, "?limit=100&offset=0");
});

test("records map to the contract, row field names UNVERIFIED until compared with live answers: vendors sell, dungeon loot, recipes, quest starts and ends, seenInForever", async (t) => {
  const s = sandbox(t);
  await s.run();
  const item = s.record("item", 19019);
  assert.deepEqual(
    { ...item, hash: undefined },
    {
      id: 19019,
      type: "item",
      source: "foreverdb",
      hash: undefined,
      fields: {
        name: "Thunderfury, Blessed Blade of the Windseeker",
        quality: 5,
        itemLevel: 80,
        minLevel: 60,
        slot: 13,
        class: 2,
        subclass: 7,
        extra: { betaEvent: false },
      },
    },
  );
  assert.match(item.hash, /^[0-9a-f]{64}$/);
  const vendor = s.record("npc", 1250).fields;
  assert.deepEqual(
    [vendor.name, vendor.flags, vendor.sells, vendor.spawns, vendor.seenInForever],
    ["Drake Lindgren", ["vendor"], [2070, 4540], [{ uiMapId: 1429, x: 41.6, y: 65.5 }], true],
  );
  assert.deepEqual(s.record("encounter", 1).fields.loot, [{ itemId: 5254, chance: 45.2 }]);
  assert.equal(s.record("encounter", 1).fields.name, "Rethilgore");
  assert.deepEqual(s.record("npc", 3914).fields.loot, [{ itemId: 5254, chance: 45.2 }]);
  assert.deepEqual(s.record("loot", 33).fields.loot, [{ itemId: 1489, chance: 0.02 }]);
  assert.deepEqual(
    s.records("recipe").map((r) => [r.id, r.fields.name]),
    [
      [2329, "Elixir of Lion's Strength"],
      [2330, "Minor Healing Potion"],
    ],
  );
  const quest = s.record("quest", 783).fields;
  assert.deepEqual(
    [quest.faction, quest.seenInForever, quest.starts, quest.ends],
    ["A", true, [{ kind: "npc", id: 823 }], [{ kind: "npc", id: 197 }]],
  );
  assert.equal(s.record("quest", 5).fields.seenInForever, false);
  assert.deepEqual(s.record("quest", 5).fields.ends, [{ kind: "object", id: 2002 }]);
  assert.deepEqual(s.record("npc", 823).fields.spawns, [{ uiMapId: 1429, x: 48.17, y: 42.95 }]);
  assert.equal(s.record("object", 2002).fields.spawns, undefined, "a null location is no spawn");
  assert.deepEqual(
    s.records("npc").map((r) => r.id),
    [197, 240, 823, 1250, 3914, 9002, 90012],
  );
  assert.equal(s.record("talent", 130).fields.name, "Deflection");
  assert.deepEqual(
    s.records("zone").map((r) => r.fields.name),
    ["Durotar", "Elwynn Forest"],
  );
  assert.equal(s.manifest().build, "1.60.1.70790");
});

test("live-shaped rows: a quest start or end is one object with a nested location, a vendor its spot at the top level", async (t) => {
  const s = sandbox(t);
  await s.run();
  const quest = s.record("quest", 9001).fields;
  assert.deepEqual(
    [quest.faction, quest.seenInForever, quest.starts, quest.ends],
    ["H", true, [{ kind: "item", id: 90011 }], [{ kind: "npc", id: 90012 }]],
  );
  assert.equal(quest.extra.chain.previous[0].questId, 9000, "the chain the list carries is kept");
  assert.equal(quest.extra.sources[0].key, "cmangos", "row sources are kept");
  assert.deepEqual(s.record("npc", 90012).fields.spawns, [{ uiMapId: 1440, x: 73.7, y: 61.5 }]);
  const vendor = s.record("npc", 9002).fields;
  assert.deepEqual(
    [vendor.sells, vendor.spawns, vendor.faction],
    [[2488, 2489], [{ uiMapId: 1429, x: 41.6, y: 65.8 }], "A"],
  );
  assert.equal(vendor.extra.sells[0].price, 536, "the full stock with prices is kept");
});

test("bis reads every spec in pve mode, both sides, every 5 levels from 10 to 60 and level 60 easy", async (t) => {
  const s = sandbox(t);
  await s.run();
  const asked = s.api.calls
    .map((c) => new URL(c.url))
    .filter((u) => u.pathname === "/api/v1/bis/warrior-arms")
    .map((u) =>
      [...u.searchParams]
        .filter(([k]) => k !== "limit" && k !== "offset")
        .sort(byCodeUnit)
        .map(([k, v]) => `${k}=${v}`)
        .join("&"),
    )
    .sort(byCodeUnit);
  const wanted = ["a", "h"]
    .flatMap((side) => [
      ...LEVELS.map((level) => `level=${level}&mode=pve&side=${side}`),
      `easy=1&level=60&mode=pve&side=${side}`,
    ])
    .sort();
  assert.deepEqual(asked, wanted);
  const bis = JSON.parse(
    readFileSync(join(s.dir, "forever", "out", "foreverdb", "bis.json"), "utf8"),
  );
  assert.equal(bis.entries.length, 25, "the spec list and 24 answers");
  const easy = bis.entries.find(
    (e) => e.request === "/bis/warrior-arms?easy=1&level=60&mode=pve&side=h",
  );
  assert.deepEqual(
    [easy.data.level, easy.data.hideHardToGet, easy.data.slots[0].best.itemId],
    [60, true, 20521],
  );
  assert.equal(easy.sources[0].key, "att");
});

test("every new answer is kept with its attribution: singles, paged lists, gathering and skinning zones", async (t) => {
  const s = sandbox(t);
  await s.run();
  const doc = (name) =>
    JSON.parse(readFileSync(join(s.dir, "forever", "out", "foreverdb", `${name}.json`), "utf8"));
  for (const name of ["poisons", "disenchant", "merchants-favor", "battlegrounds", "endgame"]) {
    const d = doc(name);
    assert.deepEqual(
      d.entries.map((e) => [e.request, e.data.name]),
      [[`/${name}`, name]],
      name,
    );
  }
  assert.deepEqual(
    doc("builds").entries[0].rows.map((r) => r.id),
    [1, 2, 3],
  );
  assert.equal(doc("builds").entries[0].total, 3);
  assert.equal(doc("buffs-nerfs").entries[0].rows[0].changes[0].after, "80%");
  const gathering = doc("gathering").entries.map((e) => e.request);
  assert.deepEqual(gathering, [
    "/gathering/fishing",
    "/gathering/herbalism",
    "/gathering/mining",
    "/gathering/skinning",
    "/gathering/skinning?zone=1411",
  ]);
  assert.equal(doc("gathering").entries.at(-1).data.beasts[0].npcId, 3098);
  for (const name of ["poisons", "builds", "buffs-nerfs", "gathering", "bis"]) {
    for (const e of doc(name).entries)
      assert.equal(e.attribution, FIXTURE.attribution, `${name} ${e.request}`);
  }
  const bisText = readFileSync(join(s.dir, "forever", "out", "foreverdb", "bis.json"), "utf8");
  assert.deepEqual(s.manifest().docs.bis, {
    entries: 25,
    hash: createHash("sha256").update(bisText).digest("hex"),
  });
  assert.equal(s.manifest().docs.endgame.entries, 1);
});

test("questAnswers serves consensus each collected quest with its start and end spots, and makes no request", async (t) => {
  const s = sandbox(t);
  await s.run();
  const calls = s.api.calls.length;
  const answer = questAnswers(join(s.dir, "forever", "out", "foreverdb"));
  assert.deepEqual(parseForeverDb(answer(783)), {
    seen: true,
    start: { kind: "npc", id: 823, points: [{ uiMapId: 1429, x: 0.4817, y: 0.4295 }] },
    end: { kind: "npc", id: 197, points: [{ uiMapId: 1429, x: 0.4892, y: 0.4161 }] },
  });
  assert.deepEqual(parseForeverDb(answer(5)), {
    seen: false,
    start: { kind: "npc", id: 240, points: [{ uiMapId: 1429, x: 0.421, y: 0.6593 }] },
    end: { kind: "object", id: 2002, points: [] },
  });
  assert.deepEqual(parseForeverDb(answer(9001)).start, { kind: "item", id: 90011, points: [] });
  assert.equal(answer(424242), null, "a quest ForeverDB does not list");
  assert.equal(questAnswers(join(s.dir, "nothing")), null, "no collector output");
  assert.equal(s.api.calls.length, calls);
});

test("questAnswers names an item that starts a quest from the collected items", (t) => {
  const dir = mkdtempSync(join(tmpdir(), "tauracle-fdb-items-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const rec = (type, id, fields) =>
    `${JSON.stringify({ id, type, source: "foreverdb", fields, hash: "h" })}\n`;
  writeFileSync(
    join(dir, "quest.jsonl"),
    rec("quest", 123, {
      seenInForever: true,
      starts: [{ kind: "item", id: 1307 }],
      ends: [{ kind: "npc", id: 240 }],
    }),
  );
  writeFileSync(join(dir, "item.jsonl"), rec("item", 1307, { name: "Gold Pickup Schedule" }));
  assert.deepEqual(parseForeverDb(questAnswers(dir)(123)).start, {
    kind: "item",
    id: 1307,
    name: "Gold Pickup Schedule",
    points: [],
  });
});

test("the same input bytes give the same output bytes", async (t) => {
  const a = sandbox(t);
  const b = sandbox(t, { start: "2026-12-05T01:00:00Z" });
  await a.run();
  await b.run();
  for (const type of ["item", "npc", "quest", "recipe", "encounter"])
    assert.equal(readFileSync(a.out(type), "utf8"), readFileSync(b.out(type), "utf8"), type);
  const doc = (s) => readFileSync(join(s.dir, "forever", "out", "foreverdb", "bis.json"), "utf8");
  assert.equal(doc(a), doc(b));
});

test("requests are spaced to 30 a minute", async (t) => {
  const s = sandbox(t);
  await s.run();
  assert.equal(s.api.calls.length, FULL_PULL);
  assert.equal(s.time.elapsed(), (FULL_PULL - 1) * 2000, "60 s / 30 between request starts");
});

test("the daily cap stops the run cleanly; the next UTC day resumes without repeating a request", async (t) => {
  const s = sandbox(t, { foreverdb: { dailyLimit: 30 }, start: "2026-12-03T20:00:00Z" });
  const first = await s.run();
  assert.equal(first.stopped, "daily-limit");
  assert.equal(s.api.calls.length, 30);
  assert.equal(s.state().usage.requests, 30);
  assert.ok(
    s.lines.some((l) =>
      /^stopped source=foreverdb reason=daily-limit requestsToday=30\/30$/.test(l),
    ),
    s.lines.join("\n"),
  );

  const again = await s.run();
  assert.equal(again.stopped, "daily-limit");
  assert.equal(s.api.calls.length, 30, "the same day makes no more requests");

  s.time.advance(12 * HOUR);
  const resumed = await s.run();
  assert.equal(resumed.stopped, undefined);
  assert.equal(s.api.calls.length, FULL_PULL, "the second day fetches only what the first did not");
  assert.equal(new Set(s.api.calls.map((c) => c.url)).size, FULL_PULL);
  assert.equal(s.records("item").length, 5);
  assert.equal(s.state().usage.requests, FULL_PULL - 30);
});

test("a 429 waits its Retry-After and retries the same page", async (t) => {
  const s = sandbox(t);
  let refused = false;
  s.api.state.reply = (url) => {
    if (!refused && url.includes("/items?")) {
      refused = true;
      return { status: 429, text: '{"error":"rate_limited"}', retryAfter: "7" };
    }
    return null;
  };
  const result = await s.run();
  assert.equal(result.stopped, undefined);
  assert.ok(s.time.sleeps.includes(7000), `sleeps ${s.time.sleeps}`);
  const items = s.api.calls.filter((c) => c.url.includes("/items?limit=2&offset=0"));
  assert.equal(items.length, 2);
  assert.equal(s.records("item").length, 5);
});

test("a 502, 503 or network failure waits with doubling backoff and retries the same page, each try counted", async (t) => {
  const s = sandbox(t);
  const replies = [
    { status: 502, text: "Bad Gateway" },
    { status: 503, text: "Unavailable" },
    { status: 504, text: "Timeout" },
  ];
  let network = true;
  s.api.state.reply = (url) => {
    if (url.includes("/spells?") && replies.length) return replies.shift();
    if (network && url.includes("/zones?")) {
      network = false;
      throw new Error("The operation was aborted due to timeout");
    }
    return null;
  };
  const result = await s.run();
  assert.equal(result.stopped, undefined);
  const waits = s.time.sleeps.filter((ms) => ms > 2000);
  assert.deepEqual(waits, [5000, 10000, 20000, 5000], "spells 5, 10 and 20 s, zones 5 s");
  assert.equal(s.api.calls.filter((c) => c.url.includes("/spells?")).length, 4);
  assert.equal(s.records("spell").length, 2);
  assert.equal(s.records("zone").length, 2);
  assert.equal(
    s.state().usage.requests,
    FULL_PULL + 4,
    "every retry counts against the daily limit",
  );
  assert.deepEqual(s.manifest().types.spell.failed, []);
});

test("a page still failing with 5xx after maxRetries retries is recorded as failed and the pull goes on", async (t) => {
  const s = sandbox(t, { foreverdb: { maxRetries: 2 } });
  s.api.state.reply = (url) => (url.includes("/spells?") ? { status: 500, text: "oops" } : null);
  const result = await s.run();
  assert.equal(result.stopped, undefined);
  assert.equal(
    s.api.calls.filter((c) => c.url.includes("/spells?")).length,
    3,
    "one try and 2 retries",
  );
  assert.deepEqual(s.manifest().types.quest.failed, []);
  assert.equal(s.records("item").length, 5);
  assert.ok(
    s.lines.some((l) =>
      /^failed source=foreverdb path=\/spells\?limit=2&offset=0 code=HTTP_500$/.test(l),
    ),
    s.lines.join("\n"),
  );
});

test("a list that gives no total and stops on a failed page has no expected count and none missing", async (t) => {
  const s = sandbox(t);
  s.api.state.reply = (url) => {
    if (!url.includes("/items?")) return null;
    return url.includes("offset=0")
      ? {
          status: 200,
          text: JSON.stringify({ data: [{ id: 25 }, { id: 2070 }], meta: { next: 2 } }),
        }
      : { status: 404, text: "{}" };
  };
  await s.run();
  const { expected, collected, missingCount, failed } = s.manifest().types.item;
  assert.deepEqual([expected, collected, missingCount, failed.length], [null, 2, 0, 1]);
});

test("a 402 (subscription_required) marks the day spent and stops", async (t) => {
  const s = sandbox(t);
  s.api.state.reply = (url) =>
    url.includes("/spells") ? { status: 402, text: '{"code":"subscription_required"}' } : null;
  const result = await s.run();
  assert.equal(result.stopped, "quota-exhausted");
  assert.equal(s.state().usage.requests, 5000);
});

test("a same-day rerun after a finished run makes no request", async (t) => {
  const s = sandbox(t);
  await s.run();
  const before = readFileSync(s.out("item"), "utf8");
  s.time.advance(2 * HOUR);
  await s.run();
  assert.equal(s.api.calls.length, FULL_PULL);
  assert.equal(readFileSync(s.out("item"), "utf8"), before);
});

test("after the first full pull, changes-seen refreshes only the changed records", async (t) => {
  const s = sandbox(t);
  await s.run();
  s.api.state.lists["/changes-seen"] = [
    { kind: "item", id: 2589, what: "quality", verified: true },
    { kind: "npc", id: 823, what: "level", verified: false },
    ...FIXTURE.lists["/changes-seen"],
  ];
  s.time.advance(2 * DAY);
  const result = await s.run();
  const later = s.api.calls
    .slice(FULL_PULL)
    .map((c) => new URL(c.url))
    .map((u) => u.pathname + u.search);
  assert.deepEqual(later, [
    "/api/v1/meta",
    "/api/v1/changes-seen?limit=2&offset=0",
    "/api/v1/changes-seen?limit=2&offset=2",
    "/api/v1/items/2589",
  ]);
  assert.equal(s.record("item", 2589).fields.quality, 2);
  assert.equal(s.record("item", 25).fields.quality, 1);
  assert.deepEqual(result.changes, { new: 2, refreshed: 1, unrefreshable: 1 });

  s.time.advance(2 * DAY);
  await s.run();
  assert.equal(s.record("item", 2589).fields.quality, 2, "a refresh stays applied on later runs");
});

test("changed vendors are refreshed together by one ids request, and the refresh stays applied", async (t) => {
  const s = sandbox(t);
  await s.run();
  s.api.state.lists["/changes-seen"] = [
    { kind: "vendor", id: 9002, what: "stock", verified: true },
    { kind: "vendor", id: 1250, what: "price", verified: false },
    ...FIXTURE.lists["/changes-seen"],
  ];
  s.api.state.details["/vendors?ids=1250,9002"] = [
    {
      id: 1250,
      name: "Drake Lindgren",
      mapId: 1429,
      x: 41.6,
      y: 65.5,
      sells: [{ itemId: 2070 }, { itemId: 4540 }, { itemId: 4541 }],
    },
    { id: 9002, name: "Synthetic Smith", mapId: 1429, x: 41.6, y: 65.8, sells: [{ itemId: 2488 }] },
  ];
  s.time.advance(2 * DAY);
  const result = await s.run();
  const later = s.api.calls
    .slice(FULL_PULL)
    .map((c) => new URL(c.url))
    .map((u) => decodeURIComponent(u.pathname + u.search));
  assert.deepEqual(later, [
    "/api/v1/meta",
    "/api/v1/changes-seen?limit=2&offset=0",
    "/api/v1/changes-seen?limit=2&offset=2",
    "/api/v1/vendors?ids=1250,9002",
  ]);
  assert.deepEqual(result.changes, { new: 2, refreshed: 2, unrefreshable: 0 });
  assert.deepEqual(s.record("npc", 1250).fields.sells, [2070, 4540, 4541]);
  s.time.advance(2 * DAY);
  await s.run();
  assert.deepEqual(
    s.record("npc", 1250).fields.sells,
    [2070, 4540, 4541],
    "a refresh stays applied on later runs",
  );
});

test("a cache written under the old foreverdb.net host is moved to api.foreverdb.net, so a resumed pull refetches nothing", async (t) => {
  const s = sandbox(t, { foreverdb: { dailyLimit: 30 } });
  await s.run();
  const cache = join(s.dir, "forever", "raw", "foreverdb");
  renameSync(join(cache, "api.foreverdb.net"), join(cache, "foreverdb.net"));
  renameSync(join(cache, ".index", "api.foreverdb.net"), join(cache, ".index", "foreverdb.net"));
  s.time.advance(12 * HOUR);
  await s.run();
  assert.equal(s.api.calls.length, FULL_PULL, "the second day fetches only what the first did not");
  assert.equal(existsSync(join(cache, "foreverdb.net")), false);
  assert.ok(
    s.lines.includes("moved source=foreverdb cache=foreverdb.net to=api.foreverdb.net"),
    s.lines.join("\n"),
  );
});

test("a new build starts a fresh pull, sending the stored ETag so unchanged pages cost a 304", async (t) => {
  const s = sandbox(t);
  const itemsPage = "https://api.foreverdb.net/api/v1/items?limit=2&offset=0";
  s.api.state.etags[itemsPage] = '"items-0-v1"';
  await s.run();
  s.api.state.build = "1.60.1.71000";
  s.time.advance(2 * DAY);
  await s.run();
  const later = s.api.calls.slice(FULL_PULL);
  assert.equal(later.length, FULL_PULL);
  assert.equal(later.find((c) => c.url === itemsPage).headers["If-None-Match"], '"items-0-v1"');
  assert.equal(s.manifest().build, "1.60.1.71000");
  assert.equal(s.records("item").length, 5);
});

test("the API key goes only into the request header, never into logs, state, cache or outputs", async (t) => {
  const s = sandbox(t);
  await s.run();
  s.time.advance(2 * DAY);
  s.api.state.reply = () => ({ status: 401, text: '{"error":"invalid_key"}' });
  const result = await s.run();
  assert.equal(result.stopped, "http-401");
  assert.equal(s.api.calls[0].headers["X-API-Key"], KEY, "the key is sent");
  assert.ok(s.lines.length > 5);
  for (const line of s.lines) assert.ok(!line.includes(KEY), line);
  const files = filesUnder(s.dir);
  assert.ok(files.length > 20, `${files.length} files`);
  for (const f of files) assert.ok(!readFileSync(f, "utf8").includes(KEY), f);
});
