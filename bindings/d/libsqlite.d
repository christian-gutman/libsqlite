// libsqlite3 binding for D. Complete frozen API: 35 symbols.
//
// D links C natively through extern(C), so this file declares the API rather
// than wrapping it: the struct, the union inside it and the callback
// prototype are the C ones, with no reinterpretation of bytes.
//
// Build: ldc2 -of=example_full example_full.d libsqlite.d <libsqlite3.so>
// Run:   LD_LIBRARY_PATH=<dir-of-the-so> ./example_full

module libsqlite;

extern (C):

/* ---- types, one-to-one with src/sqlite/core/sqlite_core.h ----------- */
struct sqlite3;
struct sqlite3_stmt;

// D's `long` is 64 bits on every platform the project builds for; CTFE-free
// and identical to the C `long long` the header uses on LP64.
alias sqlite3_int64 = long;

// enum, not alias: D's alias expects a *type*, so a value alias for a
// manifest constant is spelled enum.
enum Type_NULL = 0;
enum Type_INT = 2;
enum Type_DOUBLE = 4;
enum Type_TEXT = 6;
enum Type_BLOB = 8;

enum Direction_INPUT = 1;
enum Direction_OUTPUT = 2;

union Value {
    double dVal;
    sqlite3_int64 iVal;
    struct BlobOrText {
        char* ptr;
        int len;
        int max_len;
    }
    BlobOrText blob_or_text;
}

struct Param {
    const(char)* name;
    int no_insensitive;
    int type;
    int Direction;
    Value value;
}

alias RowCallback = int function(sqlite3_stmt*, int, int, void*);

/* ---- the 35 functions of the frozen surface ------------------------ */
const(char)* sqlite_core_version();
const(char)* sqlite_core_sqlite_version();

int sqlite_core_error_code(sqlite3* db);
int sqlite_core_error_code_extended(sqlite3* db);
const(char)* sqlite_core_error_message(sqlite3* db);

char* sqlite_core_string_format(const(char)* format, ...);
char* sqlite_core_string_concat(const(char)* str1, const(char)* str2);
void sqlite_core_string_free(const(char)* input);
char* sqlite_core_string_utf8_to_ansi(const(char)* utf8_str);
char* sqlite_core_string_ansi_to_utf8(const(char)* ansi_str);

sqlite3* sqlite_core_open(const(char)* uripath, int* out_rc);
sqlite3* sqlite_core_open_ex(const(char)* uripath, int flags, int* out_rc);
sqlite3* sqlite_core_open_readonly(const(char)* uripath, int* out_rc);
sqlite3* sqlite_core_open_or_create(const(char)* uripath, int* out_rc);
sqlite3* sqlite_core_open_uri_readonly(const(char)* uripath, int* out_rc);
int sqlite_core_close(sqlite3* db);
int sqlite_core_is_readonly(sqlite3* db);
sqlite3_int64 sqlite_core_last_insert_rowid(sqlite3* db);
int sqlite_core_set_busy_timeout(sqlite3* db, int ms);

const(char)* sqlite_core_param_clean_prefix(const(char)* name);

int sqlite_core_execute_command(sqlite3* db, const(char)* sql_command,
                                char* err_buf, int err_buf_max);
int sqlite_core_execute_transaction(sqlite3* db, const(char)* sql_command,
                                    int txexpected, char* err_buf,
                                    int err_buf_max);
int sqlite_core_execute_non_query(sqlite3* db, const(char)* sql,
                                  Param* params, int paramCount,
                                  char* err_buf, int err_buf_max);
int sqlite_core_execute_scalar(sqlite3* db, const(char)* sql,
                               Param* params, int paramCount,
                               Param* out_scalar_result, char* err_buf,
                               int err_buf_max);
int sqlite_core_execute_reader(sqlite3* db, const(char)* sql,
                               Param* params, int paramCount,
                               RowCallback reader_callback,
                               void* pUserContext, char* err_buf,
                               int err_buf_max);

int sqlite_core_begin_transaction(sqlite3* db, char* err_buf, int err_buf_max);
int sqlite_core_commit_transaction(sqlite3* db, char* err_buf,
                                   int err_buf_max);
int sqlite_core_rollback_transaction(sqlite3* db, char* err_buf,
                                     int err_buf_max);

int sqlite_core_json_writer_callback(sqlite3_stmt* stmt, int columns,
                                     int hasrows, void* pUserContext);
int sqlite_core_execute_reader_to_json(sqlite3* db, const(char)* sql,
                                       Param* params, int paramCount,
                                       char** out_json, char* err_buf,
                                       int err_buf_max);
int sqlite_core_insert_json(sqlite3* db, const(char)* table_name,
                            const(char)* json_str, char* err_buf,
                            int err_buf_max);
int sqlite_core_update_json(sqlite3* db, const(char)* table_name,
                            const(char)* json_str, const(char)* key_column,
                            char* err_buf, int err_buf_max);

int sqlite_core_get_blob(sqlite3* db, const(char)* sql, void* pDestBuffer,
                         int maxLen, int* pOutCopied);
int sqlite_core_insert_blob(sqlite3* db, const(char)* table,
                            const(char)* column, sqlite3_int64 rowid,
                            const(char)* file_path, int chunk_size,
                            int* p_out_written, char* err_buf,
                            int err_buf_max);
int sqlite_core_update_blob(sqlite3* db, const(char)* table,
                            const(char)* column, sqlite3_int64 rowid,
                            const(char)* file_path, int chunk_size,
                            int* p_out_written, char* err_buf,
                            int err_buf_max);

/* ---- helpers (D-side, none of these touch the library) -------------- */

/// A NUL-terminated copy that stays alive: D's toStringz hands back a GC
/// pointer with no reference held anywhere, so this allocates the slice and
/// the caller keeps it. The return type is `char *` and not
/// `immutable(char) *` on purpose - `Param.value.blob_or_text.ptr` is a
/// `char *` in the C header, and a `char *` converts implicitly to the
/// `const(char) *` every other parameter uses, while the reverse does not.
/// The buffer is freshly allocated and the library only reads it.
char* cstr(string s) @trusted
{
    auto buf = new char[s.length + 1];
    buf[0 .. s.length] = s[];
    buf[s.length] = 0;
    return buf.ptr;
}

/// Reads a library-owned heap string and frees it.
string take(char* p) @trusted
{
    if (p is null)
        return null;
    scope (exit) sqlite_core_string_free(p);
    return p[0 .. strlen(p)].idup;
}

/// Reads a static library string; never freed.
string cstrOf(const(char)* p) @trusted
{
    if (p is null)
        return null;
    return p[0 .. strlen(p)].idup;
}

private size_t strlen(const(char)* p) @trusted
{
    size_t n = 0;
    while (p[n] != 0)
        n++;
    return n;
}

/// The error buffer: one per call, because the API never keeps the pointer.
char[] errbuf(int size = 256)
{
    return new char[size];
}

string errtext(char[] buf)
{
    return buf[0 .. strlen(buf.ptr)].idup;
}