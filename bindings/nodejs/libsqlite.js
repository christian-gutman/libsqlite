// libsqlite3 binding for Node.js (koffi). Complete frozen API: 35 symbols.
//
// Install: npm install koffi   (single dependency; prebuilt binaries)
// Run:     node example_full.js <path-to-libsqlite3.dll|so|dylib>

"use strict";

const koffi = require("koffi");

const LIB_CANDIDATES = [
    "libsqlite3.dll",
    "libsqlite3.so",
    "libsqlite3.dylib",
    process.argv[2],
].filter(Boolean);

function loadLib() {
    const path = require("path");
    for (const candidate of LIB_CANDIDATES) {
        const abs = path.isAbsolute(candidate) ? candidate
            : path.join(__dirname, "..", "..", "bin",
                process.platform === "win32" ? "x64-Windows" : "x64-Linux",
                "shared", "Release", candidate);
        if (require("fs").existsSync(abs)) return koffi.load(abs);
    }
    throw new Error("libsqlite3 library not found; pass the path as argv[2]");
}

const lib = loadLib();

// ---- constants --------------------------------------------------------
const SQLITE_OK = 0;
const SQLITE_MISUSE = 21;
const SQLITE_CANTOPEN = 14;
const TYPE_NULL = 0;
const TYPE_INT = 2;
const TYPE_DOUBLE = 4;
const TYPE_TEXT = 6;
const TYPE_BLOB = 8;
const DIRECTION_INPUT = 1;
const DIRECTION_OUTPUT = 2;
const BLOB_TOO_SMALL = -3;

// ---- the parameter struct (mirror of sqlite_core_param_t) ------------
const Param = koffi.struct("sqlite_core_param_t", {
    name: "const char *",
    no_insensitive: "int",
    type: "int",
    Direction: "int",
    value: koffi.union({
        dVal: "double",
        iVal: "int64_t",
        blob_or_text: koffi.struct({
            ptr: "char *",
            len: "int",
            max_len: "int",
        }),
    }),
});

// ---- layout constants for the out-param of execute_scalar ------------
// koffi 2.x cannot read union members back (koffi.decode returns an empty
// object for a union, and decoding every member dereferences whatever the
// library last wrote there), so the out-param is read by hand at the
// offsets koffi reports for the surrounding struct. These asserts are the
// run-time equivalent of the static_asserts in bindings/cpp/libsqlite.hpp.
const PARAM_SIZE = koffi.sizeof(Param);
const OFF_TYPE = koffi.offsetof(Param, "type");
const OFF_VALUE = koffi.offsetof(Param, "value");
// value is the union: iVal/dVal start at OFF_VALUE and blob_or_text.len
// sits at OFF_VALUE + 8, right after the 8-byte pointer.
const OFF_LEN = OFF_VALUE + 8;
const OFF_MAX = OFF_VALUE + 12;
if (PARAM_SIZE !== 40 || OFF_TYPE !== 12 || OFF_VALUE !== 24 ||
    koffi.sizeof("int64_t") !== 8) {
    throw new Error("sqlite_core_param_t layout drifted from this binding: " +
        PARAM_SIZE + "/" + OFF_TYPE + "/" + OFF_VALUE);
}

// ---- the callback prototype (must exist before the function table) ---
const RowCallback = koffi.proto("sqlite_core_row_callback_fn", "int",
    ["void *", "int", "int", "void *"]);

// ---- the 35 functions -------------------------------------------------
const F = {
    version: lib.func("sqlite_core_version", "const char *", []),
    sqlite_version: lib.func("sqlite_core_sqlite_version", "const char *", []),
    error_code: lib.func("sqlite_core_error_code", "int", ["void *"]),
    error_code_extended: lib.func("sqlite_core_error_code_extended", "int", ["void *"]),
    error_message: lib.func("sqlite_core_error_message", "const char *", ["void *"]),
    string_format: lib.func("sqlite_core_string_format", "char *", ["const char *"]),
    string_concat: lib.func("sqlite_core_string_concat", "char *", ["const char *", "const char *"]),
    string_free: lib.func("sqlite_core_string_free", "void", ["const char *"]),
    utf8_to_ansi: lib.func("sqlite_core_string_utf8_to_ansi", "char *", ["const char *"]),
    ansi_to_utf8: lib.func("sqlite_core_string_ansi_to_utf8", "char *", ["const char *"]),
    open: lib.func("sqlite_core_open", "void *", ["const char *", "int *"]),
    open_ex: lib.func("sqlite_core_open_ex", "void *", ["const char *", "int", "int *"]),
    open_readonly: lib.func("sqlite_core_open_readonly", "void *", ["const char *", koffi.out(koffi.pointer("int"))]),
    open_or_create: lib.func("sqlite_core_open_or_create", "void *", ["const char *", "int *"]),
    open_uri_readonly: lib.func("sqlite_core_open_uri_readonly", "void *", ["const char *", "int *"]),
    close: lib.func("sqlite_core_close", "int", ["void *"]),
    is_readonly: lib.func("sqlite_core_is_readonly", "int", ["void *"]),
    last_insert_rowid: lib.func("sqlite_core_last_insert_rowid", "int64_t", ["void *"]),
    set_busy_timeout: lib.func("sqlite_core_set_busy_timeout", "int", ["void *", "int"]),
    param_clean_prefix: lib.func("sqlite_core_param_clean_prefix", "const char *", ["const char *"]),
    execute_command: lib.func("sqlite_core_execute_command", "int", ["void *", "const char *", "char *", "int"]),
    execute_transaction: lib.func("sqlite_core_execute_transaction", "int", ["void *", "const char *", "int", "char *", "int"]),
    execute_non_query: lib.func("sqlite_core_execute_non_query", "int", ["void *", "const char *", koffi.pointer(Param), "int", "char *", "int"]),
    // the out-param is "void *" on purpose: it is manual memory this
    // binding fills and reads by offset (see scalar() below), and koffi
    // refuses to convert a raw Buffer into a struct pointer.
    execute_scalar: lib.func("sqlite_core_execute_scalar", "int", ["void *", "const char *", koffi.pointer(Param), "int", "void *", "char *", "int"]),
    execute_reader: lib.func("sqlite_core_execute_reader", "int", ["void *", "const char *", koffi.pointer(Param), "int", koffi.pointer(RowCallback), "void *", "char *", "int"]),
    begin_transaction: lib.func("sqlite_core_begin_transaction", "int", ["void *", "char *", "int"]),
    commit_transaction: lib.func("sqlite_core_commit_transaction", "int", ["void *", "char *", "int"]),
    rollback_transaction: lib.func("sqlite_core_rollback_transaction", "int", ["void *", "char *", "int"]),
    json_writer_callback: lib.func("sqlite_core_json_writer_callback", "int", ["void *", "int", "int", "void *"]),
    execute_reader_to_json: lib.func("sqlite_core_execute_reader_to_json", "int", ["void *", "const char *", koffi.pointer(Param), "int", koffi.out("char **"), "char *", "int"]),
    insert_json: lib.func("sqlite_core_insert_json", "int", ["void *", "const char *", "const char *", "char *", "int"]),
    update_json: lib.func("sqlite_core_update_json", "int", ["void *", "const char *", "const char *", "const char *", "char *", "int"]),
    get_blob: lib.func("sqlite_core_get_blob", "int", ["void *", "const char *", "void *", "int", koffi.out(koffi.pointer("int"))]),
    insert_blob: lib.func("sqlite_core_insert_blob", "int", ["void *", "const char *", "const char *", "int64_t", "const char *", "int", koffi.out(koffi.pointer("int32_t")), "char *", "int"]),
    update_blob: lib.func("sqlite_core_update_blob", "int", ["void *", "const char *", "const char *", "int64_t", "const char *", "int", koffi.out(koffi.pointer("int32_t")), "char *", "int"]),
};

// module scope, not a method: the example destructures what it needs and a
// destructured method loses `this`
function allocParam(count) {
    return count === undefined ? koffi.alloc(Param, 1) : koffi.alloc(Param, count);
}

// execute_scalar: the out-param is a whole sqlite_core_param_t that the
// caller pre-allocates, and koffi 2.x cannot hand one back as a live object
// - koffi.alloc gives a bare pointer and koffi.decode returns an empty
// object for a union - so this is manual memory, written with koffi.encode
// and read back at the offsets asserted next to the struct above.
//   INT    -> value.iVal, type = TYPE_INT
//   DOUBLE -> value.dVal, type = TYPE_DOUBLE
//   TEXT   -> written into value.blob_or_text.ptr up to max_len, with
//            value.blob_or_text.len as the byte count (no NUL). The library
//            requires max_len > len, so a sink sized exactly to the value is
//            one byte short and the whole value is left unwritten - len
//            stays 0 while the call still succeeds.
//   NULL   -> type = TYPE_NULL and nothing else: an empty result set and a
//            literal NULL are indistinguishable, both with SQLITE_OK.
// The returned object keeps the two buffers alive, so the sink outlives the
// call for as long as the caller inspects the result.
function scalar(handle, sql, params, count, textBuffer) {
    const out = Buffer.alloc(PARAM_SIZE);
    // koffi rejects undefined for an int, so the argument list normalises here
    const n = count === undefined ? 0 : count;
    const p = params === undefined ? null : params;
    const sink = textBuffer || Buffer.alloc(256);
    koffi.encode(out, 0, Param, {
        value: { blob_or_text: { ptr: sink, max_len: sink.length } },
    });
    const err = Buffer.alloc(256);
    const rc = F.execute_scalar(handle, sql, p, n, out, err, err.length);
    const len = out.readInt32LE(OFF_LEN);
    return {
        rc,
        err: rc === SQLITE_OK ? "" : err.toString("utf8"),
        type: out.readInt32LE(OFF_TYPE),
        iVal: out.readBigInt64LE(OFF_VALUE),
        dVal: out.readDoubleLE(OFF_VALUE),
        len,
        max: out.readInt32LE(OFF_MAX),
        text: sink.toString("utf8", 0, Math.max(len, 0)),
        _keep: [out, sink],
    };
}

function updateJson(handle, table, json, keyColumn, err, errLength) {
    return F.update_json(handle, table, json, keyColumn, err, errLength);
}

module.exports = {
    lib, F, Param, RowCallback, koffi,
    // allocates one (count omitted) or count Param instances
    alloc: allocParam,
    // scalar() above; not a method on purpose, see the note there
    scalar,
    updateJson,
    constants: {
        SQLITE_OK, SQLITE_MISUSE, SQLITE_CANTOPEN,
        TYPE_NULL, TYPE_INT, TYPE_DOUBLE, TYPE_TEXT, TYPE_BLOB,
        DIRECTION_INPUT, DIRECTION_OUTPUT, BLOB_TOO_SMALL,
    },
    // the layout asserts, so a caller can check the binding against the
    // library it actually loaded instead of trusting this file
    layout: { PARAM_SIZE, OFF_TYPE, OFF_VALUE, OFF_LEN, OFF_MAX },
    // reads a heap string owned by the SQLite allocator and frees it
    take(ptr) {
        if (!ptr) return "";
        try { return Buffer.from(ptr).toString("utf8"); }
        finally { F.string_free(ptr); }
    },
    // reads a static library string (never freed)
    read(ptr) { return ptr ? Buffer.from(ptr).toString("utf8") : ""; },
};