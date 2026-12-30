const typed = (code, message, extra) => Object.assign(new Error(message), { code }, extra);

function endRecord(state, end) {
  state.fields.push(state.field);
  state.records.push({
    fields: state.fields,
    raw: state.text.slice(state.start, end),
    line: state.startLine,
  });
  state.fields = [];
  state.field = "";
}

function stepQuoted(state, c) {
  if (c === '"') {
    if (state.text[state.i + 1] === '"') {
      state.field += '"';
      state.i += 2;
      return;
    }
    state.quoted = false;
  } else {
    if (c === "\n") state.line += 1;
    state.field += c;
  }
  state.i += 1;
}

function stepUnquoted(state, c) {
  if (c === '"') {
    state.quoted = true;
    state.quoteLine = state.line;
    state.i += 1;
  } else if (c === ",") {
    state.fields.push(state.field);
    state.field = "";
    state.i += 1;
  } else if (c === "\n" || (c === "\r" && state.text[state.i + 1] === "\n")) {
    endRecord(state, state.i);
    state.i += c === "\r" ? 2 : 1;
    state.line += 1;
    state.start = state.i;
    state.startLine = state.line;
  } else {
    state.field += c;
    state.i += 1;
  }
}

function scanRecords(text) {
  const state = {
    text,
    records: [],
    fields: [],
    field: "",
    quoted: false,
    start: 0,
    line: 1,
    startLine: 1,
    quoteLine: 0,
    i: 0,
  };
  while (state.i < text.length) {
    const c = text[state.i];
    if (state.quoted) stepQuoted(state, c);
    else stepUnquoted(state, c);
  }
  if (state.quoted)
    throw typed("CSV_UNTERMINATED", `quoted field opened on line ${state.quoteLine} never closes`, {
      line: state.quoteLine,
    });
  if (state.start < text.length) endRecord(state, text.length);
  return state.records;
}

export function parseCsv(input) {
  const text = input.charCodeAt(0) === 0xfeff ? input.slice(1) : input;
  const records = scanRecords(text);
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
