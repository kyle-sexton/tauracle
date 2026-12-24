// A cached page's guide text: what refresh.mjs compares to tell a real guide change from a re-render. HTML (plain
// fetches) and markdown (firecrawl) both reduce to the same plain lines: page chrome (scripts, styles, nav, header,
// footer, aside, forms), tags, link targets and images go; whitespace collapses; volatile lines (dates and
// times, "x ago", view, comment and like counters, copyright) are dropped.
import { createHash } from "node:crypto";

const CHROME = [
  "script",
  "style",
  "noscript",
  "template",
  "svg",
  "iframe",
  "nav",
  "header",
  "footer",
  "aside",
  "form",
  "button",
  "select",
];
const BLOCK =
  /<\/?(p|div|section|article|main|li|ul|ol|tr|td|th|table|h[1-6]|br|hr|dd|dt|dl|blockquote|pre|figure|figcaption)\b[^>]*>/gi;
const ENTITIES = {
  amp: "&",
  lt: "<",
  gt: ">",
  quot: '"',
  apos: "'",
  nbsp: " ",
  ndash: "-",
  mdash: "-",
  hellip: "...",
  rsquo: "'",
  lsquo: "'",
  rdquo: '"',
  ldquo: '"',
};

const MONTH = "(?:jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\\.?";
const DATE = new RegExp(
  [
    "\\b\\d{4}-\\d{2}-\\d{2}(?:[T ][\\d:.]+(?:Z|[+-]\\d{2}:?\\d{2})?)?",
    "\\b\\d{1,2}/\\d{1,2}/\\d{2,4}\\b",
    `\\b${MONTH}\\s+\\d{1,2}(?:st|nd|rd|th)?,?\\s+\\d{4}\\b`,
    `\\b\\d{1,2}(?:st|nd|rd|th)?\\s+${MONTH}\\s+\\d{4}\\b`,
    "\\b\\d{1,2}:\\d{2}(?::\\d{2})?\\s*(?:am|pm)?\\b",
  ].join("|"),
  "gi",
);
const VOLATILE = new RegExp(
  [
    "\\b(?:last\\s+)?(?:updated|modified|published|posted|edited)\\b",
    "\\b\\d+\\s*(?:s|secs?|seconds?|m|mins?|minutes?|h|hrs?|hours?|d|days?|w|wks?|weeks?|mo|months?|y|yrs?|years?)\\s+ago\\b",
    "\\b(?:just now|yesterday|today)\\b",
    "\\b\\d[\\d,.]*\\s*[km]?\\s*(?:views?|comments?|likes?|replies|reads|shares|votes?|upvotes?|followers?|subscribers?|online)\\b",
    "©|\\bcopyright\\b|\\ball rights reserved\\b",
  ].join("|"),
  "i",
);
const SHORT = 120;

function decode(text) {
  return text.replace(/&(#x[\da-f]+|#\d+|[a-z]+);/gi, (m, e) => {
    if (e[0] === "#")
      return String.fromCodePoint(
        e[1].toLowerCase() === "x" ? Number.parseInt(e.slice(2), 16) : Number(e.slice(1)),
      );
    return ENTITIES[e.toLowerCase()] ?? m;
  });
}

function stripHtmlComments(html) {
  let out = html;
  let start = out.indexOf("<!--");
  while (start !== -1) {
    const close = out.indexOf("-->", start + 4);
    const bangClose = out.indexOf("--!>", start + 4);
    const hasBang = bangClose !== -1 && (close === -1 || bangClose < close);
    const end = hasBang ? bangClose : close;
    if (end === -1) {
      out = out.slice(0, start);
      break;
    }
    out = `${out.slice(0, start)}${out.slice(end + (hasBang ? 4 : 3))}`;
    start = out.indexOf("<!--");
  }
  return out;
}

function htmlText(html) {
  let text = stripHtmlComments(html);
  const main = /<(main|article)\b[^>]*>([\s\S]*)<\/\1>/i.exec(text);
  if (main) text = main[2];
  for (const tag of CHROME) {
    const re = new RegExp(`<${tag}\\b[^>]*>[\\s\\S]*?</${tag}>`, "gi");
    let prev;
    do {
      prev = text;
      text = text.replace(re, "\n");
    } while (text !== prev);
  }
  text = text.replace(BLOCK, "\n");
  let prev;
  do {
    prev = text;
    text = text.replace(/<[^>]+>/g, " ");
  } while (text !== prev);
  return decode(text);
}

function markdownText(md) {
  return md
    .replace(/!\[[^\]]*\]\([^)]*\)/g, "")
    .replace(/\[([^\]]*)\]\([^)]*\)/g, "$1")
    .replace(/<\/?[a-z][^>]*>/gi, " ")
    .replace(/^\s*(?:#{1,6}|[-*+>]|\d+\.)\s+/gm, "")
    .replace(/[*_`~|]+/g, " ");
}

/** The page's guide text, one normalized line per block. */
export function guideText(body) {
  const looksHtml = /<(?:html|body|div|p|span|main|article)\b/i.test(body);
  const text = markdownText(looksHtml ? htmlText(body) : body);
  return text
    .split(/\r?\n/)
    .map((line) => line.replace(/\s+/g, " ").trim())
    .filter((line) => line && !(line.length <= SHORT && VOLATILE.test(line)))
    .map((line) => line.replace(DATE, "").replace(/\s+/g, " ").trim())
    .filter((line) => /[\p{L}\p{N}]/u.test(line))
    .join("\n");
}

/** sha256 (hex, first 16) of the page's guide text. */
export const textHash = (body) =>
  createHash("sha256").update(guideText(body)).digest("hex").slice(0, 16);
