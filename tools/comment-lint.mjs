import { execFileSync } from 'node:child_process';
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { join, relative } from 'node:path';
import { pathToFileURL } from 'node:url';
import { parseArgs } from 'node:util';

const SCAN_ROOTS = ['addon/Tauracle', 'tools', 'tests', '.github/scripts'];
const EXCLUDED_PREFIXES = ['tests/fixtures/', 'node_modules/', '.work/'];
const CODE_EXTENSIONS = new Set(['.lua', '.mjs', '.js']);

const LUA_DIRECTIVE =
  /^--\s*(loads|json|defer|cant-fail-ok|spellchecker|luacheck|stylua|remove-comments-ignore|---@)|^--#?\s*selene:\s*(allow|warn|deny)\(\s*\w+(\s*,\s*\w+)*\s*\)/;
const JS_DIRECTIVE = /\b(biome-ignore|spellchecker:|eslint-disable|@ts-|remove-comments-ignore)\b/;
const URL_RE = /https?:\/\/\S+/;
const LICENSE_RE = /\b(MIT|BSD|GPL(?:-\d+\.\d+)?|CC BY|LICENSE|THIRD-PARTY)\b/;

const SECTION_DIVIDER = /^(?:--|\/\/)\s*-{3,}\s*\S/;
const PROVENANCE_RESIDUE =
  /\b(Owner,\s*20\d{2}-|Owner direction\s+20\d{2}-|audit finding\s+\d+|PLAN Phase\s+\d+|Basis:\s*judgment)\b/;

const MAX_INLINE_BLOCK_LINES = 5;

function collectFiles(root) {
  const out = [];
  const walk = (dir) => {
    if (!existsSync(dir)) return;
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
      const full = join(dir, entry.name);
      const rel = relative(root, full).replaceAll('\\', '/');
      if (EXCLUDED_PREFIXES.some((prefix) => rel.startsWith(prefix))) continue;
      if (entry.isDirectory()) {
        walk(full);
      } else if (entry.isFile()) {
        const dot = entry.name.lastIndexOf('.');
        if (dot >= 0 && CODE_EXTENSIONS.has(entry.name.slice(dot))) out.push(rel);
      }
    }
  };
  for (const sub of SCAN_ROOTS) walk(join(root, sub));
  return out.sort();
}

function parseAddedLines(root, baseRef) {
  const diff = execFileSync(
    'git',
    ['diff', '--unified=0', '--no-color', `${baseRef}...HEAD`, '--', ...SCAN_ROOTS],
    { cwd: root, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 },
  );
  const added = new Map();
  let currentFile = null;
  let lineNo = 0;
  for (const line of diff.split('\n')) {
    if (line.startsWith('+++ b/')) {
      currentFile = line.slice(6);
      continue;
    }
    const hunk = /^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@/.exec(line);
    if (hunk) {
      lineNo = Number(hunk[1]);
      continue;
    }
    if (!currentFile) continue;
    if (line.startsWith('+') && !line.startsWith('+++')) {
      let set = added.get(currentFile);
      if (!set) {
        set = new Set();
        added.set(currentFile, set);
      }
      set.add(lineNo);
      lineNo += 1;
    } else if (!line.startsWith('-')) {
      lineNo += 1;
    }
  }
  return added;
}

/** Lint a single source text and return [{ line, rule, message }]. */
export function lintSource(relPath, text, { addedLines = null } = {}) {
  const isLua = relPath.endsWith('.lua');
  const lines = text.split('\n');
  const findings = [];
  let inOpening = true;
  let inBlock = false;
  let runStart = 0;
  let runLines = [];

  const flushRun = () => {
    if (runLines.length > MAX_INLINE_BLOCK_LINES) {
      const hasAnchor = runLines.some((l) => URL_RE.test(l) || LICENSE_RE.test(l));
      if (!hasAnchor) {
        findings.push({
          line: runStart,
          rule: 'inline-narration-block',
          message: `inline comment block spans ${runLines.length} lines without a URL or license reference`,
        });
      }
    }
    runStart = 0;
    runLines = [];
  };

  for (let i = 0; i < lines.length; i += 1) {
    const lineNo = i + 1;
    const s = lines[i].trim();
    if (!s) {
      flushRun();
      continue;
    }
    if (!isLua && lineNo === 1 && s.startsWith('#!')) {
      continue;
    }

    if (!isLua && inBlock) {
      if (s.includes('*/')) inBlock = false;
      continue;
    }
    if (!isLua && s.startsWith('/*')) {
      flushRun();
      inOpening = false;
      if (!s.includes('*/')) inBlock = true;
      continue;
    }

    const isComment = isLua ? s.startsWith('--') : s.startsWith('//');
    if (!isComment) {
      flushRun();
      inOpening = false;
      continue;
    }

    if (isLua && LUA_DIRECTIVE.test(s)) {
      flushRun();
      continue;
    }
    if (!isLua && JS_DIRECTIVE.test(s)) {
      flushRun();
      continue;
    }
    if (isLua && s.startsWith('---')) {
      flushRun();
      inOpening = false;
      continue;
    }
    if (inOpening) {
      continue;
    }

    if (SECTION_DIVIDER.test(s)) {
      findings.push({
        line: lineNo,
        rule: 'section-divider',
        message: 'remove section-divider banner comment',
      });
    }
    if (PROVENANCE_RESIDUE.test(s)) {
      findings.push({
        line: lineNo,
        rule: 'provenance-residue',
        message: 'remove dated provenance or session-note comment',
      });
    }

    if (addedLines?.has(lineNo) && !URL_RE.test(s) && !LICENSE_RE.test(s)) {
      findings.push({
        line: lineNo,
        rule: 'added-inline-comment',
        message:
          'added inline body comment requires a URL, license notice, directive, or doc comment',
      });
    }

    if (runLines.length === 0) runStart = lineNo;
    runLines.push(s);
  }
  flushRun();
  return findings;
}

/** Lint the repository (or PR added lines when baseRef is provided). */
export function lintRepo(root, { baseRef = null } = {}) {
  const addedMap = baseRef ? parseAddedLines(root, baseRef) : null;
  const files = collectFiles(root);
  const findings = [];
  for (const rel of files) {
    const text = readFileSync(join(root, rel), 'utf8');
    const addedLines = addedMap ? (addedMap.get(rel) ?? new Set()) : null;
    for (const f of lintSource(rel, text, { addedLines })) {
      findings.push({ file: rel, ...f });
    }
  }
  return { filesChecked: files.length, findings };
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) {
  const { values } = parseArgs({
    options: {
      base: { type: 'string' },
      root: { type: 'string', default: process.cwd() },
    },
  });
  const result = lintRepo(values.root, { baseRef: values.base || null });
  for (const f of result.findings) {
    process.stderr.write(`${f.file}:${f.line}: [${f.rule}] ${f.message}\n`);
  }
  process.stdout.write(
    `comment-lint: checked ${result.filesChecked} files, ${result.findings.length} finding(s).\n`,
  );
  if (result.findings.length > 0) process.exitCode = 1;
}
