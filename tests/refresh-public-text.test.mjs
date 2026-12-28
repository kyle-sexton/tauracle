import assert from "node:assert/strict";
import { test } from "node:test";

import { ALERT_BODY_MAX, alertBody } from "../tools/refresh/alert-fallback.mjs";
import { publicText, scrubPaths } from "../tools/refresh/public-text.mjs";
import { alert } from "../tools/refresh-run.mjs";

test("no account, character or game folder name reaches an issue, in a path with spaces and either slash", () => {
  const save =
    "C:/Program Files (x86)/World of Warcraft/_forever_/WTF/Account/12345678#1/91/Some-Char/SavedVariables/Tauracle.lua";
  for (const path of [
    save,
    save.replaceAll("/", "\\"),
    save.replaceAll("/", "\\\\"),
    `D:/Own Games/WoW/${save.slice(save.indexOf("WTF"))}`,
  ]) {
    const out = scrubPaths(
      `Error: no macros-cache.txt beside ${path}\n  path: '${path}' }\nnext line`,
      "D:/r/tauracle",
    );
    for (const secret of ["12345678", "Some-Char", "Program", "Warcraft", "_forever_"])
      assert.ok(!out.includes(secret), `${secret} in ${out}`);
    assert.match(out, /^Error: no macros-cache\.txt beside .*\n {2}path: '.*' }\nnext line$/);
  }
  assert.equal(
    scrubPaths(
      "missing C:\\Program Files (x86)\\World of Warcraft\\_forever_\\Interface\\AddOns\\Pawn",
      "D:/r/tauracle",
    ),
    "missing <path>",
  );
});

const CANARY = "canary".repeat(4);
const [HOME, USERS] = ["home", "Users"];

test("no secret reaches public text: headers, tokens, signed addresses, logins and settings", () => {
  for (const line of [
    `Authorization: token ${CANARY}`,
    `"authorization": "Basic ${CANARY}"`,
    `curl -H 'X-Api-Key: ${CANARY}'`,
    `sent Bearer ${CANARY} to the host`,
    ...["ghp", "gho", "ghu", "ghs", "ghr", "github_pat"].map((kind) => `with ${kind}_${CANARY}`),
    `with ${"sk-"}ant-${CANARY}`,
    `with ${"sk-"}${CANARY}`,
    `with ${"fc-"}${CANARY}`,
    ...["token", "key", "api_key", "sig", "signature", "auth", "secret", "X-Amz-Signature"].map(
      (name) => `GET https://a.example/x?page=2&${name}=${CANARY}&z=1 failed`,
    ),
    `clone https://someone:${CANARY}@a.example/x.git`,
    `SOME_TOKEN=${CANARY}`,
    `{"api_key": "${CANARY}"}`,
  ]) {
    const out = publicText(`before\n${line}\nafter`, "/r/t");
    assert.ok(!out.includes("canary"), out);
    assert.match(out, /<redacted>/);
    assert.match(out, /^before\n.*\nafter$/);
  }
  const plain = "task-force of disk-usage-high at https://a.example/x?page=2: 3 tokens, risk-free";
  assert.equal(publicText(plain, "/r/t"), plain);
});

test("no home folder or drive path reaches public text, with spaces, quotes and either slash", () => {
  for (const path of [
    `/${HOME}/canary/w/x.mjs`,
    `/${USERS}/canary/w/x.mjs`,
    `/${USERS}/Can Ary/My Canary/x y.mjs`,
    `/mnt/c/${USERS}/Can Ary/canary.json`,
    `/${HOME}/canary`,
    `C:\\${USERS}\\Can Ary\\App Data\\canary file.log`,
    `C:\\\\${USERS}\\\\Can Ary\\\\canary.log`,
    `C:/${USERS}/Can Ary`,
    "D:\\Own Games\\canary\\x.lua",
  ])
    for (const [before, after] of [
      ["read ", ""],
      ["at f (", ":12:5)"],
      ["open '", "' failed"],
      ['open "', '" failed'],
      ["file://", ":3"],
    ]) {
      const out = publicText(`${before}${path}${after}`, "/r/t");
      assert.equal(out, `${before}<path>${after}`);
    }
  assert.equal(
    publicText("/r/t/tests/a.test.mjs:3 and https://a.example/home/x/y", "/r/t"),
    "./tests/a.test.mjs:3 and https://a.example/home/x/y",
  );
});

const issueBody = (given) =>
  alertBody({
    date: "2026-12-04",
    steps: ["test"],
    tests: [],
    held: [],
    logTail: [],
    scrub: (text) => publicText(text, "/r/t"),
    ...given,
  });

test("both log parts of the issue are cleaned, and no line in them ends its code block", () => {
  const bad = ["```", "@someone ````md", `Bearer ${CANARY}`, `/${HOME}/canary/x.mjs`];
  const body = issueBody({ failedLines: bad, logTail: bad, notes: ["see ```js"] });
  assert.ok(!body.includes("canary"), body);
  assert.deepEqual(body.match(/`{3,}.*/g), ["```text", "```", "```text", "```"]);
});

test("the issue body stays under its limit, says where it is cut, and keeps its head, the first failure and the last log line", () => {
  const long = (name) => Array.from({ length: 400 }, (_, i) => `${name} ${i} ${"x".repeat(200)}`);
  const body = issueBody({
    failedLines: long("early"),
    logTail: [...long("tail"), "y".repeat(50000), "the last line"],
    notes: long("note"),
    tests: long("test"),
  });
  assert.ok(body.length <= ALERT_BODY_MAX, String(body.length));
  assert.match(body, /\*\*Failed steps:\*\* test\n/);
  assert.match(body, /```text\nearly 0 /);
  assert.match(body, /```text\n\.\.\. \(truncated\)\n/);
  assert.match(body, /y\.\.\. \(truncated\)\nthe last line\n```$/);
  assert.equal(body.match(/^```/gm).length, 4);
  assert.equal(body.match(/^\.\.\. \(truncated\)$/gm).length, 3);
  assert.doesNotMatch(issueBody({ logTail: ["short"] }), /truncated/);
});

const MARK = "REVIEW_CANARY";
const REPO = "D:\\r\\tauracle";
const FILE = "settings.json";

async function publishedBody(text) {
  const bodies = [];
  await alert({
    run: async (_file, args) => {
      if (args.includes("--body")) bodies.push(args[args.indexOf("--body") + 1]);
      return { code: 0, stdout: args[1] === "list" ? "[]" : "", stderr: "" };
    },
    repo: REPO,
    log: () => {},
    ok: false,
    date: "2026-12-04",
    steps: ["test"],
    tests: [text],
    notes: [text],
    failedLines: [`  ${text}`],
    logTail: [`  ${text}`, "  the next line"],
    notifyFallback: () => {},
    clearFallback: () => {},
  });
  assert.equal(bodies.length, 1);
  return bodies[0];
}

for (const [given, published] of [
  [`api_key: ${MARK}`, "api_key: <redacted>"],
  [`token: ${MARK}`, "token: <redacted>"],
  [`secret=${MARK}`, "secret=<redacted>"],
  [`password: two ${MARK}`, "password: <redacted>"],
  [`clientSecret = two, ${MARK}`, "clientSecret = <redacted>"],
  [`aws_secret_access_key=a/${MARK}`, "aws_secret_access_key=<redacted>"],
  [`"tokens": ["one", "${MARK}"]`, '"tokens": <redacted>'],
  [`{"password":"two ${MARK}","port":1}`, '{"password":"<redacted>","port":1}'],
  [`{"password":"a \\" ${MARK}","port":1}`, '{"password":"<redacted>","port":1}'],
  [`{\\"password\\":\\"two ${MARK}\\"}`, '{\\"password\\":<redacted>'],
  [`{ private_key: 'two ${MARK}', port: 1 }`, "{ private_key: '<redacted>', port: 1 }"],
  [`passwd: 'it''s ${MARK}'`, "passwd: '<redacted>'"],
  [`password: 'C:\\', token: '${MARK}'`, "password: <redacted>"],
  [`password: "cut off ${MARK}`, "password: <redacted>"],
  [`login --password two ${MARK}`, "login --password <redacted>"],
  [`Cookie: a=b; c=${MARK}`, "Cookie: <redacted>"],
  [`clone https://user:${MARK}@host.example/x`, "clone https://<redacted>@host.example/x"],
  [`clone https://${MARK}@host.example/x`, "clone https://<redacted>@host.example/x"],
  [`clone https://user:a/${MARK}@host.example/x`, "clone https://<redacted>@host.example/x"],
  [`open C:\\${USERS}\\Demo\\Project ${MARK}`, "open <path>"],
  [`open C:\\${USERS}\\Demo\\v1.2 ${MARK}`, "open <path>"],
  [`open C:\\${USERS}\\Demo, ${MARK}\\x`, "open <path>"],
  [`open C:\\${USERS}\\O'${MARK}\\x`, "open <path>"],
  [`open 'C:\\${USERS}\\O'${MARK}\\x' failed`, "open '<path>' failed"],
  [`at f (C:\\Program Files (x86)\\${MARK}\\x.mjs:1:2)`, "at f (<path>:1:2)"],
  [`copy C:\\${USERS}\\a.log D:\\${MARK}\\b.log`, "copy <path> <path>"],
  [`said "a\\nC:\\\\${USERS}\\\\${MARK}"`, 'said "a\\n<path>"'],
  [`open ${REPO} ${MARK}\\x`, "open <path>"],
  [`open ${REPO}\\tests\\a.mjs:3`, "open .\\tests\\a.mjs:3"],
  [`open \\\\server\\Demo\\${MARK}\\${FILE}`, "open <path>"],
  [`open \\\\server\\My Demo\\Project ${MARK}`, "open <path>"],
  [`{"at":"\\\\\\\\server\\\\Demo\\\\${MARK}"}`, '{"at":"<path>"}'],
  [`open \\\\?\\UNC\\server\\${MARK}\\x`, "open <path>"],
  [`open //server/Demo/${MARK}/${FILE}`, "open <path>"],
  [`open file://server/Demo/${MARK}/${FILE}`, "open file:<path>"],
  [`open /c/${USERS}/Demo/Project ${MARK}`, "open <path>"],
])
  test(`the published issue says ${JSON.stringify(published)} for ${JSON.stringify(given)}`, async () => {
    const body = await publishedBody(given);
    assert.ok(!body.includes(MARK), body);
    assert.equal(body.split(`\n  ${published}\n`).length, 3, body);
    assert.match(body, /\n {2}the next line\n/);
  });

test("a private key block is not published", async () => {
  const kind = ["PRIVATE", "KEY"].join(" ");
  const body = await publishedBody(`x\n-----BEGIN ${kind}-----\n${MARK}\n-----END ${kind}-----\ny`);
  assert.ok(!body.includes(MARK), body);
  assert.match(body, /x\n<redacted>\ny/);
});

test("text without a secret or a private path is published as it is", () => {
  for (const plain of [
    "clone https://a.example:8080/home/x/y?page=2",
    "3 tokens read; basic attention; the key point: none",
    "at f (./tools/route.mjs:12:5)",
    "  +   'git status --porcelain'",
    "hold data/overrides committed on refresh/2026-12-04-data; main keeps its last tested outputs",
  ])
    assert.equal(publicText(plain, REPO), plain);
});
