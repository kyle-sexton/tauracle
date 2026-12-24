import assert from "node:assert/strict";
import { test } from "node:test";

import { proposeRepair, publish } from "../tools/refresh-main.mjs";
import { alert, reviewHolds } from "../tools/refresh-run.mjs";

const PULL = "https://github.example/pull/9";
const REPO = ["--repo", "kyle-sexton/tauracle"];
const LIST = (label) =>
  ["issue", "list", "--label", label].concat(
    ["--state", "open", "--json", "number", "--limit", "1"],
    REPO,
  );
const LABEL = (name, color, description) =>
  ["label", "create", name].concat(["--color", color, "--description", description, "--force"]);

/** A stub `run` answering `gh issue list` with `list`, and what it recorded. */
function issues(list, code = 0) {
  const [calls, logged] = [[], []];
  const run = async (_file, args) => {
    calls.push(args);
    if (args[1] === "list") return { code, stdout: list, stderr: code ? "boom\nlast" : "" };
    return { code: 0, stdout: "https://github.example/issues/5\n", stderr: "" };
  };
  const log = (step, detail) => logged.push(`${step} ${detail}`);
  return { calls, logged, deps: { run, repo: "/r", log, date: "2026-12-04" } };
}

test("the alert and the hold review open their issue with their own label, title and body", async () => {
  const a = issues("[]");
  await alert({ ...a.deps, ok: false });
  const h = issues("[]");
  await reviewHolds({ ...h.deps, keys: ["Alliance route|x"] });
  const alertText = a.calls[2]?.[a.calls[2].indexOf("--body") + 1];
  const holdText = h.calls[2]?.[h.calls[2].indexOf("--body") + 1];
  assert.match(alertText, /of 2026-12-04 needs attention/);
  assert.match(holdText, /\n- Alliance: `route\|x`\n/);
  assert.deepEqual(a.calls, [
    LIST("nightly-refresh"),
    [
      ...LABEL("nightly-refresh", "D93F0B", "A nightly refresh run failed or held its outputs"),
      ...REPO,
    ],
    ["issue", "create", "--title", "Fix the failing nightly refresh", "--label"].concat(
      ["nightly-refresh", "--label", "bug", "--body", alertText],
      REPO,
    ),
  ]);
  assert.deepEqual(h.calls, [
    LIST("threat-hold-review"),
    [
      ...LABEL(
        "threat-hold-review",
        "FBCA04",
        "Threat holds new nightly data added to the route audit",
      ),
      ...REPO,
    ],
    ["issue", "create", "--title", "Review the threat holds new data added", "--label"].concat(
      ["threat-hold-review", "--body", holdText],
      REPO,
    ),
  ]);
  assert.deepEqual(
    [a.logged, h.logged],
    [
      ["alert opened https://github.example/issues/5"],
      ["holds opened https://github.example/issues/5"],
    ],
  );
});

test("the alert and the hold review comment on an open issue, and stop when gh fails or prints no JSON", async () => {
  const said = [];
  for (const [list, code] of [
    ['[{"number":41}]', 0],
    ["", 1],
    ["no json", 0],
  ]) {
    const a = issues(list, code);
    await alert({ ...a.deps, ok: false });
    const h = issues(list, code);
    await reviewHolds({ ...h.deps, keys: [] });
    said.push([...a.logged, ...h.logged, a.calls.length, h.calls.length, a.calls[1]?.[1]]);
  }
  assert.deepEqual(said, [
    ["alert commented on #41", "holds commented on #41", 2, 2, "comment"],
    [
      "alert failed: gh issue list exit=1 last",
      "holds failed: gh issue list exit=1 last",
      1,
      1,
      undefined,
    ],
    [
      "alert failed: gh issue list printed no JSON",
      "holds failed: gh issue list printed no JSON",
      1,
      1,
      undefined,
    ],
  ]);
});

const pulls = (created) => {
  const calls = [];
  const gh = async (args) => {
    calls.push(args);
    const out = { "pr create": created, "run list": "7\n", "run view": "failure s\n" };
    return { code: 0, stderr: "", stdout: out[args.slice(0, 2).join(" ")] ?? "" };
  };
  return { calls, deps: { gh, log: () => {}, sleep: async () => {}, base: "main", sha: "s" } };
};

test("a repair pull request is labeled, then marked for review when its checks do not pass", async () => {
  const p = pulls(`made\n${PULL}\n`);
  const got = await proposeRepair({ ...p.deps, branch: "b", title: "T", body: "B" });
  assert.deepEqual(got, {
    url: PULL,
    merged: false,
    why: "the checks did not pass",
    labeled: true,
    labelCode: 0,
  });
  const made = p.calls.filter((c) => c[1] === "create");
  assert.deepEqual(made, [
    LABEL(
      "nightly-repair",
      "5319E7",
      "A nightly repair of code the run merges itself once it is judged sound and the checks pass",
    ),
    ["pr", "create", "--base", "main", "--head", "b"].concat(
      ["--label", "nightly-repair"],
      ["--title", "T", "--body", "B"],
    ),
    LABEL(
      "needs-review",
      "FBCA04",
      "A nightly repair the run could not merge, which a person reviews and merges",
    ),
  ]);
});

test("a data pull request is labeled, and its branch goes again when gh prints no address", async () => {
  const p = pulls("no pull request today\n");
  const ran = [];
  const git = async (args) => {
    ran.push(args.join(" "));
    const raw = args.includes("--raw") ? ":1 100644 a b M\0data/x.json\0" : "data/x.json\n";
    return { code: 0, stderr: "", stdout: args[0] === "rev-list" ? "1\n" : raw };
  };
  const got = await publish({
    ...p.deps,
    git,
    branch: "refresh/b",
    date: "2026-12-04",
    dataPaths: ["data"],
  });
  assert.equal(got.outcome, "held");
  assert.equal(
    got.why,
    "no pull request for refresh/b (exit=0) no pull request today; its branch on origin is deleted (exit=0)",
  );
  assert.equal(ran.at(-1), "push origin --delete refresh/b");
  const made = p.calls.filter((c) => c[1] === "create");
  assert.deepEqual(
    [made[0], made[1].slice(0, -1)],
    [
      LABEL("nightly-data", "0E8A16", "Data a nightly refresh run puts on main by itself"),
      ["pr", "create", "--base", "main", "--head", "refresh/b", "--label", "nightly-data"].concat([
        "--title",
        "chore(refresh): nightly refresh 2026-12-04",
        "--body",
      ]),
    ],
  );
});
