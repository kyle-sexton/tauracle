import { closeSync, openSync, readSync, statSync } from "node:fs";

export const wanted = (line) => /Tauracle/.test(line) || /\berror\b/i.test(line);

export function tail(path) {
  const size = () => {
    try {
      return statSync(path).size;
    } catch {
      return null;
    }
  };
  let offset = size() ?? 0;
  return {
    read() {
      const now = size();
      if (now === null) return [];
      if (now < offset) offset = 0;
      if (now === offset) return [];
      const buffer = Buffer.alloc(now - offset);
      const fd = openSync(path, "r");
      try {
        readSync(fd, buffer, 0, buffer.length, offset);
      } finally {
        closeSync(fd);
      }
      const end = buffer.lastIndexOf(0x0a);
      if (end < 0) return [];
      offset += end + 1;
      return buffer
        .subarray(0, end)
        .toString("utf8")
        .split("\n")
        .map((line) => line.replace(/\r$/, ""))
        .filter((line) => line !== "");
    },
  };
}
