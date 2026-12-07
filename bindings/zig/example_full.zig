//! Canonical libsqlite3 flow in Zig (see bindings/README.md, CONTRACT.md).
//!
//! Build: zig build-exe example_full.zig -lc -L<dir> -lsqlite3
//! Run:   LD_LIBRARY_PATH=<dir> ./example_full
//! Exit code = number of failed checks (0 on success).

const std = @import("std");
const lib = @import("libsqlite.zig");

var checks: u32 = 0;
var failures: u32 = 0;

fn check(cond: bool, msg: []const u8) void {
    checks += 1;
    std.debug.print("{s}{s}\n", .{ if (cond) "  ok   - " else "  FAIL - ", msg });
    if (!cond) failures += 1;
}

// Callback state. Module-level because Zig functions cannot capture.
var seen: u32 = 0;
var stopped: u32 = 0;

fn onRow(_: ?*lib.Sqlite3Stmt, _: c_int, hasrows: c_int, _: ?*anyopaque) callconv(.C) c_int {
    if (hasrows != 0) seen += 1;
    return 0;
}

fn onRowAbort(_: ?*lib.Sqlite3Stmt, _: c_int, _: c_int, _: ?*anyopaque) callconv(.C) c_int {
    stopped += 1;
    return 1;
}

pub fn main() !void {
    const stdout = std.io.getStdOut();
    var buf: [4096]u8 = undefined;
    _ = &buf;
    _ = stdout;

    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    const db = "zig_demo.db";
    const fixture = "zig_fixture.bin";
    const oversize = "zig_oversize.bin";
    for ([_][]const u8{ db, fixture, oversize }) |f| {
        std.fs.cwd().deleteFile(f) catch {};
    }
    try fixtureWrite(fixture, 1024);
    try fixtureWrite(oversize, 2048);

    std.debug.print("libsqlite3 Zig binding\n", .{});
    std.debug.print("  library {s} / engine {s}\n", .{ lib.read(lib.sqlite_core_version()), lib.read(lib.sqlite_core_sqlite_version()) });

    // ---- 1. open ----------------------------------------------------
    var rc: c_int = 0;
    const handle = lib.sqlite_core_open_or_create(db, &rc);
    check(handle != null and rc == lib.SQLITE_OK, "open_or_create");

    var err = lib.errbuf();

    // ---- 2. DDL -----------------------------------------------------
    check(lib.sqlite_core_execute_command(handle,
        "CREATE TABLE person(id INTEGER PRIMARY KEY, name TEXT, data BLOB)",
        &err, lib.ERR_SIZE) == lib.SQLITE_OK, "create table");

    // ---- 3. named parameters ----------------------------------------
    var params = [_]lib.Param{
        lib.intParam("id", 42),
        lib.textParam("name", "Ada"),
    };
    check(lib.sqlite_core_execute_non_query(handle,
        "INSERT INTO person(id, name) VALUES (:id, :name)",
        &params, 2, &err, lib.ERR_SIZE) == 1, "named parameter insert");

    // ---- 4. reader --------------------------------------------------
    // The callbacks are module-level, not nested: a Zig function cannot
    // capture anything, so the counters they increment have to live beside
    // them. The example is therefore deliberately single-threaded, which is
    // the same trade-off the D and Rust bindings make.
    seen = 0;
    const rows = lib.sqlite_core_execute_reader(handle,
        "SELECT id, name FROM person ORDER BY id", null, 0, &onRow, null,
        &err, lib.ERR_SIZE);
    check(rows == 1 and seen == 1, "reader visits the row");

    stopped = 0;
    _ = lib.sqlite_core_execute_reader(handle,
        "SELECT id, name FROM person ORDER BY id", null, 0, &onRowAbort, null,
        &err, lib.ERR_SIZE);
    check(stopped == 1, "a non-zero callback return aborts the reader");

    // ---- 5. scalar --------------------------------------------------
    var scalar = lib.outParam(&[_]u8{});
    const s1 = lib.sqlite_core_execute_scalar(handle,
        "SELECT COUNT(*) FROM person", null, 0, &scalar, &err, lib.ERR_SIZE);
    check(s1 == lib.SQLITE_OK and scalar.type == lib.TypeInt and
        scalar.value.iVal == 1, "scalar counts rows");

    var empty = lib.outParam(&[_]u8{});
    const s2 = lib.sqlite_core_execute_scalar(handle,
        "SELECT name FROM person WHERE 1 = 0", null, 0, &empty, &err, lib.ERR_SIZE);
    check(s2 == lib.SQLITE_OK and empty.type == lib.TypeNull,
        "scalar over an empty result set is SQLITE_OK with TYPE_NULL");

    var dbl = lib.outParam(&[_]u8{});
    _ = lib.sqlite_core_execute_scalar(handle, "SELECT 2.5", null, 0,
        &dbl, &err, lib.ERR_SIZE);
    check(dbl.type == lib.TypeDouble and dbl.value.dVal == 2.5,
        "scalar reads a DOUBLE");

    // TEXT: the library needs max_len > len and NUL-terminates without
    // counting the NUL, so a sink sized exactly to the value is one byte short
    var textSink = [_]u8{0} ** 256;
    var textScalar = lib.outParam(&textSink);
    _ = lib.sqlite_core_execute_scalar(handle,
        "SELECT name FROM person WHERE id = 42", null, 0, &textScalar,
        &err, lib.ERR_SIZE);
    const textLen = textScalar.value.blob_or_text.len;
    const textValue = textSink[0..@intCast(textLen)];
    check(textScalar.type == lib.TypeText and textLen == 3 and
        std.mem.eql(u8, textValue, "Ada"), "scalar reads TEXT");

    var tight = [_]u8{0} ** 3;
    var tightScalar = lib.outParam(&tight);
    _ = lib.sqlite_core_execute_scalar(handle,
        "SELECT name FROM person WHERE id = 42", null, 0, &tightScalar,
        &err, lib.ERR_SIZE);
    check(tightScalar.value.blob_or_text.len == 0,
        "a sink sized to the value leaves it unwritten");

    // ---- 6. reader to json ------------------------------------------
    var jsonOut: ?[*:0]u8 = null;
    const rowsJson = lib.sqlite_core_execute_reader_to_json(handle,
        "SELECT id, name FROM person ORDER BY id", null, 0, &jsonOut,
        &err, lib.ERR_SIZE);
    const doc = lib.take(allocator, jsonOut) orelse "";
    check(rowsJson == 1 and doc.len > 0 and doc[0] == '[' and
        std.mem.indexOf(u8, doc, "\"id\": 42") != null and
        std.mem.indexOf(u8, doc, "\"name\": \"Ada\"") != null, "reader to json");
    std.debug.print("  json: {s}\n", .{doc});

    // ---- 7. insert json ---------------------------------------------
    check(lib.sqlite_core_insert_json(handle, "person",
        "[{\"id\": 2, \"name\": \"Line1\"}, {\"id\": 3, \"name\": \"Line2\"}]",
        &err, lib.ERR_SIZE) == 2, "insert_json batch");

    check(lib.sqlite_core_update_json(handle, "person",
        "[{\"id\": 2, \"name\": \"Updated\"}, {\"id\": 3, \"name\": \"Updated\"}]",
        "id", &err, lib.ERR_SIZE) == 2, "update_json batch");

    var updated = lib.outParam(&[_]u8{});
    const updatedRc = lib.sqlite_core_execute_scalar(handle,
        "SELECT COUNT(*) FROM person WHERE name = 'Updated'",
        null, 0, &updated, &err, lib.ERR_SIZE);
    check(updatedRc == lib.SQLITE_OK and updated.value.iVal == 2,
        "update_json updated both rows");

    // ---- 8. blob write / read ---------------------------------------
    var written: c_int = 0;
    check(lib.sqlite_core_insert_blob(handle, "person", "data", 2, fixture,
        0, &written, &err, lib.ERR_SIZE) == 1024 and written == 1024,
        "insert_blob streams the file");

    var sink = try allocator.alloc(u8, 1024);
    defer allocator.free(sink);
    var copied: c_int = 0;
    const r9 = lib.sqlite_core_get_blob(handle,
        "SELECT data FROM person WHERE id = 2", sink.ptr, 1024, &copied);
    const original = try std.fs.cwd().readFileAlloc(allocator, fixture, 1 << 20);
    defer allocator.free(original);
    check(r9 == lib.SQLITE_OK and copied == 1024, "get_blob reads it back");
    check(std.mem.eql(u8, sink[0..@intCast(copied)], original),
        "byte-for-byte round trip");

    check(lib.sqlite_core_last_insert_rowid(handle) > 0, "last_insert_rowid");

    // ---- 9. transactions --------------------------------------------
    check(lib.sqlite_core_commit_transaction(handle, &err, lib.ERR_SIZE) != lib.SQLITE_OK,
        "commit without transaction fails");
    check(lib.sqlite_core_begin_transaction(handle, &err, lib.ERR_SIZE) == 1, "begin");
    _ = lib.sqlite_core_execute_non_query(handle,
        "INSERT INTO person(name) VALUES ('Temp')", null, 0, &err, lib.ERR_SIZE);
    check(lib.sqlite_core_rollback_transaction(handle, &err, lib.ERR_SIZE) == 1, "rollback");

    var remaining = lib.outParam(&[_]u8{});
    _ = lib.sqlite_core_execute_scalar(handle, "SELECT COUNT(*) FROM person",
        null, 0, &remaining, &err, lib.ERR_SIZE);
    check(remaining.value.iVal == 3, "the count is back to 3 after rollback");

    // ---- 10. update blob, too big -----------------------------------
    check(lib.sqlite_core_update_blob(handle, "person", "data", 2, oversize,
        0, &written, &err, lib.ERR_SIZE) == lib.BLOB_TOO_SMALL,
        "update_blob refuses to exceed the column");

    // ---- 11. open readonly on a missing file -------------------------
    var rcMissing: c_int = 0;
    check(lib.sqlite_core_open_readonly("missing.db", &rcMissing) == null and
        rcMissing == lib.SQLITE_CANTOPEN, "open missing file fails");

    // ---- 12. multi-statement guard ----------------------------------
    check(lib.sqlite_core_execute_non_query(handle, "SELECT 1; SELECT 2",
        null, 0, &err, lib.ERR_SIZE) == lib.SQLITE_MISUSE, "multi-statement rejected");

    var guarded = lib.outParam(&[_]u8{});
    check(lib.sqlite_core_execute_scalar(handle, "SELECT 1; SELECT 2",
        null, 0, &guarded, &err, lib.ERR_SIZE) == lib.SQLITE_MISUSE,
        "scalar also rejects multi-statement text");

    // ---- 13. the three one-liner diagnostics -------------------------
    // error_code mirrors the *engine's* last result, and the guard above
    // never reaches the engine, so provoke a real engine failure first.
    _ = lib.sqlite_core_execute_non_query(handle, "SELECT * FROM no_such_table",
        null, 0, &err, lib.ERR_SIZE);
    check(lib.sqlite_core_error_code(handle) != 0, "error_code reports the failure");
    check(lib.sqlite_core_error_code_extended(handle) != 0,
        "error_code_extended reports the failure");
    check(lib.read(lib.sqlite_core_error_message(handle)).len > 0,
        "error_message reports the last failure");
    check(lib.sqlite_core_set_busy_timeout(handle, 1000) == 1, "set_busy_timeout");

    // string helpers - the variadic call, with a real C va_list. The literals
    // are cast on purpose: Zig refuses an untyped integer or float argument to
    // a variadic function, because the C promotion rule is not something it
    // will guess for you.
    const joined = lib.take(allocator, lib.sqlite_core_string_concat("lib", "sqlite"));
    check(joined != null and std.mem.eql(u8, joined.?, "libsqlite"), "string_concat");
    const fmtArg = "x";
    _ = lib.take(allocator, lib.sqlite_core_string_format("%d-%s", @as(c_int, 42), fmtArg));
    check(std.mem.eql(u8, lib.read(lib.sqlite_core_param_clean_prefix(":id")), "id"),
        "param_clean_prefix strips the prefix");
    const ansi = lib.take(allocator, lib.sqlite_core_string_utf8_to_ansi("Ada"));
    check(ansi != null and std.mem.eql(u8, ansi.?, "Ada"),
        "utf8_to_ansi copies ASCII unchanged");

    // ---- close -------------------------------------------------------
    check(lib.sqlite_core_close(handle) == 1, "close");
    for ([_][]const u8{ db, fixture, oversize }) |f| {
        std.fs.cwd().deleteFile(f) catch {};
    }

    std.debug.print("\n{d} checks, {d} failures\n", .{ checks, failures });
    std.process.exit(if (failures > 0) 1 else 0);
}

fn fixtureWrite(path: []const u8, size: usize) !void {
    var file = try std.fs.cwd().createFile(path, .{});
    defer file.close();
    const bytes = try std.heap.page_allocator.alloc(u8, size);
    defer std.heap.page_allocator.free(bytes);
    for (bytes, 0..) |*b, i| b.* = @intCast(i & 0xFF);
    try file.writeAll(bytes);
}