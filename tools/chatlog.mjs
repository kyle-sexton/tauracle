// Reads the game's chat log (<wowRoot>/Logs/WoWChatLog.txt, written while the "Write the game's chat log" switch has
// LoggingChat on) as it grows, so tools/watch.mjs can emit Tauracle's lines and errors between /reloads.
import { closeSync, openSync, readSync, statSync } from 'node:fs';

/** Whether a chat log line is worth a session's attention: it names Tauracle or reports an error. */
export const wanted = (line) => /Tauracle/.test(line) || /\berror\b/i.test(line);

/**
 * A reader of the lines appended to `path` since it was made: read() returns the complete new lines; a partly
 * written last line waits for the read after its line break. A file that shrank (the game started a new log) is
 * read from its start; a missing file reads as no lines.
 */
export function tail(path) {
  const size = () => {
    try { return statSync(path).size; } catch { return null; }
  };
  let offset = size() ?? 0;
  return {
    read() {
      const now = size();
      if (now === null) return [];
      if (now < offset) offset = 0;
      if (now === offset) return [];
      const buffer = Buffer.alloc(now - offset);
      const fd = openSync(path, 'r');
      try { readSync(fd, buffer, 0, buffer.length, offset); } finally { closeSync(fd); }
      const end = buffer.lastIndexOf(0x0a);
      if (end < 0) return [];
      offset += end + 1;
      return buffer.subarray(0, end).toString('utf8').split('\n').map((line) => line.replace(/\r$/, '')).filter((line) => line !== '');
    },
  };
}
