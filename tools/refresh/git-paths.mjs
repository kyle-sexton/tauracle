export const listed = (r) => r.stdout.split("\0").filter(Boolean);
export const STATUS_OF_EACH_FILE = [
  "status",
  "--porcelain",
  "-z",
  "--untracked-files=all",
  "--no-renames",
];
export const statusPaths = (r) => listed(r).map((entry) => entry.slice(3));
