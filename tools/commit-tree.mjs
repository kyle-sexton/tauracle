export async function commitTree(git, tree, parent, messages) {
  const { stdout } = await git(["config", "--bool", "--get", "commit.gpgsign"]);
  return git([
    "commit-tree",
    ...(stdout.trim() === "true" ? ["-S"] : []),
    tree,
    "-p",
    parent,
    ...messages.flatMap((message) => ["-m", message]),
  ]);
}
