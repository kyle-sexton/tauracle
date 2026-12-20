import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { appendFileSync, chmodSync, mkdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const TOOLS = {
  typos: {
    binary: 'typos',
    archiveMember: './typos',
    url: 'https://github.com/crate-ci/typos/releases/download/v1.53.0/typos-v1.53.0-x86_64-unknown-linux-musl.tar.gz',
    sha256: 'e9f7ad767336661a22b4977e929bdb8fef3d3d1ddb630e0cace651058e762681',
  },
  actionlint: {
    binary: 'actionlint',
    archiveMember: 'actionlint',
    url: 'https://github.com/kjanat/actionlint/releases/download/v1.17.0/actionlint_1.17.0_linux_amd64.tar.gz',
    sha256: '620abd485a12b6ab1125b844a876414e1d5bd2af8a3125b27f82b01d0d9d6e5a',
  },
};

const name = process.argv[2];
const spec = TOOLS[name];
if (!spec) {
  throw new Error(
    `unknown tool: ${name ?? '(missing)'}; expected one of ${Object.keys(TOOLS).join(', ')}`,
  );
}

const destDir = join(process.env.RUNNER_TEMP || '/tmp', 'ci-tools', name);
mkdirSync(destDir, { recursive: true });
const archive = join(destDir, `${name}.tar.gz`);

const response = await fetch(spec.url);
if (!response.ok) {
  throw new Error(`download failed for ${name}: HTTP ${response.status}`);
}
const bytes = Buffer.from(await response.arrayBuffer());
const actual = createHash('sha256').update(bytes).digest('hex');
if (actual !== spec.sha256) {
  throw new Error(`SHA-256 mismatch for ${name}: expected ${spec.sha256}, got ${actual}`);
}

writeFileSync(archive, bytes);
execFileSync('tar', ['-xzf', archive, '-C', destDir, spec.archiveMember]);
chmodSync(join(destDir, spec.binary), 0o755);

if (process.env.GITHUB_PATH) {
  appendFileSync(process.env.GITHUB_PATH, `${destDir}\n`);
}
process.stdout.write(`installed ${name} into ${destDir} (sha256 verified)\n`);
