import { appendFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

const AUTO_UPDATE_TYPES = new Set(['version-update:semver-patch', 'version-update:semver-minor']);

const ECOSYSTEM_ALIASES = {
  'github-actions': 'github-actions',
  github_actions: 'github-actions',
  npm: 'npm',
  npm_and_yarn: 'npm',
};

export const TRUSTED_PATTERNS = {
  'github-actions': [
    'actions/*',
    'github/*',
    'dependabot/*',
    'anthropics/*',
    'astral-sh/*',
    'docker/*',
    'pulumi/*',
    'tailscale/*',
  ],
  npm: ['@anthropic-ai/*', '@types/*', 'typescript', '@biomejs/*'],
};

const matchesPattern = (name, pattern) => {
  if (pattern.endsWith('*')) {
    return name.startsWith(pattern.slice(0, -1));
  }
  return name === pattern;
};

/** Evaluates Dependabot metadata inputs and returns { eligible, reason }. */
export function evaluateDependabotUpdate({ packageEcosystem, updateType, dependencyNames }) {
  const ecosystem = ECOSYSTEM_ALIASES[packageEcosystem];
  const patterns = ecosystem ? TRUSTED_PATTERNS[ecosystem] : undefined;
  if (!patterns) {
    return {
      eligible: false,
      reason: `ecosystem ${packageEcosystem || '(empty)'} requires review`,
    };
  }
  if (!AUTO_UPDATE_TYPES.has(updateType)) {
    return { eligible: false, reason: `update type ${updateType || '(empty)'} requires review` };
  }
  const names = String(dependencyNames ?? '')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);
  if (names.length === 0) {
    return { eligible: false, reason: 'no dependency names provided' };
  }
  const untrusted = names.filter((name) => !patterns.some((p) => matchesPattern(name, p)));
  if (untrusted.length > 0) {
    return {
      eligible: false,
      reason: `untrusted or community dependencies require review: ${untrusted.join(', ')}`,
    };
  }
  return {
    eligible: true,
    reason: `trusted ${ecosystem} ${updateType}: ${names.join(', ')}`,
  };
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) {
  const result = evaluateDependabotUpdate({
    packageEcosystem: process.env.PACKAGE_ECOSYSTEM ?? '',
    updateType: process.env.UPDATE_TYPE ?? '',
    dependencyNames: process.env.DEPENDENCY_NAMES ?? '',
  });
  const outputFile = process.env.GITHUB_OUTPUT;
  if (outputFile) {
    appendFileSync(outputFile, `eligible=${result.eligible}\n`);
  }
  process.stdout.write(`${result.eligible ? 'auto-merge' : 'review'}: ${result.reason}\n`);
}
