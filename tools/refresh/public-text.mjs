const REDACTED = "<redacted>";
const SECRETS = [
  [
    /\b((?:proxy-)?authorization|x-api-key|(?:set-)?cookie)(["']?[ \t]*[:=][ \t]*)[^\r\n]+/gi,
    `$1$2${REDACTED}`,
  ],
  [/\b(bearer)[ \t]+[\w.~+/=-]{6,}/gi, `$1 ${REDACTED}`],
  [/(?<![A-Za-z0-9])(?:gh[pousr]_|github_pat_|sk-|fc-)[\w-]{6,}/g, REDACTED],
  [/(\bhttps?:\/\/)[^\s/@:]+:[^\s/@]+@/gi, `$1${REDACTED}@`],
  [
    /([?&#;][\w.-]{0,64}(?:token|key|sig|signature|auth|secret|password|credential))=[^\s&#"'`<>)]+/gi,
    `$1=${REDACTED}`,
  ],
  [
    /\b([\w-]{0,64}(?:token|secret|password|passwd|api_?key|credential))(["'][ \t]*:[ \t]*["']|=["']?)[^\s"'&<>]+/gi,
    `$1$2${REDACTED}`,
  ],
];

const HOME = String.raw`(?:(?<![\w.])\/(?:mnt\/[a-z]\/)?(?:home|Users)[\\/]+|(?<![\w.])\/root\/)`;
const DRIVE = String.raw`\b[A-Za-z]:[\\/]+`;
const FOLDERS = String.raw`(?:(?:[^\\/:'"\x60\r\n ]| (?!\.{0,2}[\\/]))*[\\/])*`;
const LAST_NAME = String.raw`(?:[^\\/:'"\x60\r\n]*?\.\w+(?![\w.])|[^\s:'"\x60)]*)`;
const USERS_LAST = String.raw`(?:${DRIVE}Users[\\/]+|${HOME})[^\\/:'"\x60\r\n()]+(?=$|[:'"\x60\r\n()])`;
const PRIVATE_PATHS = [
  [new RegExp(String.raw`(["'\x60])(?:${DRIVE}|${HOME})(?:(?!\1)[^\r\n])*\1`, "g"), "$1<path>$1"],
  [new RegExp(USERS_LAST, "g"), "<path>"],
  [new RegExp(`(?:${DRIVE}|${HOME})${FOLDERS}${LAST_NAME}`, "g"), "<path>"],
];

const replaceAll = (text, rules) => rules.reduce((out, [from, to]) => out.replace(from, to), text);

export function scrubPaths(text, repo) {
  let out = text;
  for (const r of new Set([repo, repo.replaceAll("\\", "/"), repo.replaceAll("/", "\\")]))
    out = out.split(r).join(".");
  return replaceAll(
    out
      .replace(/file:\/\/\/(?=\.)/g, "")
      .replace(/WTF[\\/]+Account[\\/]+[^'"`\r\n]*/g, "WTF/Account/<account>"),
    PRIVATE_PATHS,
  );
}

export const publicText = (text, repo) => scrubPaths(replaceAll(text, SECRETS), repo);
