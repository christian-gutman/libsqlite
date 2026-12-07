// Canonical libsqlite3 flow in D (see bindings/README.md, CONTRACT.md).
//
// Build: ldc2 -of=example_full example_full.d libsqlite.d <libsqlite3.so>
// Run:   ./example_full
// Exit code = number of failed checks (0 on success).

import libsqlite;

import std.stdio : writefln, File;
import std.conv : to;
import std.algorithm.searching : canFind;
import std.file : remove, exists, read, write;
import std.string : fromStringz;

int checks;
int failures;

void check(bool cond, string msg)
{
    checks++;
    writefln((cond ? "  ok   - " : "  FAIL - ") ~ msg);
    if (!cond)
        failures++;
}

// The library object path comes from the command line, and is passed to the
// linker as a positional argument instead of -lsqlite3, so the example links
// against exactly the build it was told about.
int main(string[] args)
{
    string db = "d_demo.db";
    string fixture = "d_fixture.bin";
    string oversize = "d_oversize.bin";
    foreach (f; [db, fixture, oversize])
        if (f.exists)
            remove(f);
    fixtureWrite(fixture, 1024);
    fixtureWrite(oversize, 2048);

    writefln("libsqlite3 D binding");
    writefln("  library %s / engine %s", cstrOf(sqlite_core_version()),
             cstrOf(sqlite_core_sqlite_version()));

    // ---- 1. open ----------------------------------------------------
    int rc;
    auto handle = sqlite_core_open_or_create(db.cstr, &rc);
    check(handle !is null && rc == 0, "open_or_create");

    auto err = errbuf();

    // ---- 2. DDL ------------------------------------------------------
    check(sqlite_core_execute_command(handle,
        "CREATE TABLE person(id INTEGER PRIMARY KEY, name TEXT, data BLOB)".cstr,
        err.ptr, cast(int) err.length) == 0, "create table");

    // ---- 3. named parameters ----------------------------------------
    // Note the buffers: cstr() returns a pointer into a GC-allocated slice,
    // and the slice has to be referenced for as long as the library may
    // read it - so every parameter keeps its own copy in an array.
    string idText = "id";
    string nameText = "name";
    string valueText = "Ada";
    Param[2] params;
    params[0].name = idText.cstr;
    params[0].type = Type_INT;
    params[0].Direction = Direction_INPUT;
    params[0].value.iVal = 42;
    params[1].name = nameText.cstr;
    params[1].type = Type_TEXT;
    params[1].Direction = Direction_INPUT;
    params[1].value.blob_or_text.ptr = valueText.cstr;
    params[1].value.blob_or_text.len = -1;
    params[1].value.blob_or_text.max_len = 0;

    check(sqlite_core_execute_non_query(handle,
        "INSERT INTO person(id, name) VALUES (:id, :name)".cstr,
        params.ptr, 2, err.ptr, cast(int) err.length) == 1,
        "named parameter insert");

    // ---- 4. reader ---------------------------------------------------
    // A D function with C linkage: extern(C) closures do not exist, so the
    // state lives in module-level variables and the example is deliberately
    // single-threaded. This is the documented D-side way to satisfy §7.
    resetReader();
    RowCallback cb = &onRow;
    int rows = sqlite_core_execute_reader(handle,
        "SELECT id, name FROM person ORDER BY id".cstr, null, 0, cb, null,
        err.ptr, cast(int) err.length);
    check(rows == 1 && seenRows == 1, "reader visits the row");

    resetReader();
    RowCallback stopCb = &onRowAbort;
    sqlite_core_execute_reader(handle,
        "SELECT id, name FROM person ORDER BY id".cstr, null, 0, stopCb,
        null, err.ptr, cast(int) err.length);
    check(abortedRows == 1, "a non-zero callback return aborts the reader");

    // ---- 5. scalar ---------------------------------------------------
    Param scalar;
    scalar.value.blob_or_text.max_len = 0;
    int s1 = sqlite_core_execute_scalar(handle,
        "SELECT COUNT(*) FROM person".cstr, null, 0, &scalar, err.ptr,
        cast(int) err.length);
    check(s1 == 0 && scalar.type == Type_INT && scalar.value.iVal == 1,
        "scalar counts rows");

    Param emptyScalar;
    int s2 = sqlite_core_execute_scalar(handle,
        "SELECT name FROM person WHERE 1 = 0".cstr, null, 0, &emptyScalar,
        err.ptr, cast(int) err.length);
    check(s2 == 0 && emptyScalar.type == Type_NULL,
        "scalar over an empty result set is SQLITE_OK with TYPE_NULL");

    Param nullScalar;
    sqlite_core_execute_scalar(handle, "SELECT NULL FROM person WHERE id = 42".cstr,
        null, 0, &nullScalar, err.ptr, cast(int) err.length);
    check(nullScalar.type == Type_NULL, "scalar reports a NULL column");

    Param dblScalar;
    sqlite_core_execute_scalar(handle, "SELECT 2.5".cstr, null, 0, &dblScalar,
        err.ptr, cast(int) err.length);
    check(dblScalar.type == Type_DOUBLE && dblScalar.value.dVal == 2.5,
        "scalar reads a DOUBLE");

    // TEXT: the library needs max_len > len and NUL-terminates without
    // counting the NUL, so a sink sized exactly to the value is one byte
    // short and the value is left unwritten.
    char[256] textSink;
    Param textScalar;
    textScalar.value.blob_or_text.ptr = textSink.ptr;
    textScalar.value.blob_or_text.max_len = textSink.length;
    sqlite_core_execute_scalar(handle,
        "SELECT name FROM person WHERE id = 42".cstr, null, 0, &textScalar,
        err.ptr, cast(int) err.length);
    check(textScalar.type == Type_TEXT &&
        textScalar.value.blob_or_text.len == 3 &&
        textSink[0 .. 3] == "Ada", "scalar reads TEXT");

    char[3] tight;
    Param tightScalar;
    tightScalar.value.blob_or_text.ptr = tight.ptr;
    tightScalar.value.blob_or_text.max_len = 3;
    sqlite_core_execute_scalar(handle,
        "SELECT name FROM person WHERE id = 42".cstr, null, 0, &tightScalar,
        err.ptr, cast(int) err.length);
    check(tightScalar.value.blob_or_text.len == 0,
        "a sink sized to the value leaves it unwritten");

    // ---- 6. reader to json -------------------------------------------
    char* jsonOut;
    rows = sqlite_core_execute_reader_to_json(handle,
        "SELECT id, name FROM person ORDER BY id".cstr, null, 0, &jsonOut,
        err.ptr, cast(int) err.length);
    auto doc = take(jsonOut);
    check(rows == 1 && doc.length > 0 && doc[0] == '[' &&
        doc.canFind("\"id\": 42") && doc.canFind("\"name\": \"Ada\""),
        "reader to json");
    writefln("  json: %s", doc);

    // ---- 7. insert json ----------------------------------------------
    check(sqlite_core_insert_json(handle, "person".cstr,
        `[{"id": 2, "name": "Line1"}, {"id": 3, "name": "Line2"}]`.cstr,
        err.ptr, cast(int) err.length) == 2, "insert_json batch");

    // ---- 7b. update json ----------------------------------------------
    check(sqlite_core_update_json(handle, "person".cstr,
        `[{"id": 2, "name": "Updated"}, {"id": 3, "name": "Updated"}]`.cstr,
        "id".cstr, err.ptr, cast(int) err.length) == 2, "update_json batch");

    Param updatedCount;
    sqlite_core_execute_scalar(handle,
        "SELECT COUNT(*) FROM person WHERE name = 'Updated'".cstr,
        null, 0, &updatedCount, err.ptr, cast(int) err.length);
    check(updatedCount.value.iVal == 2, "update_json updated both rows");

    // ---- 8. blob write / read ----------------------------------------
    int written;
    check(sqlite_core_insert_blob(handle, "person".cstr, "data".cstr, 2,
        fixture.cstr, 0, &written, err.ptr, cast(int) err.length) == 1024 &&
        written == 1024, "insert_blob streams the file");

    auto fixtureSize = 1024;
    auto sink = new ubyte[fixtureSize];
    int copied;
    check(sqlite_core_get_blob(handle,
        "SELECT data FROM person WHERE id = 2".cstr, sink.ptr,
        cast(int) fixtureSize, &copied) == 0 && copied == fixtureSize,
        "get_blob reads it back");
    check(sink == cast(ubyte[]) read(fixture),
        "byte-for-byte round trip");

    check(sqlite_core_last_insert_rowid(handle) > 0, "last_insert_rowid");

    // ---- 9. transactions ---------------------------------------------
    check(sqlite_core_commit_transaction(handle, err.ptr,
        cast(int) err.length) != 0, "commit without transaction fails");
    check(sqlite_core_begin_transaction(handle, err.ptr,
        cast(int) err.length) == 1, "begin");
    sqlite_core_execute_non_query(handle,
        "INSERT INTO person(name) VALUES ('Temp')".cstr, null, 0, err.ptr,
        cast(int) err.length);
    check(sqlite_core_rollback_transaction(handle, err.ptr,
        cast(int) err.length) == 1, "rollback");

    Param remaining;
    sqlite_core_execute_scalar(handle, "SELECT COUNT(*) FROM person".cstr,
        null, 0, &remaining, err.ptr, cast(int) err.length);
    check(remaining.value.iVal == 3, "the count is back to 3 after rollback");

    // ---- 10. update blob, too big ------------------------------------
    check(sqlite_core_update_blob(handle, "person".cstr, "data".cstr, 2,
        oversize.cstr, 0, &written, err.ptr, cast(int) err.length) == -3,
        "update_blob refuses to exceed the column");

    // ---- 11. open readonly on a missing file -------------------------
    int rcReadonly;
    check(sqlite_core_open_readonly("missing.db".cstr, &rcReadonly) is null
        && rcReadonly == 14, "open missing file fails");

    // ---- 12. multi-statement guard -----------------------------------
    check(sqlite_core_execute_non_query(handle, "SELECT 1; SELECT 2".cstr,
        null, 0, err.ptr, cast(int) err.length) == 21, "multi-statement rejected");

    Param guarded;
    check(sqlite_core_execute_scalar(handle, "SELECT 1; SELECT 2".cstr,
        null, 0, &guarded, err.ptr, cast(int) err.length) == 21,
        "scalar also rejects multi-statement text");

    // ---- 13. the three one-liner diagnostics --------------------------
    // error_code mirrors the *engine's* last result, and the guard above
    // never reaches the engine, so provoke a real engine failure first.
    sqlite_core_execute_non_query(handle, "SELECT * FROM no_such_table".cstr,
        null, 0, err.ptr, cast(int) err.length);
    check(sqlite_core_error_code(handle) != 0, "error_code reports the failure");
    check(sqlite_core_error_code_extended(handle) != 0,
        "error_code_extended reports the failure");
    auto msg = cstrOf(sqlite_core_error_message(handle));
    check(msg.length > 0, "error_message reports the last failure");
    check(sqlite_core_set_busy_timeout(handle, 1000) == 1, "set_busy_timeout");

    // string helpers
    check(take(sqlite_core_string_concat("lib".cstr, "sqlite".cstr)) == "libsqlite",
        "string_concat");
    take(sqlite_core_string_format("%d-%s".cstr, 42, "x".cstr));
    check(cstrOf(sqlite_core_param_clean_prefix(":id".cstr)) == "id",
        "param_clean_prefix strips the prefix");
    check(take(sqlite_core_string_utf8_to_ansi("Ada".cstr)) == "Ada",
        "utf8_to_ansi copies ASCII unchanged");

    // ---- close --------------------------------------------------------
    check(sqlite_core_close(handle) == 1, "close");
    foreach (f; [db, fixture, oversize])
        if (f.exists)
            remove(f);

    writefln("\n%d checks, %d failures", checks, failures);
    return failures;
}

// ---- reader callback state --------------------------------------------
// extern(C) closures do not exist in D, so the callback's state is
// module-level and the example is deliberately single-threaded. §7 of the
// contract is satisfied by returning non-zero to abort; the example asserts
// that the library calls the callback exactly once more, for the row where
// the return is non-zero, and never again.
int seenRows;
int abortedRows;

void resetReader()
{
    seenRows = 0;
    abortedRows = 0;
}

extern (C) int onRow(sqlite3_stmt* stmt, int columns, int hasrows, void* ctx)
{
    if (hasrows != 0)
        seenRows++;
    return 0;
}

extern (C) int onRowAbort(sqlite3_stmt* stmt, int columns, int hasrows,
                          void* ctx)
{
    abortedRows++;
    return 1;
}

// ---- fixture ----------------------------------------------------------
void fixtureWrite(string path, size_t size)
{
    auto buf = new ubyte[size];
    foreach (i; 0 .. size)
        buf[i] = cast(ubyte)(i & 0xFF);
    write(path, buf);
}