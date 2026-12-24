import assert from "node:assert/strict";
import { chmodSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { commitTree } from "../tools/commit-tree.mjs";
import { runProcess } from "../tools/process.mjs";
import { tempDir } from "./temp-dir.mjs";

for (const key of Object.keys(process.env)) if (key.startsWith("GIT_")) delete process.env[key];

const SIGNER = `#!/bin/sh
cat >/dev/null
echo "[GNUPG:] SIG_CREATED " >&2
printf '%s\\n' '-----BEGIN PGP SIGNATURE-----' '' 'fake' '-----END PGP SIGNATURE-----'
`;

async function commitWith(t, signs) {
  const dir = tempDir(t, "commit-tree-");
  const signer = join(dir, "signer.sh");
  writeFileSync(signer, SIGNER);
  chmodSync(signer, 0o755);
  const git = (args) => runProcess("git", ["-C", dir, ...args]);
  await git(["init", "-q", "-b", "main"]);
  for (const [key, value] of [
    ["user.name", "Nightly"],
    ["user.email", "nightly@users.noreply.github.com"],
    ["gpg.format", "openpgp"],
    ["gpg.program", signer.replaceAll("\\", "/")],
    ["commit.gpgsign", "false"],
  ])
    await git(["config", key, value]);
  await git(["commit", "-q", "--allow-empty", "-m", "first"]);
  await git(["config", "commit.gpgsign", signs]);
  const tree = (await git(["rev-parse", "HEAD^{tree}"])).stdout.trim();
  const made = await commitTree(git, tree, "main", ["chore: nightly work", "Second part"]);
  assert.equal(made.code, 0, made.stderr);
  return (await git(["cat-file", "commit", made.stdout.trim()])).stdout;
}

test("a nightly commit is signed where git signs commits", async (t) => {
  const commit = await commitWith(t, "true");
  assert.match(commit, /^gpgsig -----BEGIN PGP SIGNATURE-----$/m);
  assert.match(commit, /\n\nchore: nightly work\n\nSecond part\n$/);
});

test("a nightly commit is not signed where git does not sign commits", async (t) => {
  assert.doesNotMatch(await commitWith(t, "false"), /^gpgsig/m);
});
