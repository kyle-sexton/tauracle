import { byCodeUnit } from '../../order.mjs';
import { sha256 } from '../lib/jsonl.mjs';

export function mergeRecords(preferred, other) {
  const fields = { ...preferred.fields };
  for (const [k, v] of Object.entries(other.fields)) {
    if (fields[k] === undefined) fields[k] = v;
    else if (Array.isArray(fields[k]) && Array.isArray(v)) {
      const seen = new Set(fields[k].map((x) => JSON.stringify(x)));
      fields[k] = [...fields[k], ...v.filter((x) => !seen.has(JSON.stringify(x)))];
    } else if (k === 'extra') fields.extra = { ...v, ...fields.extra };
  }
  const hash =
    preferred.hash === other.hash
      ? preferred.hash
      : sha256([preferred.hash, other.hash].sort(byCodeUnit).join('\n'));
  return { ...preferred, fields, hash };
}
