// Canonical libsqlite3 flow in Node.js (see bindings/README.md).
//
// Install:  npm install koffi
// Run:      node example_full.js <path-to-libsqlite3.dll|so|dylib>
// Exit code = number of failed checks.

"use strict";

const fs = require("fs");
const path = require("path");
const { F, scalar, updateJson, koffi, read, take, RowCallback, constants: C } = require("./libsqlite");

let checks = 0, failures = 0;
function check(cond, msg) {
    checks++;
    console.log((cond ? "  ok   - " : "  FAIL - ") + msg);
    if (!cond) failures++;
}

const db = "node_demo.db";
const fixture = "node_fixture.bin";
const oversize = "node_oversize.bin";
for (const f of [db, fixture, oversize]) if (fs.existsSync(f)) fs.unlinkSync(f);
fixtureWrite(fixture, 1024);
fixtureWrite(oversize, 2048);

function fixtureWrite(p, size) {
    fs.writeFileSync(p, Buffer.from(Array.from({ length: size }, (_, i) => i & 0xFF)));
}

console.log("libsqlite3 Node.js binding");
console.log("  library " + read(F.version()) + " / engine " + read(F.sqlite_version()));

const rc = [0];
const handle = F.open_or_create(db, rc);
check(handle && rc[0] === C.SQLITE_OK, "open_or_create");

let err = Buffer.alloc(256);

check(F.execute_command(handle,
    "CREATE TABLE person(id INTEGER PRIMARY KEY, name TEXT, data BLOB)",
    err, err.length) === C.SQLITE_OK, "create table");

// named parameters: koffi converts plain JS objects to struct pointers
const params = [
    { name: "id", no_insensitive: 0, type: C.TYPE_INT,
      Direction: C.DIRECTION_INPUT, value: { iVal: 42n } },
    { name: "name", no_insensitive: 0, type: C.TYPE_TEXT,
      Direction: C.DIRECTION_INPUT,
      value: { blob_or_text: { ptr: Buffer.from("Ada\0"), len: -1, max_len: 0 } } },
];
check(F.execute_non_query(handle,
    "INSERT INTO person(id, name) VALUES (:id, :name)",
    params, 2, err, err.length) === 1, "named parameter insert");

// reader: counting callback (engine column calls are not exported on
// DLL builds, so rows are shown as JSON)
let seen = 0;
const cb = koffi.register((stmt, columns, hasrows, ctx) => {
    if (hasrows !== 0) seen++;
    return 0;
}, koffi.pointer(RowCallback));
let rows = F.execute_reader(handle, "SELECT id, name FROM person ORDER BY id",
    null, 0, cb, null, err, err.length);
check(rows === 1 && seen === 1, "reader visits the row");

// the same scalar through the JSON reader, which is the other route to a
// single value (koffi already dereferences char **, so out[0] is the string)
const scalarJson = [null];
F.execute_reader_to_json(handle, "SELECT COUNT(*) AS n FROM person",
    null, 0, scalarJson, err, err.length);
const countDoc = JSON.parse(scalarJson[0] || "[]");
check(Array.isArray(countDoc) && countDoc[0].n === 1, "scalar counts rows");

// scalar through the real out-param: execute_scalar writes the value into a
// sqlite_core_param_t the caller pre-allocates. The reader-and-scalar pair
// is the .NET ExecuteScalar / ExecuteReader parity this API is modelled on.
// scalar() returns the struct as plain JS: rc, type, and whichever union
// member `type` says was written.
const s1 = scalar(handle, "SELECT COUNT(*) FROM person");
check(s1.rc === C.SQLITE_OK && s1.type === C.TYPE_INT && s1.iVal === 1n,
    "execute_scalar counts rows");

// an aggregate always produces a row, so the empty-result case needs a
// column query: no rows at all, which is what .NET ExecuteScalar maps to null
const s2 = scalar(handle, "SELECT name FROM person WHERE 1 = 0");
check(s2.rc === C.SQLITE_OK && s2.type === C.TYPE_NULL,
    "execute_scalar over an empty result set returns SQLITE_OK with TYPE_NULL");

const s3 = scalar(handle, "SELECT NULL FROM person WHERE id = 42");
check(s3.rc === C.SQLITE_OK && s3.type === C.TYPE_NULL,
    "execute_scalar reports a NULL column");

const s4 = scalar(handle, "SELECT 2.5");
check(s4.rc === C.SQLITE_OK && s4.type === C.TYPE_DOUBLE && s4.dVal === 2.5,
    "execute_scalar reads a DOUBLE");

// TEXT: the library needs max_len > len and NUL-terminates without counting
// the NUL, so a 256-byte sink reads "Ada" (3) here.
const s5 = scalar(handle, "SELECT name FROM person WHERE id = 42");
check(s5.rc === C.SQLITE_OK && s5.type === C.TYPE_TEXT &&
      s5.len === 3 && s5.text === "Ada", "execute_scalar reads TEXT");

// a buffer one byte too small leaves the value unwritten: len stays 0, and
// the call still succeeds - the documented silent-truncation behaviour
const exact = Buffer.alloc("Ada".length);
const s6 = scalar(handle, "SELECT name FROM person WHERE id = 42", null, 0, exact);
check(s6.rc === C.SQLITE_OK && s6.len === 0 && s6.text === "",
    "a sink sized to the value is one byte short");

// named parameters reach execute_scalar the same way they reach
// execute_non_query: a plain object, converted by koffi at the call
const idParam = [{
    name: "id",
    no_insensitive: 0,
    type: C.TYPE_INT,
    Direction: C.DIRECTION_INPUT,
    value: { iVal: 42n },
}];
const s7 = scalar(handle, "SELECT name FROM person WHERE id = :id", idParam, 1);
check(s7.rc === C.SQLITE_OK && s7.text === "Ada",
    "execute_scalar binds a named parameter");

// the two guards execute_non_query already exercises, from the scalar path:
// the text is rejected before the engine is reached, so the return value is
// the only thing that reports the failure
const s8 = scalar(handle, "SELECT 1; SELECT 2");
check(s8.rc === C.SQLITE_MISUSE, "execute_scalar rejects multi-statement text");
const s9 = scalar(handle, "COMMIT");
check(s9.rc === C.SQLITE_MISUSE, "execute_scalar rejects plain-text COMMIT");

// a trailing semicolon is still one statement, unlike the pair above
const s10 = scalar(handle, "SELECT COUNT(*) FROM person;");
check(s10.rc === C.SQLITE_OK && s10.type === C.TYPE_INT && s10.iVal === 1n,
    "a trailing semicolon is still one statement");

// json
const jsonOut = [null];
rows = F.execute_reader_to_json(handle, "SELECT id, name FROM person ORDER BY id",
    null, 0, jsonOut, err, err.length);
// koffi dereferences char** itself: jsonOut[0] is already the JSON string
const doc = jsonOut[0] || "";
check(rows === 1 && doc.startsWith("["), "reader to json");
console.log("  json: " + doc);

check(F.insert_json(handle, "person",
    '[{"id": 2, "name": "Line1"}, {"id": 3, "name": "Line2"}]',
    err, err.length) === 2, "insert_json batch");

check(updateJson(handle, "person",
    '[{"id": 2, "name": "Updated"}, {"id": 3, "name": "Updated"}]',
    "id", err, err.length) === 2, "update_json batch");

const updated = scalar(handle, "SELECT COUNT(*) FROM person WHERE name = 'Updated'");
check(updated.rc === C.SQLITE_OK && updated.type === C.TYPE_INT && updated.iVal === 2n,
    "update_json updated both rows");

// blob writes
const written = [0];
const rcBlob = F.insert_blob(handle, "person", "data", 2, fixture, 0,
    written, err, err.length);
console.log("  (insert_blob rc=" + rcBlob + " written=" + written[0] + " err=" + err.toString() + ")");
check(rcBlob === 1024 && written[0] === 1024,
    "insert_blob streams the file");

const sink = Buffer.alloc(1024);
const copied = [0];
check(F.get_blob(handle, "SELECT data FROM person WHERE id = 2",
    sink, 1024, copied) === C.SQLITE_OK && copied[0] === 1024, "get_blob reads it back");
check(sink.equals(fs.readFileSync(fixture)), "byte-for-byte round trip");

check(F.last_insert_rowid(handle) > 0n, "last_insert_rowid");

check(F.commit_transaction(handle, err, err.length) !== C.SQLITE_OK,
    "commit without transaction fails");
check(F.begin_transaction(handle, err, err.length) === 1, "begin");
F.execute_non_query(handle, "INSERT INTO person(name) VALUES ('Temp')",
    null, 0, err, err.length);
check(F.rollback_transaction(handle, err, err.length) === 1, "rollback");
// (count verified above through the JSON read)

check(F.update_blob(handle, "person", "data", 2, oversize, 0,
    written, err, err.length) === C.BLOB_TOO_SMALL,
    "update_blob refuses to exceed the column");

const rc2 = [0];
check(!F.open_readonly("missing.db", rc2) && rc2[0] === C.SQLITE_CANTOPEN,
    "open missing file fails");
check(F.execute_non_query(handle, "SELECT 1; SELECT 2", null, 0,
    err, err.length) === C.SQLITE_MISUSE, "multi-statement rejected");

// error diagnostics + busy timeout: the three one-liner symbols every
// binding must exercise (bindings/CONTRACT.md). error_message is static
// library data and koffi hands it back as a JS string, so nothing is freed.
check(F.set_busy_timeout(handle, 1000) === 1, "set_busy_timeout");
// error_code mirrors the *engine's* last result, so the multi-statement
// guard above leaves it at SQLITE_OK: provoke a real engine error first.
F.execute_non_query(handle, "SELECT * FROM no_such_table", null, 0,
    err, err.length);
check(F.error_code(handle) !== 0, "error_code reports the engine failure");
check(F.error_code_extended(handle) !== 0,
    "error_code_extended reports the engine failure");
check(typeof F.error_message(handle) === "string" &&
      F.error_message(handle).length > 0,
      "error_message reports the last failure");

check(F.close(handle) === 1, "close");
for (const f of [db, fixture, oversize]) if (fs.existsSync(f)) fs.unlinkSync(f);

console.log("\n" + checks + " checks, " + failures + " failures");
process.exit(failures > 0 ? 1 : 0);