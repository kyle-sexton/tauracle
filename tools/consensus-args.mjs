/** The --quest value as a quest id; throws unless it is a positive integer. */
export function questIdArg(value) {
  const id = /^\d+$/.test(value) ? Number(value) : Number.NaN;
  if (!(id > 0))
    throw new Error(`--quest needs a positive integer quest id, got ${JSON.stringify(value)}`);
  return id;
}

export function maxPagesArg(value) {
  if (value === undefined) return Number.POSITIVE_INFINITY;
  if (!/^\d+$/.test(value))
    throw new Error(`--max-pages needs a whole number of pages, got ${JSON.stringify(value)}`);
  return Number(value);
}
