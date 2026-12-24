// RFC 4180 CSV parsing for wago.tools DB2 exports: comma separated, fields optionally double-quoted, "" inside a
// quoted field is one quote, quoted fields may hold commas and line breaks, rows end in LF or CRLF.

const typed = (code, message, extra) => Object.assign(new Error(message), { code }, extra);

/**
 * { header, rows: [{ values: { <column>: string }, raw }], errors: [{ line, code: 'FIELD_COUNT', fields }] }.
 * `raw` is the row's source text without its line ending; `line` is the 1-based line the row starts on. A row whose
 * field count differs from the header's goes to errors instead of rows.
 */
export function parseCsv(input) {
  const text = input.charCodeAt(0) === 0xfeff ? input.slice(1) : input;
  const records = [];
  let fields = [];
  let field = "";
  let quoted = false;
  let start = 0;
  let line = 1;
  let startLine = 1;
  let quoteLine = 0;
  const endRecord = (end) => {
    fields.push(field);
    records.push({ fields, raw: text.slice(start, end), line: startLine });
    fields = [];
    field = "";
  };
  let i = 0;
  while (i < text.length) {
    const c = text[i];
    if (quoted) {
      if (c === '"') {
        if (text[i + 1] === '"') {
          field += '"';
          i += 2;
          continue;
        }
        quoted = false;
      } else {
        if (c === "\n") line += 1;
        field += c;
      }
      i += 1;
    } else if (c === '"') {
      quoted = true;
      quoteLine = line;
      i += 1;
    } else if (c === ",") {
      fields.push(field);
      field = "";
      i += 1;
    } else if (c === "\n" || (c === "\r" && text[i + 1] === "\n")) {
      endRecord(i);
      i += c === "\r" ? 2 : 1;
      line += 1;
      start = i;
      startLine = line;
    } else {
      field += c;
      i += 1;
    }
  }
  if (quoted)
    throw typed("CSV_UNTERMINATED", `quoted field opened on line ${quoteLine} never closes`, {
      line: quoteLine,
    });
  if (start < text.length) endRecord(text.length);
  if (!records.length) return { header: [], rows: [], errors: [] };
  const [head, ...body] = records;
  const header = head.fields;
  const rows = [];
  const errors = [];
  for (const r of body) {
    if (r.fields.length !== header.length) {
      errors.push({ line: r.line, code: "FIELD_COUNT", fields: r.fields.length });
      continue;
    }
    const values = {};
    header.forEach((name, k) => {
      values[name] = r.fields[k];
    });
    rows.push({ values, raw: r.raw });
  }
  return { header, rows, errors };
}
