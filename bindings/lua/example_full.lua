-- Canonical libsqlite3 flow in Lua (see bindings/README.md, CONTRACT.md).
--
-- Run:      luajit example_full.lua <path-to-libsqlite3.so|dll|dylib>
-- Exit code = number of failed checks (0 on success).

local M = require("libsqlite")
local ffi = require("ffi")

local checks, failures = 0, 0
local function check(cond, msg)
    checks = checks + 1
    print((cond and "  ok   - " or "  FAIL - ") .. msg)
    if not cond then failures = failures + 1 end
end

local lib = M.lib
local function file_exists(path)
    local fh = io.open(path, "rb")
    if fh then fh:close() return true end
    return false
end

local db = "lua_demo.db"
local fixture = "lua_fixture.bin"
local oversize = "lua_oversize.bin"
for _, f in ipairs({ db, fixture, oversize }) do
    if file_exists(f) then os.remove(f) end
end
-- 1024 bytes with embedded 0x00, so a C-string read would stop early
local function fixture_write(path, size)
    local fh = assert(io.open(path, "wb"))
    local bytes = {}
    for i = 1, size do bytes[i] = string.char(i % 256) end
    fh:write(table.concat(bytes))
    fh:close()
end
fixture_write(fixture, 1024)
fixture_write(oversize, 2048)

print("libsqlite3 Lua binding")
print("  library " .. M.read(lib.sqlite_core_version()) ..
      " / engine " .. M.read(lib.sqlite_core_sqlite_version()))

-- ---- 1. open ------------------------------------------------------
local rc = ffi.new("int[1]")
local handle = lib.sqlite_core_open_or_create(db, rc)
check(handle ~= nil and rc[0] == M.SQLITE_OK, "open_or_create")

local err = M.errbuf()

-- ---- 2. DDL -------------------------------------------------------
check(lib.sqlite_core_execute_command(handle,
    "CREATE TABLE person(id INTEGER PRIMARY KEY, name TEXT, data BLOB)",
    err, 256) == M.SQLITE_OK, "create table")

-- ---- 3. named parameters -----------------------------------------
local inserted = lib.sqlite_core_execute_non_query(handle,
    "INSERT INTO person(id, name) VALUES (:id, :name)",
    M.params({
        { name = "id", type = M.TYPE_INT, iVal = 42 },
        { name = "name", type = M.TYPE_TEXT, text = "Ada" },
    }), 2, err, 256)
check(inserted == 1, "named parameter insert")

-- ---- 4. reader ----------------------------------------------------
local seen = 0
local row_cb = M.cast_row_callback(function(stmt, columns, hasrows, ctx)
    if hasrows ~= 0 then seen = seen + 1 end
    return 0
end)
local rows = lib.sqlite_core_execute_reader(handle,
    "SELECT id, name FROM person ORDER BY id", nil, 0, row_cb, nil, err, 256)
check(rows == 1 and seen == 1, "reader visits the row")

-- a non-zero callback return aborts the iteration (CONTRACT.md §7)
local stopped = 0
local stop_cb = M.cast_row_callback(function(stmt, columns, hasrows, ctx)
    stopped = stopped + 1
    return 1
end)
lib.sqlite_core_execute_reader(handle,
    "SELECT id, name FROM person ORDER BY id", nil, 0, stop_cb, nil, err, 256)
check(stopped == 1, "a non-zero callback return aborts the reader")

-- ---- 5. scalar ----------------------------------------------------
local scalar = ffi.new("sqlite_core_param_t[1]")
local s1 = lib.sqlite_core_execute_scalar(handle,
    "SELECT COUNT(*) FROM person", nil, 0, scalar, err, 256)
check(s1 == M.SQLITE_OK and scalar[0].type == M.TYPE_INT and
      scalar[0].value.iVal == 1, "scalar counts rows")

-- an aggregate always returns a row, so the empty case needs a column query
local s2 = ffi.new("sqlite_core_param_t[1]")
local rc2 = lib.sqlite_core_execute_scalar(handle,
    "SELECT name FROM person WHERE 1 = 0", nil, 0, s2, err, 256)
check(rc2 == M.SQLITE_OK and s2[0].type == M.TYPE_NULL,
    "scalar over an empty result set is SQLITE_OK with TYPE_NULL")

local s3 = ffi.new("sqlite_core_param_t[1]")
lib.sqlite_core_execute_scalar(handle, "SELECT 2.5", nil, 0, s3, err, 256)
check(s3[0].type == M.TYPE_DOUBLE and s3[0].value.dVal == 2.5,
    "scalar reads a DOUBLE")

-- TEXT: the library needs max_len > len, and it writes len without the NUL
-- while still NUL-terminating, so a sink sized to the value is one byte short
local text_sink = ffi.new("char[256]")
local s4 = ffi.new("sqlite_core_param_t[1]")
s4[0].value.blob_or_text.ptr = text_sink
s4[0].value.blob_or_text.max_len = 256
lib.sqlite_core_execute_scalar(handle, "SELECT name FROM person WHERE id = 42",
    nil, 0, s4, err, 256)
check(s4[0].type == M.TYPE_TEXT and s4[0].value.blob_or_text.len == 3 and
      ffi.string(text_sink, s4[0].value.blob_or_text.len) == "Ada",
    "scalar reads TEXT")

local tight = ffi.new("char[3]")
local s5 = ffi.new("sqlite_core_param_t[1]")
s5[0].value.blob_or_text.ptr = tight
s5[0].value.blob_or_text.max_len = 3
lib.sqlite_core_execute_scalar(handle, "SELECT name FROM person WHERE id = 42",
    nil, 0, s5, err, 256)
check(s5[0].type == M.TYPE_TEXT and
      s5[0].value.blob_or_text.len == 0,
    "a sink sized to the value leaves it unwritten")

-- ---- 6. reader to json -------------------------------------------
local json_out = ffi.new("char *[1]")
rows = lib.sqlite_core_execute_reader_to_json(handle,
    "SELECT id, name FROM person ORDER BY ID", nil, 0, json_out, err, 256)
local doc = M.take(json_out[0])
check(rows == 1 and doc ~= nil and doc:sub(1, 1) == "[" and
      doc:find('"id": 42', 1, true) ~= nil and
      doc:find('"name": "Ada"', 1, true) ~= nil, "reader to json")
print("  json: " .. tostring(doc))

-- ---- 7. insert json ----------------------------------------------
check(lib.sqlite_core_insert_json(handle, "person",
    '[{"id": 2, "name": "Line1"}, {"id": 3, "name": "Line2"}]',
    err, 256) == 2, "insert_json batch")

-- ---- 7b. update json ---------------------------------------------
check(lib.sqlite_core_update_json(handle, "person",
    '[{"id": 2, "name": "Updated"}, {"id": 3, "name": "Updated"}]', "id",
    err, 256) == 2, "update_json batch")

local updated_count = ffi.new("sqlite_core_param_t[1]")
lib.sqlite_core_execute_scalar(handle,
    "SELECT COUNT(*) FROM person WHERE name = 'Updated'",
    nil, 0, updated_count, err, 256)
check(updated_count[0].value.iVal == 2, "update_json updated both rows")

-- ---- 8. blob write / read ----------------------------------------
local written = ffi.new("int[1]")
check(lib.sqlite_core_insert_blob(handle, "person", "data", 2, fixture, 0,
    written, err, 256) == 1024 and written[0] == 1024,
    "insert_blob streams the file")

local fixture_size = 1024
local sink = ffi.new("char[?]", fixture_size)
local copied = ffi.new("int[1]")
check(lib.sqlite_core_get_blob(handle, "SELECT data FROM person WHERE id = 2",
    sink, fixture_size, copied) == M.SQLITE_OK and copied[0] == fixture_size,
    "get_blob reads it back")
local original = assert(io.open(fixture, "rb")):read("*a")
check(ffi.string(sink, copied[0]) == original, "byte-for-byte round trip")

check(lib.sqlite_core_last_insert_rowid(handle) > 0, "last_insert_rowid")

-- ---- 9. transactions ---------------------------------------------
check(lib.sqlite_core_commit_transaction(handle, err, 256) ~= M.SQLITE_OK,
    "commit without transaction fails")
check(lib.sqlite_core_begin_transaction(handle, err, 256) == 1, "begin")
lib.sqlite_core_execute_non_query(handle,
    "INSERT INTO person(name) VALUES ('Temp')", nil, 0, err, 256)
check(lib.sqlite_core_rollback_transaction(handle, err, 256) == 1, "rollback")

local remaining = ffi.new("sqlite_core_param_t[1]")
lib.sqlite_core_execute_scalar(handle, "SELECT COUNT(*) FROM person",
    nil, 0, remaining, err, 256)
check(remaining[0].value.iVal == 3, "the count is back to 3 after rollback")

-- ---- 10. update blob, too big ------------------------------------
check(lib.sqlite_core_update_blob(handle, "person", "data", 2, oversize, 0,
    written, err, 256) == M.BLOB_TOO_SMALL,
    "update_blob refuses to exceed the column")

-- ---- 11. open readonly on a missing file ------------------------
local rc_readonly = ffi.new("int[1]")
check(lib.sqlite_core_open_readonly("missing.db", rc_readonly) == nil and
      rc_readonly[0] == M.SQLITE_CANTOPEN, "open missing file fails")

-- ---- 12. multi-statement guard ----------------------------------
check(lib.sqlite_core_execute_non_query(handle, "SELECT 1; SELECT 2",
    nil, 0, err, 256) == M.SQLITE_MISUSE, "multi-statement rejected")
-- the same guard, from the scalar path
local guarded = ffi.new("sqlite_core_param_t[1]")
check(lib.sqlite_core_execute_scalar(handle, "SELECT 1; SELECT 2",
    nil, 0, guarded, err, 256) == M.SQLITE_MISUSE,
    "scalar also rejects multi-statement text")

-- ---- 13. the three one-liner diagnostics ------------------------
-- error_code mirrors the *engine's* last result, and the guard above never
-- reaches the engine, so provoke a real engine failure first.
lib.sqlite_core_execute_non_query(handle, "SELECT * FROM no_such_table",
    nil, 0, err, 256)
check(lib.sqlite_core_error_code(handle) ~= 0, "error_code reports the failure")
check(lib.sqlite_core_error_code_extended(handle) ~= 0,
    "error_code_extended reports the failure")
check(M.read(lib.sqlite_core_error_message(handle)) ~= nil and
      #M.read(lib.sqlite_core_error_message(handle)) > 0,
    "error_message reports the last failure")
check(lib.sqlite_core_set_busy_timeout(handle, 1000) == 1, "set_busy_timeout")

-- string helpers
local joined = M.take(lib.sqlite_core_string_concat("lib", "sqlite"))
check(joined == "libsqlite", "string_concat")
M.take(lib.sqlite_core_string_format("%d-%s", 42, "x"))
check(M.read(lib.sqlite_core_param_clean_prefix(":id")) == "id",
    "param_clean_prefix strips the prefix")
check(M.take(lib.sqlite_core_string_utf8_to_ansi("Ada")) == "Ada",
    "utf8_to_ansi copies ASCII unchanged")

-- ---- close --------------------------------------------------------
check(lib.sqlite_core_close(handle) == 1, "close")
for _, f in ipairs({ db, fixture, oversize }) do
    if file_exists(f) then os.remove(f) end
end

print(string.format("\n%d checks, %d failures", checks, failures))
os.exit(failures)