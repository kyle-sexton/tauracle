import fs from "node:fs";
import { syncBuiltinESMExports } from "node:module";

export function failRename(t, to, meanwhile = () => {}) {
  const rename = fs.renameSync;
  const failing = t.mock.method(fs, "renameSync", (from, path) => {
    if (path !== to) return rename(from, path);
    meanwhile();
    throw Object.assign(new Error(`EIO: rename to ${to}`), { code: "EIO" });
  });
  syncBuiltinESMExports();
  t.after(() => {
    failing.mock.restore();
    syncBuiltinESMExports();
  });
}
