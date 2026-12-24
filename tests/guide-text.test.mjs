import assert from "node:assert/strict";
import { test } from "node:test";

import { guideText, textHash } from "../tools/guide-text.mjs";

/** A synthetic guide page as a plain fetch returns it; `ad`, `stamp` and `talent` vary the parts a test changes. */
const htmlPage = ({
  ad = "Buy Gold Now",
  stamp = "Nov 16, 2026 - 12:00 PM (2d ago)",
  talent = "Improved Corruption 5/5",
  views = "12,345",
} = {}) => `<!doctype html>
<html><head><title>Affliction Warlock Leveling</title>
<style>.ad{color:red}</style><script>window.__session="${ad.length}-${stamp}";</script></head>
<body>
<header><a href="/">Home</a> <span>Login</span></header>
<nav><ul><li><a href="/druid">Druid</a></li><li><a href="/mage">Mage</a></li></ul></nav>
<div class="ad-slot"><script src="https://ads.example/${ad.length}.js"></script></div>
<main>
<div class="meta">Last Updated: ${stamp}</div>
<div class="meta">${views} views</div>
<h1>Affliction Warlock Leveling Guide</h1>
<p>Apply <a href="https://db.example/spells/25311?v=${ad.length}">Corruption</a> and Bane of Agony, then keep moving.</p>
<aside class="ad">${ad}</aside>
<h2>Talents</h2>
<ol>
<li>Level 10-14: ${talent}</li>
<li>Level 15-19: Improved Life Tap 2/2</li>
</ol>
<p>Siphon Life at Level 30 adds another DoT &amp; more healing.</p>
</main>
<footer>&copy; 2026 Example Media. All rights reserved.</footer>
<script>track("${stamp}")</script>
</body></html>`;

/** The same guide as firecrawl returns it, as markdown. */
const markdownPage = ({
  image = "https://static.example/forever-logo.webp?v=1",
  stamp = "Nov 16, 2026 - 12:00 PM(2d ago)",
  talent = "Improved Corruption 5/5",
  comments = "42",
} = {}) => `[Home](https://www.example.com/)/ [WoW Forever](https://www.example.com/wow-forever/)/Leveling

![WoW Forever Logo Crest](${image})

# World of Warcraft: Forever Affliction Warlock Leveling Guide

Last Updated:${stamp}

${comments} Comments

Apply [![Corruption Icon](https://static.example/icons/136118.webp)Corruption](https://db.example/spells/25311) and Bane of Agony.

## Talents

1. Level 10-14: ${talent}
2. Level 15-19: Improved Life Tap 2/2
`;

test("the guide text of an HTML page keeps the guide and drops scripts, styles, nav, header, footer, aside and tags", () => {
  const text = guideText(htmlPage());
  assert.match(text, /^Affliction Warlock Leveling Guide$/m);
  assert.match(text, /^Apply Corruption and Bane of Agony, then keep moving\.$/m);
  assert.match(text, /^Level 10-14: Improved Corruption 5\/5$/m);
  assert.match(text, /^Siphon Life at Level 30 adds another DoT & more healing\.$/m);
  for (const gone of [
    "Buy Gold",
    "window.__session",
    "Login",
    "Druid",
    "color:red",
    "views",
    "Last Updated",
    "reserved",
    "<",
    "track(",
  ]) {
    assert.ok(!text.includes(gone), `${gone} is dropped`);
  }
});

test("the same HTML guide with other ads, timestamps, view counts and link targets has the same text hash", () => {
  const other = htmlPage({
    ad: "Cheap Boosts Today Only",
    stamp: "Dec 3, 2026 - 4:15 AM (5 hours ago)",
    views: "99,001",
  });
  assert.notEqual(other, htmlPage());
  assert.equal(textHash(other), textHash(htmlPage()));
});

test("a changed talent line in an HTML guide changes the text hash", () => {
  assert.notEqual(textHash(htmlPage({ talent: "Improved Shadow Bolt 5/5" })), textHash(htmlPage()));
});

test("a firecrawl markdown guide drops link targets, image URLs, the update stamp and counters", () => {
  const text = guideText(markdownPage());
  assert.match(text, /^Apply Corruption and Bane of Agony\.$/m);
  assert.match(text, /^Level 10-14: Improved Corruption 5\/5$/m);
  for (const gone of ["https://", "Last Updated", "Comments", "]("])
    assert.ok(!text.includes(gone), `${gone} is dropped`);
});

test("the same markdown guide with another image URL, update stamp and comment count is unchanged; a talent line change is not", () => {
  const base = textHash(markdownPage());
  assert.equal(
    textHash(
      markdownPage({
        image: "https://cdn2.example/forever-logo.webp?v=7",
        stamp: "Dec 2, 2026 - 9:00 AM(1d ago)",
        comments: "57",
      }),
    ),
    base,
  );
  assert.notEqual(textHash(markdownPage({ talent: "Improved Corruption 4/5" })), base);
});

test("dates inside a long guide line are dropped from the line, not the line itself", () => {
  const line =
    "Since the patch of 2026-11-14, Siphon Life heals for the full damage it deals, so take it before Shadow Mastery when you level.";
  assert.equal(
    guideText(line),
    "Since the patch of , Siphon Life heals for the full damage it deals, so take it before Shadow Mastery when you level.",
  );
});
