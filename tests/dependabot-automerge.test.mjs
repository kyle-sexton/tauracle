import assert from 'node:assert/strict';
import { test } from 'node:test';
import { evaluateDependabotUpdate } from '../.github/scripts/dependabot-automerge.mjs';

test('trusted platform and ecosystem non-major updates qualify for auto-merge', () => {
  for (const input of [
    {
      packageEcosystem: 'github_actions',
      updateType: 'version-update:semver-minor',
      dependencyNames: 'actions/checkout, actions/setup-node',
    },
    {
      packageEcosystem: 'github-actions',
      updateType: 'version-update:semver-minor',
      dependencyNames: 'actions/checkout, actions/setup-node',
    },
    {
      packageEcosystem: 'github_actions',
      updateType: 'version-update:semver-patch',
      dependencyNames: 'dependabot/fetch-metadata',
    },
    {
      packageEcosystem: 'github_actions',
      updateType: 'version-update:semver-minor',
      dependencyNames: 'anthropics/claude-code-action',
    },
    {
      packageEcosystem: 'npm_and_yarn',
      updateType: 'version-update:semver-patch',
      dependencyNames: '@biomejs/biome',
    },
    {
      packageEcosystem: 'npm',
      updateType: 'version-update:semver-patch',
      dependencyNames: '@biomejs/biome',
    },
  ]) {
    assert.equal(evaluateDependabotUpdate(input).eligible, true, JSON.stringify(input));
  }
});

test('wasmoon, community packages, mixed groups, and major updates stay for review', () => {
  for (const input of [
    {
      packageEcosystem: 'npm_and_yarn',
      updateType: 'version-update:semver-patch',
      dependencyNames: 'wasmoon',
    },
    {
      packageEcosystem: 'npm',
      updateType: 'version-update:semver-patch',
      dependencyNames: 'wasmoon',
    },
    {
      packageEcosystem: 'npm_and_yarn',
      updateType: 'version-update:semver-minor',
      dependencyNames: '@biomejs/biome, wasmoon',
    },
    {
      packageEcosystem: 'github_actions',
      updateType: 'version-update:semver-major',
      dependencyNames: 'actions/checkout',
    },
    {
      packageEcosystem: 'github_actions',
      updateType: 'version-update:semver-patch',
      dependencyNames: 'unknown-org/some-action',
    },
    {
      packageEcosystem: 'pip',
      updateType: 'version-update:semver-patch',
      dependencyNames: 'requests',
    },
    {
      packageEcosystem: 'npm_and_yarn',
      updateType: 'version-update:semver-patch',
      dependencyNames: '',
    },
  ]) {
    assert.equal(evaluateDependabotUpdate(input).eligible, false, JSON.stringify(input));
  }
});
