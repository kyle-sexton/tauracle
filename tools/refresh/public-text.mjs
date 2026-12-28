const REDACTED = "<redacted>";
const SECRET_NAME = String.raw`(?:pass(?:word|wd|phrase)|secret|token|(?:api|access|private)[ _-]?key|credential|authorization|cookie)[\w-]{0,64}`;
const SET_TO = String.raw`\\*["'\x60]?[ \t]*[:=]+>?[ \t]*`;
const NOT_DONE = String.raw`(?!["'\x60]?${REDACTED})`;
const REST_OF_LINE = String.raw`${NOT_DONE}[^\s][^\r\n]*`;
const SECRETS = [
  [/-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z ]*PRIVATE KEY-----|$)/g, REDACTED],
  [/(\b[a-z][a-z\d+.-]{0,30}:\/\/)(?:[^\s/?#]+|[^\s/:@]+:\S+)@/gi, `$1${REDACTED}@`],
  [
    /([?&#;][\w.-]{0,64}(?:token|key|sig|signature|auth|secret|password|credential))=[^\s&#"'`<>)]+/gi,
    `$1=${REDACTED}`,
  ],
  [
    new RegExp(String.raw`(${SECRET_NAME}${SET_TO})"${NOT_DONE}(?:[^"\\\r\n]|\\.|"")*"`, "gi"),
    `$1"${REDACTED}"`,
  ],
  [
    new RegExp(
      String.raw`(${SECRET_NAME}${SET_TO})'${NOT_DONE}(?:[^'\\\r\n]|\\[^'\r\n]|'')*'`,
      "gi",
    ),
    `$1'${REDACTED}'`,
  ],
  [new RegExp(`(${SECRET_NAME}${SET_TO})${REST_OF_LINE}`, "gi"), `$1${REDACTED}`],
  [
    new RegExp(String.raw`(--[\w-]{0,64}${SECRET_NAME}[ \t]+)${REST_OF_LINE}`, "gi"),
    `$1${REDACTED}`,
  ],
  [/\b(bearer)[ \t]+[\w.~+/=-]{6,}/gi, `$1 ${REDACTED}`],
  [/(?<![A-Za-z0-9])(?:gh[pousr]_|github_pat_|sk-|fc-)[\w-]{6,}/g, REDACTED],
];

const AFTER_ESCAPE = String.raw`(?<=\\[nrt])`;
const DRIVE = String.raw`(?:(?<![A-Za-z])|${AFTER_ESCAPE})[A-Za-z]:[\\/]+`;
const HOME = String.raw`(?:(?<![\w.])|${AFTER_ESCAPE})\/(?:(?:(?:mnt\/)?[a-z]\/)?(?:home|Users)|mnt\/[a-z]|root)[\\/]+`;
const SERVER = String.raw`[^\s\\/:'"\x60<>|]+[\\/]+`;
const SHARE = String.raw`(?:(?:(?<![\w.\\])|${AFTER_ESCAPE})\\{2,}|(?:(?<![:\w/\\.])|(?<=\bfile:))\/\/)${SERVER}`;
const PLACE = `(?:${DRIVE}|${HOME}|${SHARE})`;
const NEXT_PLACE = String.raw`[,;]?[ \t]?(?:${DRIVE}|[a-z]{2,10}:\/\/)`;
const NAME = String.raw`(?:\([^():'"\x60<>|\r\n]*\)|(?<=\w)'(?=\w)|[^):'"\x60<>|\r\n])`;
const PRIVATE_PATHS = [
  [new RegExp(String.raw`(["'\x60])${PLACE}(?:(?!\1(?!\w))[^\r\n])*\1`, "g"), "$1<path>$1"],
  [new RegExp(`${PLACE}(?:(?!${NEXT_PLACE})${NAME})*`, "g"), "<path>"],
];

const replaceAll = (text, rules) => rules.reduce((out, [from, to]) => out.replace(from, to), text);

export function scrubPaths(text, repo) {
  const checkouts = [
    ...new Set([repo, repo.replaceAll("\\", "/"), repo.replaceAll("/", "\\")]),
  ].map(RegExp.escape);
  const here = new RegExp(`(?:${checkouts.join("|")})(?=[\\\\/]|-refresh-|[:'"\`)\\r\\n]|$)`, "g");
  const out = replaceAll(text.replace(here, ".").replace(/file:\/\/\/(?=\.)/g, ""), PRIVATE_PATHS);
  return out
    .replace(new RegExp(checkouts.join("|"), "g"), ".")
    .replace(/WTF[\\/]+Account[\\/]+[^'"`\r\n]*/g, "WTF/Account/<account>");
}

export const publicText = (text, repo) => scrubPaths(replaceAll(text, SECRETS), repo);
