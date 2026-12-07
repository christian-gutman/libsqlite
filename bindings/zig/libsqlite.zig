//! libsqlite3 binding for Zig. Complete frozen API: 35 symbols.
//!
//! Zig's `extern struct` maps the C layout, union included, so this file
//! declares the API rather than wrapping it: the parameter struct and its
//! union are the C ones, with no reinterpretation of bytes.
//!
//! Build: zig build-exe example_full.zig -lc -L<dir> -lsqlite3
//! Run:   LD_LIBRARY_PATH=<dir> ./example_full

const std = @import("std");

// ---- types, one-to-one with src/sqlite/core/sqlite_core.h ------------

pub const Sqlite3 = opaque {};
pub const Sqlite3Stmt = opaque {};

// on every platform the project builds for, c_longlong is 64 bits
pub const sqlite3_int64 = c_longlong;

pub const TypeNull: c_int = 0;
pub const TypeInt: c_int = 2;
pub const TypeDouble: c_int = 4;
pub const TypeText: c_int = 6;
pub const TypeBlob: c_int = 8;

pub const DirectionInput: c_int = 1;
pub const DirectionOutput: c_int = 2;

pub const SQLITE_OK: c_int = 0;
pub const SQLITE_MISUSE: c_int = 21;
pub const SQLITE_CANTOPEN: c_int = 14;
pub const BLOB_TOO_SMALL: c_int = -3;

/// The union inside sqlite_core_param_t. Which member is live is what
/// `type` says after a call, and that is the rule `Param.value` follows too:
/// Zig's union has the same members in the same offsets, so reading back the
/// one the C code wrote needs no cast and no reinterpretation.
// `extern union` and `extern struct` are expressions in Zig, not
// declarations, so both are bound to a const: the layout keyword and the
// field list are what make them C-compatible.
pub const Value = extern union {
    dVal: f64,
    iVal: sqlite3_int64,
    blob_or_text: extern struct {
        ptr: ?[*]u8,
        len: c_int,
        max_len: c_int,
    },
};

pub const Param = extern struct {
    name: ?[*:0]const u8,
    no_insensitive: c_int,
    type: c_int,
    Direction: c_int,
    value: Value,
};

/// (sqlite3_stmt *, int, int, void *) -> int
pub const RowCallback = *const fn (?*Sqlite3Stmt, c_int, c_int, ?*anyopaque) callconv(.C) c_int;

// ---- the 35 functions of the frozen surface -------------------------

pub extern fn sqlite_core_version() [*:0]const u8;
pub extern fn sqlite_core_sqlite_version() [*:0]const u8;

pub extern fn sqlite_core_error_code(db: ?*Sqlite3) c_int;
pub extern fn sqlite_core_error_code_extended(db: ?*Sqlite3) c_int;
pub extern fn sqlite_core_error_message(db: ?*Sqlite3) [*:0]const u8;

/// Variadic in C, and Zig is one of the few languages here that can call a
/// variadic C function directly: the `...` in the declaration is a real C
/// va_list, so every arity the library supports is reachable.
pub extern fn sqlite_core_string_format(format: [*:0]const u8, ...) ?[*:0]u8;
pub extern fn sqlite_core_string_concat(str1: [*:0]const u8, str2: [*:0]const u8) ?[*:0]u8;
pub extern fn sqlite_core_string_free(input: [*:0]const u8) void;
pub extern fn sqlite_core_string_utf8_to_ansi(utf8_str: [*:0]const u8) ?[*:0]u8;
pub extern fn sqlite_core_string_ansi_to_utf8(ansi_str: [*:0]const u8) ?[*:0]u8;

pub extern fn sqlite_core_open(uripath: [*:0]const u8, out_rc: *c_int) ?*Sqlite3;
pub extern fn sqlite_core_open_ex(uripath: [*:0]const u8, flags: c_int, out_rc: *c_int) ?*Sqlite3;
pub extern fn sqlite_core_open_readonly(uripath: [*:0]const u8, out_rc: *c_int) ?*Sqlite3;
pub extern fn sqlite_core_open_or_create(uripath: [*:0]const u8, out_rc: *c_int) ?*Sqlite3;
pub extern fn sqlite_core_open_uri_readonly(uripath: [*:0]const u8, out_rc: *c_int) ?*Sqlite3;
pub extern fn sqlite_core_close(db: ?*Sqlite3) c_int;
pub extern fn sqlite_core_is_readonly(db: ?*Sqlite3) c_int;
pub extern fn sqlite_core_last_insert_rowid(db: ?*Sqlite3) sqlite3_int64;
pub extern fn sqlite_core_set_busy_timeout(db: ?*Sqlite3, ms: c_int) c_int;

pub extern fn sqlite_core_param_clean_prefix(name: [*:0]const u8) [*:0]const u8;

pub extern fn sqlite_core_execute_command(db: ?*Sqlite3, sql_command: [*:0]const u8, err_buf: ?[*]u8, err_buf_max: c_int) c_int;
pub extern fn sqlite_core_execute_transaction(db: ?*Sqlite3, sql_command: [*:0]const u8, txexpected: c_int, err_buf: ?[*]u8, err_buf_max: c_int) c_int;
pub extern fn sqlite_core_execute_non_query(db: ?*Sqlite3, sql: [*:0]const u8, params: ?[*]Param, paramCount: c_int, err_buf: ?[*]u8, err_buf_max: c_int) c_int;
pub extern fn sqlite_core_execute_scalar(db: ?*Sqlite3, sql: [*:0]const u8, params: ?[*]Param, paramCount: c_int, out_scalar_result: ?*Param, err_buf: ?[*]u8, err_buf_max: c_int) c_int;
pub extern fn sqlite_core_execute_reader(db: ?*Sqlite3, sql: [*:0]const u8, params: ?[*]Param, paramCount: c_int, reader_callback: ?RowCallback, pUserContext: ?*anyopaque, err_buf: ?[*]u8, err_buf_max: c_int) c_int;

pub extern fn sqlite_core_begin_transaction(db: ?*Sqlite3, err_buf: ?[*]u8, err_buf_max: c_int) c_int;
pub extern fn sqlite_core_commit_transaction(db: ?*Sqlite3, err_buf: ?[*]u8, err_buf_max: c_int) c_int;
pub extern fn sqlite_core_rollback_transaction(db: ?*Sqlite3, err_buf: ?[*]u8, err_buf_max: c_int) c_int;

pub extern fn sqlite_core_json_writer_callback(stmt: ?*Sqlite3Stmt, columns: c_int, hasrows: c_int, pUserContext: ?*anyopaque) c_int;
pub extern fn sqlite_core_execute_reader_to_json(db: ?*Sqlite3, sql: [*:0]const u8, params: ?[*]Param, paramCount: c_int, out_json: *?[*:0]u8, err_buf: ?[*]u8, err_buf_max: c_int) c_int;
pub extern fn sqlite_core_insert_json(db: ?*Sqlite3, table_name: [*:0]const u8, json_str: [*:0]const u8, err_buf: ?[*]u8, err_buf_max: c_int) c_int;
pub extern fn sqlite_core_update_json(db: ?*Sqlite3, table_name: [*:0]const u8, json_str: [*:0]const u8, key_column: [*:0]const u8, err_buf: ?[*]u8, err_buf_max: c_int) c_int;

pub extern fn sqlite_core_get_blob(db: ?*Sqlite3, sql: [*:0]const u8, pDestBuffer: ?*anyopaque, maxLen: c_int, pOutCopied: *c_int) c_int;
pub extern fn sqlite_core_insert_blob(db: ?*Sqlite3, table: [*:0]const u8, column: [*:0]const u8, rowid: sqlite3_int64, file_path: [*:0]const u8, chunk_size: c_int, p_out_written: *c_int, err_buf: ?[*]u8, err_buf_max: c_int) c_int;
pub extern fn sqlite_core_update_blob(db: ?*Sqlite3, table: [*:0]const u8, column: [*:0]const u8, rowid: sqlite3_int64, file_path: [*:0]const u8, chunk_size: c_int, p_out_written: *c_int, err_buf: ?[*]u8, err_buf_max: c_int) c_int;

// ---- helpers (Zig side; none of these touch the library) -------------

/// Reads a library-owned heap string and frees it.
///
/// The result has to be **allocated**, not sliced: std.mem.span() only builds
/// a pointer-plus-length view of the library's buffer, so returning it
/// directly hands back a slice over memory sqlite_core_string_free has just
/// released - the string looks right at first and is garbage by the time it is
/// printed. Every other binding here copies, and Zig is no exception.
pub fn take(allocator: std.mem.Allocator, ptr: ?[*:0]u8) ?[:0]const u8 {
    const p = ptr orelse return null;
    const copied = std.mem.span(@as([*:0]const u8, @ptrCast(p)));
    defer sqlite_core_string_free(p);
    return allocator.dupeZ(u8, copied) catch @panic("OOM");
}

/// Reads a static library string; never freed.
pub fn read(ptr: [*:0]const u8) [:0]const u8 {
    return std.mem.span(ptr);
}

/// The error buffer: one per call, because the API never keeps the pointer.
pub const ERR_SIZE = 256;
pub fn errbuf() [ERR_SIZE]u8 {
    return [_]u8{0} ** ERR_SIZE;
}
pub fn errtext(buf: []const u8) []const u8 {
    return std.mem.sliceTo(buf, 0);
}

/// A NUL-terminated copy that stays alive: Allocator.dupeZ hands back memory
/// owned by the caller, so the caller decides when it ends.
pub fn cstr(allocator: std.mem.Allocator, s: []const u8) [*:0]const u8 {
    return allocator.dupeZ(u8, s) catch @panic("OOM");
}

/// Builds a parameter whose value is an integer.
pub fn intParam(name: []const u8, value: sqlite3_int64) Param {
    return Param{
        .name = cstr(std.heap.page_allocator, name),
        .no_insensitive = 0,
        .type = TypeInt,
        .Direction = DirectionInput,
        .value = .{ .iVal = value },
    };
}

/// Builds a parameter whose value is TEXT: the bytes are copied into
/// allocator-owned, NUL-terminated memory, so they outlive the call.
pub fn textParam(name: []const u8, value: []const u8) Param {
    return Param{
        .name = cstr(std.heap.page_allocator, name),
        .no_insensitive = 0,
        .type = TypeText,
        .Direction = DirectionInput,
        .value = .{ .blob_or_text = .{
            .ptr = @constCast(cstr(std.heap.page_allocator, value)),
            .len = -1,
            .max_len = 0,
        } },
    };
}

/// The out-parameter execute_scalar writes into, pre-set for a TEXT
/// destination of `sink` bytes. `zeroes` is the whole point: the library does
/// not clear what it does not write, so an uninitialised record reads back as
/// garbage in every field the call left alone.
pub fn outParam(sink: []u8) Param {
    return Param{
        .name = null,
        .no_insensitive = 0,
        .type = TypeNull,
        .Direction = DirectionInput,
        .value = .{ .blob_or_text = .{
            .ptr = if (sink.len == 0) null else sink.ptr,
            .len = 0,
            .max_len = @intCast(sink.len),
        } },
    };
}