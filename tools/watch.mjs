// Prints one line when the game saves Tauracle's SavedVariables (a /reload or logout) or writes a screenshot, and
// each chat log line that names Tauracle or reports an error, so a session can read the Journal, the picture or the
// line the moment the player produces it.
import { statSync, watch, watchFile } from 'node:fs';
import { join, sep } from 'node:path';
import { tail, wanted } from './chatlog.mjs';
import { loadConfig } from './config.mjs';

const game = process.argv[2] ?? loadConfig().wowRoot;
const seen = new Map();
const emit = (line) => {
  const last = seen.get(line);
  if (last && Date.now() - last < 5000) return;
  seen.set(line, Date.now());
  console.log(`${new Date().toISOString()} ${line}`);
};

watch(join(game, 'WTF', 'Account'), { recursive: true }, (_, file) => {
  if (!file || !file.endsWith(`SavedVariables${sep}Tauracle.lua`)) return;
  const parts = file.split(sep);
  emit(`reload ${parts.length > 3 ? parts.at(-3) : 'account'}`);
});
// The game touches every old screenshot at load; only a file written in the last minute is new.
watch(join(game, 'Screenshots'), (_, file) => {
  if (!file || !/\.(jpg|png|tga)$/i.test(file)) return;
  const path = join(game, 'Screenshots', file);
  try {
    if (Date.now() - statSync(path).birthtimeMs < 60000) emit(`screenshot ${path}`);
  } catch {}
});
// The chat log's new lines that name Tauracle or report an error (tools/chatlog.mjs). Its size is checked once a
// second instead of watched: the game keeps the file open while it appends, and Windows need not report changes to
// a file held open; one stat a second of one local file costs nothing, and covers the file appearing later.
const chatPath = join(game, 'Logs', 'WoWChatLog.txt');
const chat = tail(chatPath);
watchFile(chatPath, { interval: 1000 }, () => {
  for (const line of chat.read()) if (wanted(line)) console.log(`${new Date().toISOString()} chat ${line}`);
});
console.log(`watching ${game}`);
