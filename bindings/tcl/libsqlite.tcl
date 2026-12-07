# libsqlite3 binding for Tcl. Complete frozen API: 35 symbols.
#
# Tcl has no FFI of its own: the only Debian-packageable way to reach a C
# library is `critcl` (C Runtime In Tcl), which compiles a C shim into the
# interpreter on first use. That is the same shape as the R and PHP shims in
# this repository, and it is the reason this binding is here and not alongside
# the koffi/FFI ones: the C block below declares the frozen API one to one,
# and the Tcl procs below it are the caller's surface.
#
# Run: tclsh8.6 example_full.tcl <path-to-libsqlite3.so|dll|dylib>

package require critcl 3.1

# ---- the library to link against --------------------------------------
# The first argument, then the environment, then the default search - the
# same precedence the other script bindings use.
set _lsqlite_lib [lindex $argv 1]
if {$_lsqlite_lib eq ""} {
    if {[info exists env(LIBSQLITE3)]} { set _lsqlite_lib $env(LIBSQLITE3) }
}
if {$_lsqlite_lib eq ""} {
    set _lsqlite_plat [expr {$::tcl_platform(os) eq "Windows" ? "x64-Windows"
        : $::tcl_platform(os) eq "Darwin" ? "x64-macOS" : "x64-Linux"}]
    # this file lives in bindings/tcl, so the repository root is three levels
    # up from it: /repo/bindings/tcl -> /repo/bindings -> /repo
    set _lsqlite_root [file dirname [file dirname [file dirname \
        [file normalize [info script]]]]]
    set _lsqlite_lib [file join $_lsqlite_root bin $_lsqlite_plat shared Release \
        libsqlite3[info sharedlibextension]]
}
critcl::clibraries $_lsqlite_lib
# The linker records the library's *basename* in DT_NEEDED, so without an rpath
# the shim loads only when the directory happens to be on the search path.
# Note the dirname: -rpath takes a directory, and handing it a file name
# silently does nothing.
critcl::ldflags -Wl,-rpath,[file dirname [file normalize $_lsqlite_lib]]

# ---- the frozen surface ------------------------------------------------
# Pointers cross the Tcl/C boundary as `wideint`, a Tcl wide integer holding
# the address: critcl 3 has no `pointer` or `long-long` argtype, and inventing
# one through critcl::argtype would hide the conversion that actually has to
# happen. `char*` is kept for strings only, where Tcl's own conversion is the
# right one.
critcl::ccode {
#include <stddef.h>   /* offsetof is not guaranteed to be in scope */
#include <string.h>
#include <stdlib.h>

typedef struct sqlite3 sqlite3;
typedef struct sqlite3_stmt sqlite3_stmt;
typedef long long sqlite3_int64;

#define LSQL_TYPE_NULL 0
#define LSQL_TYPE_INT 2
#define LSQL_TYPE_DOUBLE 4
#define LSQL_TYPE_TEXT 6
#define LSQL_TYPE_BLOB 8

#define LSQL_DIRECTION_INPUT 1
#define LSQL_DIRECTION_OUTPUT 2

#define LSQL_OK 0
#define LSQL_MISUSE 21
#define LSQL_CANTOPEN 14
#define LSQL_BLOB_TOO_SMALL (-3)
#define LSQL_ERR_SIZE 256

typedef struct {
    const char *name;
    int no_insensitive;
    int type;
    int Direction;
    union {
        double dVal;
        sqlite3_int64 iVal;
        struct { char *ptr; int len; int max_len; } blob_or_text;
    } value;
} lsqlite_param_t;

typedef int (*lsqlite_row_callback_fn)(sqlite3_stmt *, int, int, void *);

/* the frozen 35: declared here, not typedef'd away, so the shim is a
 * one-to-one statement of the same surface every other binding declares */
const char *sqlite_core_version(void);
const char *sqlite_core_sqlite_version(void);
int sqlite_core_error_code(sqlite3 *db);
int sqlite_core_error_code_extended(sqlite3 *db);
const char *sqlite_core_error_message(sqlite3 *db);
char *sqlite_core_string_concat(const char *a, const char *b);
/* variadic: critcl can call it with fixed argument types, which is the same
 * recorded limitation every other binding here has (a fixed arity) - but
 * unlike most, the arity is chosen per call rather than frozen at compile
 * time, because the C declaration keeps the ... */
char *sqlite_core_string_format(const char *format, ...);
void sqlite_core_string_free(const char *p);
char *sqlite_core_string_utf8_to_ansi(const char *s);
char *sqlite_core_string_ansi_to_utf8(const char *s);
sqlite3 *sqlite_core_open(const char *path, int *out_rc);
sqlite3 *sqlite_core_open_readonly(const char *path, int *out_rc);
sqlite3 *sqlite_core_open_or_create(const char *path, int *out_rc);
int sqlite_core_close(sqlite3 *db);
int sqlite_core_is_readonly(sqlite3 *db);
sqlite3_int64 sqlite_core_last_insert_rowid(sqlite3 *db);
int sqlite_core_set_busy_timeout(sqlite3 *db, int ms);
sqlite3 *sqlite_core_open_ex(const char *path, int flags, int *out_rc);
sqlite3 *sqlite_core_open_uri_readonly(const char *path, int *out_rc);
const char *sqlite_core_param_clean_prefix(const char *name);
int sqlite_core_execute_command(sqlite3 *db, const char *sql, char *err, int max);
int sqlite_core_execute_transaction(sqlite3 *db, const char *sql, int tx,
                                    char *err, int max);
int sqlite_core_execute_non_query(sqlite3 *db, const char *sql,
                                  lsqlite_param_t *params, int n,
                                  char *err, int max);
int sqlite_core_execute_scalar(sqlite3 *db, const char *sql,
                               lsqlite_param_t *params, int n,
                               lsqlite_param_t *out, char *err, int max);
int sqlite_core_execute_reader(sqlite3 *db, const char *sql,
                               lsqlite_param_t *params, int n,
                               lsqlite_row_callback_fn cb, void *ctx,
                               char *err, int max);
int sqlite_core_begin_transaction(sqlite3 *db, char *err, int max);
int sqlite_core_commit_transaction(sqlite3 *db, char *err, int max);
int sqlite_core_rollback_transaction(sqlite3 *db, char *err, int max);
int sqlite_core_json_writer_callback(sqlite3_stmt *stmt, int columns,
                                     int hasrows, void *ctx);
int sqlite_core_execute_reader_to_json(sqlite3 *db, const char *sql,
                                       lsqlite_param_t *params, int n,
                                       char **out_json, char *err, int max);
int sqlite_core_insert_json(sqlite3 *db, const char *table, const char *json,
                            char *err, int max);
int sqlite_core_update_json(sqlite3 *db, const char *table_name,
                             const char *json_str, const char *key_column,
                             char *err_buf, int err_buf_max);
int sqlite_core_get_blob(sqlite3 *db, const char *sql, void *dest, int max,
                         int *copied);
int sqlite_core_insert_blob(sqlite3 *db, const char *table, const char *column,
                            sqlite3_int64 rowid, const char *path, int chunk,
                            int *written, char *err, int max);
int sqlite_core_update_blob(sqlite3 *db, const char *table, const char *column,
                            sqlite3_int64 rowid, const char *path, int chunk,
                            int *written, char *err, int max);

/* the reader trampoline: a C function that hands each row to a Tcl proc.
 * Tcl has no closure type, so the proc and the interpreter are globals set by
 * lsqlite_set_reader; the example is deliberately single-threaded. */
static Tcl_Obj *lsqlite_reader_cmd = NULL;
static Tcl_Interp *lsqlite_interp = NULL;

/* a plain C helper, because a critcl::cproc body cannot call another cproc:
 * each one is emitted as its own static function with a generated name */
static void lsqlite_set_name(lsqlite_param_t *q, const char *name)
{
    if (q->name) { free((void *) q->name); }
    q->name = strdup(name);
}

static int lsqlite_row_cb(sqlite3_stmt *stmt, int columns, int hasrows,
                          void *ctx)
{
    if (lsqlite_reader_cmd == NULL || lsqlite_interp == NULL) {
        return 0;
    }
    Tcl_Obj *cmd = Tcl_DuplicateObj(lsqlite_reader_cmd);
    Tcl_ListObjAppendElement(NULL, cmd,
        Tcl_NewWideIntObj((Tcl_WideInt)(size_t) stmt));
    Tcl_ListObjAppendElement(NULL, cmd, Tcl_NewIntObj(columns));
    Tcl_ListObjAppendElement(NULL, cmd, Tcl_NewIntObj(hasrows));
    int rc = 0;
    if (Tcl_EvalObjEx(lsqlite_interp, cmd, TCL_EVAL_GLOBAL) == TCL_OK) {
        rc = atoi(Tcl_GetStringResult(lsqlite_interp));
    } else {
        Tcl_BackgroundError(lsqlite_interp);
    }
    return rc;
}
}

# ---- the functions, one proc each --------------------------------------

critcl::ccommand lsqlite_version {cd ip ac av} {
    Tcl_SetObjResult(ip,
        Tcl_NewStringObj((const char *) sqlite_core_version(), -1));
    return TCL_OK;
}

critcl::ccommand lsqlite_sqlite_version {cd ip ac av} {
    Tcl_SetObjResult(ip,
        Tcl_NewStringObj((const char *) sqlite_core_sqlite_version(), -1));
    return TCL_OK;
}

critcl::cproc lsqlite_error_code {wideint db} int {
    return sqlite_core_error_code((sqlite3 *) (size_t) db);
}

critcl::cproc lsqlite_error_code_extended {wideint db} int {
    return sqlite_core_error_code_extended((sqlite3 *) (size_t) db);
}

# A `string` resulttype is TCL_DYNAMIC: critcl takes ownership of the
# returned char* and releases it with Tcl_Free. Every one of these returns
# memory the *library* owns - a static string, or one released by
# sqlite_core_string_free - so handing it to a `string` resulttype makes Tcl
# free a block it never allocated, which aborts the process with
# "alloc: invalid block". These are therefore ccommands that set the result
# explicitly and leave the ownership alone.
critcl::ccommand lsqlite_error_message {cd ip ac av} {
    Tcl_WideInt db;
    if (ac != 2) {
        Tcl_WrongNumArgs(ip, 1, av, "db");
        return TCL_ERROR;
    }
    if (Tcl_GetWideIntFromObj(ip, av[1], &db) != TCL_OK) return TCL_ERROR;
    Tcl_SetObjResult(ip, Tcl_NewStringObj(
        sqlite_core_error_message((sqlite3 *) (size_t) db), -1));
    return TCL_OK;
}

# heap strings come back as addresses, because the caller has to be able to
# release them: lsqlite_read_ptr copies, lsqlite_string_free releases.
critcl::cproc lsqlite_string_concat {char* a char* b} wideint {
    return (Tcl_WideInt)(size_t) sqlite_core_string_concat(a, b);
}
critcl::cproc lsqlite_string_free {wideint p} void {
    sqlite_core_string_free((const char *) (size_t) p);
}
# the variadic one: a fixed arity, chosen by the wrapper, with the C
# `...` preserved so any combination of those types is reachable
critcl::cproc lsqlite_string_format {char* fmt wideint a char* b} wideint {
    return (Tcl_WideInt)(size_t) sqlite_core_string_format(fmt, (int) a, b);
}
critcl::cproc lsqlite_string_utf8_to_ansi {char* s} wideint {
    return (Tcl_WideInt)(size_t) sqlite_core_string_utf8_to_ansi(s);
}
critcl::cproc lsqlite_string_ansi_to_utf8 {char* s} wideint {
    return (Tcl_WideInt)(size_t) sqlite_core_string_ansi_to_utf8(s);
}
critcl::ccommand lsqlite_read_ptr {cd ip ac av} {
    Tcl_WideInt p;
    if (ac != 2) {
        Tcl_WrongNumArgs(ip, 1, av, "p");
        return TCL_ERROR;
    }
    if (Tcl_GetWideIntFromObj(ip, av[1], &p) != TCL_OK) return TCL_ERROR;
    Tcl_SetObjResult(ip,
        Tcl_NewStringObj((const char *) (size_t) p, -1));
    return TCL_OK;
}
critcl::cproc lsqlite_read_ptr_slot {wideint slot} wideint {
    return (Tcl_WideInt)(size_t) *((char **) (size_t) slot);
}
# the two `int *` out-parameters of the API (get_blob's copied count,
# insert_blob's written count) live in an 8-byte block, but they are ints
critcl::cproc lsqlite_read_int_slot {wideint slot} int {
    return *((int *) (size_t) slot);
}

critcl::cproc lsqlite_open {char* path} wideint {
    int rc = 0;
    return (Tcl_WideInt)(size_t) sqlite_core_open(path, &rc);
}
critcl::cproc lsqlite_open_readonly {char* path} wideint {
    int rc = 0;
    return (Tcl_WideInt)(size_t) sqlite_core_open_readonly(path, &rc);
}
critcl::cproc lsqlite_open_or_create {char* path} wideint {
    int rc = 0;
    return (Tcl_WideInt)(size_t) sqlite_core_open_or_create(path, &rc);
}
critcl::cproc lsqlite_open_ex {char* path int flags} wideint {
    int rc = 0;
    return (Tcl_WideInt)(size_t) sqlite_core_open_ex(path, flags, &rc);
}
critcl::cproc lsqlite_open_uri_readonly {char* path} wideint {
    int rc = 0;
    return (Tcl_WideInt)(size_t) sqlite_core_open_uri_readonly(path, &rc);
}
critcl::cproc lsqlite_close {wideint db} int {
    return sqlite_core_close((sqlite3 *) (size_t) db);
}
critcl::cproc lsqlite_is_readonly {wideint db} int {
    return sqlite_core_is_readonly((sqlite3 *) (size_t) db);
}
critcl::cproc lsqlite_last_insert_rowid {wideint db} wideint {
    return (Tcl_WideInt) sqlite_core_last_insert_rowid((sqlite3 *) (size_t) db);
}
critcl::cproc lsqlite_set_busy_timeout {wideint db int ms} int {
    return sqlite_core_set_busy_timeout((sqlite3 *) (size_t) db, ms);
}

critcl::ccommand lsqlite_param_clean_prefix {cd ip ac av} {
    char *name;
    if (ac != 2) {
        Tcl_WrongNumArgs(ip, 1, av, "name");
        return TCL_ERROR;
    }
    name = Tcl_GetString(av[1]);
    Tcl_SetObjResult(ip, Tcl_NewStringObj(
        sqlite_core_param_clean_prefix(name), -1));
    return TCL_OK;
}

critcl::cproc lsqlite_execute_command {wideint db char* sql wideint err int max} int {
    return sqlite_core_execute_command((sqlite3 *) (size_t) db, sql, (char *) (size_t) err, max);
}
critcl::cproc lsqlite_execute_transaction {wideint db char* sql int tx wideint err int max} int {
    return sqlite_core_execute_transaction((sqlite3 *) (size_t) db, sql, tx,
        (char *) (size_t) err, max);
}
critcl::cproc lsqlite_execute_non_query {wideint db char* sql wideint params int n wideint err int max} int {
    return sqlite_core_execute_non_query((sqlite3 *) (size_t) db, sql,
        (lsqlite_param_t *) (size_t) params, n, (char *) (size_t) err, max);
}
critcl::cproc lsqlite_execute_scalar {wideint db char* sql wideint params int n wideint out wideint err int max} int {
    return sqlite_core_execute_scalar((sqlite3 *) (size_t) db, sql,
        (lsqlite_param_t *) (size_t) params, n,
        (lsqlite_param_t *) (size_t) out, (char *) (size_t) err, max);
}
critcl::cproc lsqlite_execute_reader {wideint db char* sql wideint params int n wideint cb wideint ctx wideint err int max} int {
    return sqlite_core_execute_reader((sqlite3 *) (size_t) db, sql,
        (lsqlite_param_t *) (size_t) params, n,
        (lsqlite_row_callback_fn) (size_t) cb, (void *) (size_t) ctx,
        (char *) (size_t) err, max);
}

critcl::cproc lsqlite_begin_transaction {wideint db wideint err int max} int {
    return sqlite_core_begin_transaction((sqlite3 *) (size_t) db, (char *) (size_t) err, max);
}
critcl::cproc lsqlite_commit_transaction {wideint db wideint err int max} int {
    return sqlite_core_commit_transaction((sqlite3 *) (size_t) db, (char *) (size_t) err, max);
}
critcl::cproc lsqlite_rollback_transaction {wideint db wideint err int max} int {
    return sqlite_core_rollback_transaction((sqlite3 *) (size_t) db, (char *) (size_t) err, max);
}

critcl::cproc lsqlite_json_writer {} wideint {
    return (Tcl_WideInt)(size_t) sqlite_core_json_writer_callback;
}
critcl::cproc lsqlite_execute_reader_to_json {wideint db char* sql wideint params int n wideint out wideint err int max} int {
    return sqlite_core_execute_reader_to_json((sqlite3 *) (size_t) db, sql,
        (lsqlite_param_t *) (size_t) params, n,
        (char **) (size_t) out, (char *) (size_t) err, max);
}
critcl::cproc lsqlite_insert_json {wideint db char* table char* json wideint err int max} int {
    return sqlite_core_insert_json((sqlite3 *) (size_t) db, table, json,
        (char *) (size_t) err, max);
}

critcl::cproc lsqlite_update_json {wideint db char* table char* json char* key wideint err int max} int {
    return sqlite_core_update_json((sqlite3 *) (size_t) db, table, json, key,
        (char *) (size_t) err, max);
}

critcl::cproc lsqlite_get_blob {wideint db char* sql wideint dest int max wideint out} int {
    return sqlite_core_get_blob((sqlite3 *) (size_t) db, sql,
        (void *) (size_t) dest, max, (int *) (size_t) out);
}
critcl::cproc lsqlite_insert_blob {wideint db char* table char* column wideint rowid char* path int chunk wideint written wideint err int max} int {
    return sqlite_core_insert_blob((sqlite3 *) (size_t) db, table, column,
        (sqlite3_int64) rowid, path, chunk, (int *) (size_t) written,
        (char *) (size_t) err, max);
}
critcl::cproc lsqlite_update_blob {wideint db char* table char* column wideint rowid char* path int chunk wideint written wideint err int max} int {
    return sqlite_core_update_blob((sqlite3 *) (size_t) db, table, column,
        (sqlite3_int64) rowid, path, chunk, (int *) (size_t) written,
        (char *) (size_t) err, max);
}

# ---- the parameter struct, built and read by hand -----------------------
# Tcl cannot describe a C struct, so the shim allocates the record array and
# fills it; the offsets are the ones of sqlite_core_param_t and are reported
# by lsqlite_layout so a drift is visible rather than silent.
critcl::cproc lsqlite_params_new {int count} wideint {
    return (Tcl_WideInt)(size_t) calloc((size_t) count, sizeof(lsqlite_param_t));
}
critcl::cproc lsqlite_params_del {wideint p} void {
    free((void *) (size_t) p);
}
critcl::cproc lsqlite_param_int {wideint p int index char* name wideint val} void {
    lsqlite_param_t *q = &((lsqlite_param_t *) (size_t) p)[index];
    lsqlite_set_name(q, name);
    q->type = LSQL_TYPE_INT;
    q->Direction = LSQL_DIRECTION_INPUT;
    q->value.iVal = (sqlite3_int64) val;
}
critcl::cproc lsqlite_param_text {wideint p int index char* name char* text} void {
    lsqlite_param_t *q = &((lsqlite_param_t *) (size_t) p)[index];
    lsqlite_set_name(q, name);
    q->type = LSQL_TYPE_TEXT;
    q->Direction = LSQL_DIRECTION_INPUT;
    q->value.blob_or_text.ptr = strdup(text);
    q->value.blob_or_text.len = -1;
    q->value.blob_or_text.max_len = 0;
}
critcl::cproc lsqlite_param_double {wideint p int index char* name double val} void {
    lsqlite_param_t *q = &((lsqlite_param_t *) (size_t) p)[index];
    lsqlite_set_name(q, name);
    q->type = LSQL_TYPE_DOUBLE;
    q->Direction = LSQL_DIRECTION_INPUT;
    q->value.dVal = val;
}
critcl::cproc lsqlite_param_out {wideint p int index wideint sink int maxlen} void {
    lsqlite_param_t *q = &((lsqlite_param_t *) (size_t) p)[index];
    q->type = LSQL_TYPE_NULL;
    if (q->name) { free((void *) q->name); q->name = NULL; }
    q->value.blob_or_text.ptr = (char *) (size_t) sink;
    q->value.blob_or_text.max_len = maxlen;
    q->value.blob_or_text.len = 0;
}

critcl::cproc lsqlite_param_type {wideint p int index} int {
    return ((lsqlite_param_t *) (size_t) p)[index].type;
}
critcl::cproc lsqlite_param_ival {wideint p int index} wideint {
    return (Tcl_WideInt) ((lsqlite_param_t *) (size_t) p)[index].value.iVal;
}
critcl::cproc lsqlite_param_dval {wideint p int index} double {
    return ((lsqlite_param_t *) (size_t) p)[index].value.dVal;
}
critcl::cproc lsqlite_param_len {wideint p int index} int {
    return ((lsqlite_param_t *) (size_t) p)[index].value.blob_or_text.len;
}

# ---- buffers, the reader trampoline and the layout --------------------
critcl::cproc lsqlite_buf {int size} wideint {
    return (Tcl_WideInt)(size_t) calloc((size_t) size, 1);
}
critcl::cproc lsqlite_buf_del {wideint p} void {
    free((void *) (size_t) p);
}

# A binary-safe copy out of a buffer, embedded NULs included. This is a
# ccommand rather than a cproc on purpose: a cproc body is emitted as a plain
# C function with no interpreter in scope, so it cannot set a Tcl result, and
# a `string` result would need a NUL-terminated char* a blob does not have.
critcl::ccommand lsqlite_buf_read {cd ip ac av} {
    Tcl_WideInt p;
    int len;
    if (ac != 3) {
        Tcl_WrongNumArgs(ip, 1, av, "p len");
        return TCL_ERROR;
    }
    if (Tcl_GetWideIntFromObj(ip, av[1], &p) != TCL_OK) return TCL_ERROR;
    if (Tcl_GetIntFromObj(ip, av[2], &len) != TCL_OK) return TCL_ERROR;
    Tcl_SetObjResult(ip,
        Tcl_NewStringObj((const char *) (size_t) p, (int) len));
    return TCL_OK;
}

critcl::cproc lsqlite_errbuf_size {} int {
    return LSQL_ERR_SIZE;
}

critcl::ccommand lsqlite_layout {cd ip ac av} {
    static char buf[256];
    snprintf(buf, sizeof(buf),
        "size=%d no_insensitive=%d type=%d direction=%d value=%d "
        "ptr=%d len=%d max_len=%d",
        (int) sizeof(lsqlite_param_t),
        (int) offsetof(lsqlite_param_t, no_insensitive),
        (int) offsetof(lsqlite_param_t, type),
        (int) offsetof(lsqlite_param_t, Direction),
        (int) offsetof(lsqlite_param_t, value),
        (int) offsetof(lsqlite_param_t, value.blob_or_text.ptr),
        (int) offsetof(lsqlite_param_t, value.blob_or_text.len),
        (int) offsetof(lsqlite_param_t, value.blob_or_text.max_len));
    Tcl_SetObjResult(ip, Tcl_NewStringObj(buf, -1));
    return TCL_OK;
}

# Registers the Tcl proc the reader callback invokes, and remembers the
# interpreter it came from: the callback is called later, by the library, so
# the interpreter cannot be taken from the call site.
critcl::ccommand lsqlite_set_reader {cd ip ac av} {
    if (ac != 2) {
        Tcl_WrongNumArgs(ip, 1, av, "cmd");
        return TCL_ERROR;
    }
    if (lsqlite_reader_cmd != NULL) {
        Tcl_DecrRefCount(lsqlite_reader_cmd);
    }
    lsqlite_reader_cmd = av[1];
    Tcl_IncrRefCount(lsqlite_reader_cmd);
    lsqlite_interp = ip;
    return TCL_OK;
}

critcl::cproc lsqlite_row_cb_ptr {} wideint {
    return (Tcl_WideInt)(size_t) lsqlite_row_cb;
}

# ---- the Tcl-facing surface --------------------------------------------

# named constants: the five SQLITE_CORE_TYPE_* values of CONTRACT.md §4
set ::TYPE_NULL 0
set ::TYPE_INT 2
set ::TYPE_DOUBLE 4
set ::TYPE_TEXT 6
set ::TYPE_BLOB 8
set ::DIRECTION_INPUT 1
set ::DIRECTION_OUTPUT 2
set ::SQLITE_OK 0
set ::SQLITE_MISUSE 21
set ::SQLITE_CANTOPEN 14
set ::BLOB_TOO_SMALL -3

# A NUL-terminated message out of an error buffer: the library writes the
# NUL, and Tcl's binary-safe strings do not need it stripped.
proc lsqlite_errtext {buf} {
    set at [string first "\0" $buf]
    if {$at < 0} { return $buf }
    return [string range $buf 0 [expr {$at - 1}]]
}

# Reads a library-owned heap string and frees it.
proc lsqlite_take {ptr} {
    if {$ptr == 0} { return "" }
    set s [lsqlite_read_ptr $ptr]
    lsqlite_string_free $ptr
    return $s
}

# Builds a parameter list in one call:
#   lsqlite_params {id 2 42} {name 6 "Ada"}
# where 2 is TYPE_INT and 6 is TYPE_TEXT, and returns the record pointer.
proc lsqlite_params {args} {
    set n [expr {[llength $args] / 3}]
    set p [lsqlite_params_new $n]
    set i 0
    foreach {name type value} $args {
        switch -- $type {
            2 { lsqlite_param_int $p $i $name $value }
            4 { lsqlite_param_double $p $i $name $value }
            6 { lsqlite_param_text $p $i $name $value }
            default { error "unsupported parameter type $type" }
        }
        incr i
    }
    return $p
}
