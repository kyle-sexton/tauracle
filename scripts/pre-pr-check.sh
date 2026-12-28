#!/usr/bin/env bash
set -euo pipefail
shopt -s inherit_errexit

readonly SHELL_PATHSPEC='*.sh'
readonly MODULE_PATHSPEC='*.mjs'
readonly JSON_PATHSPEC='*.json'
readonly POWERSHELL_PATHSPEC='*.ps1'
readonly SYNTAX_CHECK_JOBS=4
readonly DEPENDENCY_FREE_TESTS=(
	tests/addon-globals.test.mjs
	tests/config.test.mjs
	tests/fixture-license.test.mjs
	tests/link.test.mjs
)

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

skip() {
	echo "SKIP: $1" >&2
}

list_tracked() {
	local files
	files="$(git ls-files "$1")"
	if [[ -z "$files" ]]; then
		echo "pre-pr-check: git ls-files returned no files for $1" >&2
		return 1
	fi
	printf '%s\n' "$files"
}

check_shell_syntax() {
	local files f
	files="$(list_tracked "$SHELL_PATHSPEC")"
	while IFS= read -r f; do
		if [[ -f "$f" ]]; then
			bash -n "$f"
		fi
	done <<<"$files"
}

check_module_syntax() {
	local files f
	local -a modules=()
	files="$(list_tracked "$MODULE_PATHSPEC")"
	while IFS= read -r f; do
		if [[ -f "$f" ]]; then
			modules+=("$f")
		fi
	done <<<"$files"
	printf '%s\0' "${modules[@]}" | xargs -0 -n 1 -P "$SYNTAX_CHECK_JOBS" node --check
}

check_json_syntax() {
	node -e '
const { execFileSync } = require("node:child_process");
const fs = require("node:fs");
const files = execFileSync("git", ["ls-files", "-z", process.argv[1]], { encoding: "utf8" })
  .split("\0")
  .filter(Boolean);
for (const file of files) {
  if (!fs.existsSync(file)) continue;
  try {
    JSON.parse(fs.readFileSync(file, "utf8"));
  } catch (error) {
    console.error("pre-pr-check: invalid JSON in " + file + ": " + error.message);
    process.exitCode = 1;
  }
}
' "$JSON_PATHSPEC"
}

check_powershell_syntax() {
	local files f parse_command
	if ! command -v pwsh >/dev/null 2>&1; then
		skip "pwsh unavailable; PowerShell syntax check skipped (CI analyzes these files)"
		return 0
	fi
	parse_command="$(
		cat <<'POWERSHELL'
$parseErrors = $null
$path = (Resolve-Path -LiteralPath $env:POWERSHELL_FILE).Path
[void][System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$parseErrors)
foreach ($parseError in $parseErrors) {
  [Console]::Error.WriteLine("pre-pr-check: $($env:POWERSHELL_FILE):$($parseError.Extent.StartLineNumber): $($parseError.Message)")
}
if ($parseErrors.Count -gt 0) { exit 1 }
POWERSHELL
	)"
	files="$(list_tracked "$POWERSHELL_PATHSPEC")"
	while IFS= read -r f; do
		if [[ -f "$f" ]]; then
			POWERSHELL_FILE="$f" pwsh -NoProfile -NonInteractive -Command "$parse_command" </dev/null
		fi
	done <<<"$files"
}

scan_addon() {
	if [[ -d node_modules/luaparse ]]; then
		node --test tests/addon-scan.test.mjs
		node tools/addon-scan.mjs
	else
		skip "node_modules unavailable; addon scan skipped (CI runs it)"
	fi
}

check_shell_syntax
check_module_syntax
check_json_syntax
check_powershell_syntax
node --test "${DEPENDENCY_FREE_TESTS[@]}"
scan_addon
skip "full Node and Lua suite not run here; use npm test (CI runs it)"
