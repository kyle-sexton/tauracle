// tools/forever/lib/csv.mjs: RFC 4180 CSV as wago.tools serves it (comma, double-quote quoting, "" escapes, quoted
// newlines), each row keyed by the header and carrying its raw text for the record hash.

import assert from "node:assert/strict";
import { test } from "node:test";

import { parseCsv } from "../tools/forever/lib/csv.mjs";

test("quoted commas, doubled quotes and quoted newlines stay inside one field", () => {
  const { header, rows, errors } = parseCsv(
    'ID,Name_lang,Note\n1,"Stormwind, Elwynn","He said ""go""\nnow"\n2,Plain,\n',
  );
  assert.deepEqual(header, ["ID", "Name_lang", "Note"]);
  assert.deepEqual(
    rows.map((r) => r.values),
    [
      { ID: "1", Name_lang: "Stormwind, Elwynn", Note: 'He said "go"\nnow' },
      { ID: "2", Name_lang: "Plain", Note: "" },
    ],
  );
  assert.deepEqual(errors, []);
});

test("each row keeps its raw text without the line ending, quoted newlines included", () => {
  const { rows } = parseCsv('ID,Note\r\n1,"a\r\nb"\r\n2,c');
  assert.deepEqual(
    rows.map((r) => r.raw),
    ['1,"a\r\nb"', "2,c"],
  );
  assert.deepEqual(
    rows.map((r) => r.values.Note),
    ["a\r\nb", "c"],
  );
});

test("a byte order mark, CRLF endings and a missing final newline do not change the values", () => {
  const lf = parseCsv('ID,Name_lang\n7,Fireball\n9,"Frost, Bolt"\n');
  const crlf = parseCsv('\uFEFFID,Name_lang\r\n7,Fireball\r\n9,"Frost, Bolt"');
  assert.deepEqual(crlf.header, ["ID", "Name_lang"]);
  assert.deepEqual(
    crlf.rows.map((r) => r.values),
    lf.rows.map((r) => r.values),
  );
  assert.equal(crlf.rows.length, 2);
});

test("an empty quoted field and an empty plain field are both the empty string", () => {
  const { rows } = parseCsv('A,B,C\n"",,x\n');
  assert.deepEqual(rows[0].values, { A: "", B: "", C: "x" });
});

test("a row whose field count differs from the header is reported by line, not mapped", () => {
  const { rows, errors } = parseCsv('ID,Name\n1,a\n2,b,extra\n3,"two\nlines"\n4\n');
  assert.deepEqual(
    rows.map((r) => r.values.ID),
    ["1", "3"],
  );
  assert.deepEqual(errors, [
    { line: 3, code: "FIELD_COUNT", fields: 3 },
    { line: 6, code: "FIELD_COUNT", fields: 1 },
  ]);
});

test("an unterminated quote throws with the line the field started on", () => {
  assert.throws(
    () => parseCsv('ID,Name\n1,ok\n2,"never closed\n'),
    (e) => e.code === "CSV_UNTERMINATED" && e.line === 3,
  );
});

test("a header-only or empty body has no rows", () => {
  assert.deepEqual(parseCsv("ID,Name\n").rows, []);
  assert.deepEqual(parseCsv(""), { header: [], rows: [], errors: [] });
});
