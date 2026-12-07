-- libsqlite3 binding for Lua / LuaJIT. Complete frozen API: 35 symbols.
--
-- LuaJIT's FFI parses C declarations, so the block below is the real
-- signature of every symbol in src/sqlite/core/sqlite.def - including the
-- sqlite_core_param_t union, which most script engines cannot express and
-- which is why execute_scalar is not a special case here.
--
-- Run: luajit example_full.lua <path-to-libsqlite3.so|dll|dylib>
--
-- Requires LuaJIT (the FFI module does not exist in PUC Lua).

local ffi = require("ffi")

ffi.cdef([[
/* ---- types, kept one-to-one with src/sqlite/core/sqlite_core.h ---- */
typedef struct sqlite3 sqlite3;
typedef struct sqlite3_stmt sqlite3_stmt;
typedef long long sqlite3_int64;

typedef enum {
    SQLITE_CORE_TYPE_NULL = 0,
    SQLITE_CORE_TYPE_INT = 2,
    SQLITE_CORE_TYPE_DOUBLE = 4,
    SQLITE_CORE_TYPE_TEXT = 6,
    SQLITE_CORE_TYPE_BLOB = 8
} sqlite_core_param_type_t;

typedef enum {
    SQLITE_CORE_DIRECTION_INPUT = 1,
    SQLITE_CORE_DIRECTION_OUTPUT = 2,
    SQLITE_CORE_DIRECTION_INPUTOUTPUT = 3
} sqlite_core_param_direction_t;

typedef struct {
    const char *name;
    int no_insensitive;
    sqlite_core_param_type_t type;
    sqlite_core_param_direction_t Direction;
    union {
        double dVal;
        sqlite3_int64 iVal;
        struct {
            char *ptr;
            int len;
            int max_len;
        } blob_or_text;
    } value;
} sqlite_core_param_t;

typedef int (*sqlite_core_row_callback_fn)(
    sqlite3_stmt *stmt,
    int columns,
    int hasrows,
    void *pUserContext);

/* ---- the 35 functions of the frozen surface ---------------------- */
const char *sqlite_core_version();
const char *sqlite_core_sqlite_version();

int sqlite_core_error_code(sqlite3 *db);
int sqlite_core_error_code_extended(sqlite3 *db);
const char *sqlite_core_error_message(sqlite3 *db);

char *sqlite_core_string_format(const char *format, ...);
char *sqlite_core_string_concat(const char *str1, const char *str2);
void sqlite_core_string_free(const char *input);
char *sqlite_core_string_utf8_to_ansi(const char *utf8_str);
char *sqlite_core_string_ansi_to_utf8(const char *ansi_str);

sqlite3 *sqlite_core_open(const char *uripath, int *out_rc);
sqlite3 *sqlite_core_open_ex(const char *uripath, int flags, int *out_rc);
sqlite3 *sqlite_core_open_readonly(const char *uripath, int *out_rc);
sqlite3 *sqlite_core_open_or_create(const char *uripath, int *out_rc);
sqlite3 *sqlite_core_open_uri_readonly(const char *uripath, int *out_rc);
int sqlite_core_close(sqlite3 *db);
int sqlite_core_is_readonly(sqlite3 *db);
sqlite3_int64 sqlite_core_last_insert_rowid(sqlite3 *db);
int sqlite_core_set_busy_timeout(sqlite3 *db, int ms);

const char *sqlite_core_param_clean_prefix(const char *name);

int sqlite_core_execute_command(sqlite3 *db, const char *sql_command,
                                char *err_buf, int err_buf_max);
int sqlite_core_execute_transaction(sqlite3 *db, const char *sql_command,
                                    int txexpected, char *err_buf,
                                    int err_buf_max);
int sqlite_core_execute_non_query(sqlite3 *db, const char *sql,
                                  sqlite_core_param_t *params, int paramCount,
                                  char *err_buf, int err_buf_max);
int sqlite_core_execute_scalar(sqlite3 *db, const char *sql,
                               sqlite_core_param_t *params, int paramCount,
                               sqlite_core_param_t *out_scalar_result,
                               char *err_buf, int err_buf_max);
int sqlite_core_execute_reader(sqlite3 *db, const char *sql,
                               sqlite_core_param_t *params, int paramCount,
                               sqlite_core_row_callback_fn reader_callback,
                               void *pUserContext, char *err_buf,
                               int err_buf_max);

int sqlite_core_begin_transaction(sqlite3 *db, char *err_buf, int err_buf_max);
int sqlite_core_commit_transaction(sqlite3 *db, char *err_buf,
                                   int err_buf_max);
int sqlite_core_rollback_transaction(sqlite3 *db, char *err_buf,
                                     int err_buf_max);

int sqlite_core_json_writer_callback(sqlite3_stmt *stmt, int columns,
                                     int hasrows, void *pUserContext);
int sqlite_core_execute_reader_to_json(sqlite3 *db, const char *sql,
                                       sqlite_core_param_t *params,
                                       int paramCount, char **out_json,
                                       char *err_buf, int err_buf_max);
int sqlite_core_insert_json(sqlite3 *db, const char *table_name,
                            const char *json_str, char *err_buf,
                            int err_buf_max);
int sqlite_core_update_json(sqlite3 *db, const char *table_name,
                            const char *json_str, const char *key_column,
                            char *err_buf, int err_buf_max);

int sqlite_core_get_blob(sqlite3 *db, const char *sql, void *pDestBuffer,
                         int maxLen, int *pOutCopied);
int sqlite_core_insert_blob(sqlite3 *db, const char *table, const char *column,
                            sqlite3_int64 rowid, const char *file_path,
                            int chunk_size, int *p_out_written, char *err_buf,
                            int err_buf_max);
int sqlite_core_update_blob(sqlite3 *db, const char *table, const char *column,
                            sqlite3_int64 rowid, const char *file_path,
                            int chunk_size, int *p_out_written, char *err_buf,
                            int err_buf_max);
]])

-- ---- loading ------------------------------------------------------
local CANDIDATES = {
    "libsqlite3.so",
    "libsqlite3.dll",
    "libsqlite3.dylib",
    arg[1],
}

local function load_lib()
    for i = 1, #CANDIDATES do
        local candidate = CANDIDATES[i]
        if candidate and candidate ~= "" then
            local abs = candidate
            if candidate:sub(1, 1) ~= "/" and candidate:sub(2, 2) ~= ":" then
                -- relative to bin/<platform>/shared/Release, as the other
                -- script bindings do
                local plat = ffi.os == "Windows" and "x64-Windows"
                    or (ffi.os == "OSX" and "x64-macOS" or "x64-Linux")
                abs = debug.getinfo(1, "S").source:match("@(.*)/")
                    .. "/../../bin/" .. plat .. "/shared/Release/" .. candidate
            end
            local ok, lib = pcall(ffi.load, abs)
            if ok then return lib end
        end
    end
    error("libsqlite3 library not found; pass the path as argv[1]")
end

local M = { lib = load_lib() }

-- ---- constants ----------------------------------------------------
M.SQLITE_OK = 0
M.SQLITE_MISUSE = 21
M.SQLITE_CANTOPEN = 14
M.TYPE_NULL = 0
M.TYPE_INT = 2
M.TYPE_DOUBLE = 4
M.TYPE_TEXT = 6
M.TYPE_BLOB = 8
M.DIRECTION_INPUT = 1
M.DIRECTION_OUTPUT = 2
M.BLOB_TOO_SMALL = -3

-- ---- helpers ------------------------------------------------------
local lib = M.lib

-- error buffer: one per call is the cheap option and there is no aliasing
-- risk, because sqlite_core_* never keep the pointer.
function M.errbuf(size)
    return ffi.new("char[?]", size or 256)
end

function M.errtext(buf)
    return ffi.string(buf)
end

-- a stack of Param structs, mirroring sqlite_core_param_t. Named
-- parameters are the documented way to bind values.
--   M.params{ {name="id", type=M.TYPE_INT, iVal=42}, ... }
--
-- iVal takes a Lua number (integer-valued) or an int64 cdata; text takes a
-- plain Lua string or a char[] buffer; dVal a double.
function M.params(list)
    local n = #list
    local out = ffi.new("sqlite_core_param_t[?]", n)
    for i = 1, n do
        local spec = list[i]
        local p = out[i - 1]
        if spec.name then
            p.name = ffi.new("char[?]", #spec.name + 1, spec.name)
        end
        p.no_insensitive = spec.no_insensitive or 0
        p.type = spec.type or M.TYPE_NULL
        p.Direction = spec.Direction or M.DIRECTION_INPUT
        if spec.buf then
            p.value.blob_or_text.ptr = spec.buf
            p.value.blob_or_text.len = spec.len or -1
            p.value.blob_or_text.max_len = spec.max_len or 0
        elseif spec.text ~= nil then
            local s = tostring(spec.text)
            local buf = ffi.new("char[?]", #s + 1, s)
            p.value.blob_or_text.ptr = buf
            p.value.blob_or_text.len = -1
            p.value.blob_or_text.max_len = 0
            -- the buffer must outlive the call: keep it on the returned
            -- list, which the caller holds for the duration of the call
            spec._buf = buf
        elseif spec.iVal ~= nil then
            p.value.iVal = spec.iVal
        elseif spec.dVal ~= nil then
            p.value.dVal = spec.dVal
        end
    end
    return out
end

-- heap string returned by the library: read it, then free it.
function M.take(ptr)
    if ptr == nil then return nil end
    local s = ffi.string(ptr)
    lib.sqlite_core_string_free(ptr)
    return s
end

-- static library string (version, error text): never freed.
function M.read(ptr)
    if ptr == nil then return nil end
    return ffi.string(ptr)
end

-- The callback entry point. LuaJIT turns a Lua function into a C function
-- pointer with ffi.cast: the cast target is the pointer type itself, NOT
-- that type plus "*" - "sqlite_core_row_callback_fn *" is a pointer to a
-- pointer and ffi.cast refuses the function with
-- "cannot convert 'function' to 'int (**)()'".
--
-- The cast keeps the Lua function alive for as long as the cdata exists, so
-- the caller holds the result for the duration of the call.
function M.cast_row_callback(fn)
    return ffi.cast("sqlite_core_row_callback_fn", fn)
end

-- The library's own JSON writer callback, exposed by its own address: the
-- second of the two callback entry points the frozen API has.
function M.json_writer()
    return lib.sqlite_core_json_writer_callback
end

return M