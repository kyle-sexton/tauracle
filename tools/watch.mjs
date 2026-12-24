import { createHash } from "node:crypto";
import { readdirSync, readFileSync, statSync, watch, watchFile } from "node:fs";
import { join, sep } from "node:path";

import { tail, wanted } from "./chatlog.mjs";
import { loadConfig } from "./config.mjs";
import { printLine } from "./print.mjs";

const game = process.argv[2] ?? loadConfig().wowRoot;
const seen = new Map();
const emit = (line) => {
  const last = seen.get(line);
  if (last && Date.now() - last < 5000) return;
  seen.set(line, Date.now());
  printLine(`${new Date().toISOString()} ${line}`);
};

const account = join(game, "WTF", "Account");
const isSaved = (file) => file.endsWith(`SavedVariables${sep}Tauracle.lua`);
const saves = new Map();
const hash = (path) => {
  try {
    return createHash("sha1").update(readFileSync(path)).digest("hex");
  } catch {
    return null;
  }
};
try {
  for (const file of readdirSync(account, { recursive: true }))
    if (isSaved(file)) saves.set(file, hash(join(account, file)));
} catch {}
watch(account, { recursive: true }, (_, file) => {
  if (!file || !isSaved(file)) return;
  const now = hash(join(account, file));
  if (now === null || now === saves.get(file)) return;
  saves.set(file, now);
  const parts = file.split(sep);
  emit(`reload ${parts.length > 3 ? parts.at(-3) : "account"}`);
});
watch(join(game, "Screenshots"), (_, file) => {
  if (!file || !/\.(jpg|png|tga)$/i.test(file)) return;
  const path = join(game, "Screenshots", file);
  try {
    if (Date.now() - statSync(path).birthtimeMs < 60000) emit(`screenshot ${path}`);
  } catch {}
});
// Polled, not watched: the game keeps the chat log open while it appends, and Windows reports a size change only
// once the cache flushes: https://learn.microsoft.com/en-us/windows/win32/api/winbase/nf-winbase-readdirectorychangesw
const chatPath = join(game, "Logs", "WoWChatLog.txt");
const chat = tail(chatPath);
watchFile(chatPath, { interval: 1000 }, () => {
  for (const line of chat.read())
    if (wanted(line)) printLine(`${new Date().toISOString()} chat ${line}`);
});
printLine(`watching ${game}`);
