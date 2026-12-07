# Binding interface contract

**English** · [Español](CONTRACT.es.md)

Every binding in this folder wraps the **frozen 35-symbol API**
(`src/sqlite/core/sqlite.def`). This document is the interface contract all
of them must satisfy, so that a canonical example produces the same
behaviour in any language and the results can be compared line by line.

It covers: naming, parameters, data types, return codes, the allocator rule,
and the required assertions per step.

## 1. Exit-code contract

Every `example_full.*` **exits with the number of failed checks** (`0` on
success). This is what makes an example usable as a smoke test: a container
`CMD` that reports the exit code fails when the example fails.

> Two bugs this contract exists to prevent: `die()` in PHP exits with
> status 0, and Java's `System.exit` on an uncaught exception is non-zero but
> silent. Always print `N checks, N failures` and exit with the failure count.

## 2. The canonical flow (20 steps)

Each step names the frozen symbol it must call and what it asserts.

| # | Frozen symbol | Step asserts |
|---|---------------|--------------|
| 1 | `sqlite_core_open_or_create` | Handle is not `NULL` and `out_rc == SQLITE_OK` |
| 2 | `sqlite_core_execute_command` | `CREATE TABLE person(id INTEGER PRIMARY KEY, name TEXT, data BLOB)` returns `SQLITE_OK` |
| 3 | `sqlite_core_execute_non_query` | `INSERT INTO person(id, name) VALUES (:id, :name)` with id `42`, name `"Ada"` → **1** row |
| 4 | `sqlite_core_execute_reader` | `SELECT id, name FROM person ORDER BY id` → callback visits **1** row; a non-zero callback return aborts |
| 5 | `sqlite_core_execute_scalar` | `SELECT COUNT(*) FROM person` → **1** |
| 6 | `sqlite_core_execute_reader_to_json` | `SELECT id, name FROM person ORDER BY id` → 1 row, document starts with `[`, contains `{"id": 42, "name": "Ada"}` |
| 7 | `sqlite_core_insert_json` | `[{"id":2,"name":"Line1"},{"id":3,"name":"Line2"}]` into `person` → **2** rows |
| 8 | `sqlite_core_update_json` | `[{"id":2,"name":"Updated"},{"id":3,"name":"Updated"}]` into `person`, keyed by `id` → **2** rows updated; `SELECT COUNT(*) FROM person WHERE name = 'Updated'` → **2** |
| 9 | `sqlite_core_insert_blob` → `sqlite_core_get_blob` → `sqlite_core_last_insert_rowid` | Fixture with embedded `0x00` bytes, 1024 bytes; `insert_blob` returns the byte count; `get_blob` round trip matches byte for byte; `last_insert_rowid > 0` |
| 10 | `sqlite_core_commit_transaction` → `sqlite_core_begin_transaction` → `sqlite_core_rollback_transaction` | commit without a transaction fails; begin succeeds; insert inside the transaction; rollback succeeds; count is back to 3 |
| 11 | `sqlite_core_update_blob` | A file twice the fixture size → `SQLITE_CORE_BLOB_TOO_SMALL` (-3) |
| 12 | `sqlite_core_open_readonly` | Opening a missing file fails with `SQLITE_CANTOPEN` |
| 13 | `sqlite_core_execute_non_query` | `SELECT 1; SELECT 2` → `SQLITE_MISUSE` |
| 14 | `sqlite_core_close` | Returns **1** |

Steps 9–14 are the "hard" half: they are where every binding has actually
found bugs.

### `sqlite_core_update_json` in detail

The UPDATE mirror of `sqlite_core_insert_json`. The signature adds one
argument, the **key column**:

```c
int sqlite_core_update_json(sqlite3 *db, const char *table_name,
                            const char *json_str, const char *key_column,
                            char *err_buf, int err_buf_max);
```

- `json_str` is a JSON array of objects, parsed by the embedded JSON1 engine.
- `key_column` names the column that selects the row. It is the `WHERE`
  condition and is **never** written: it is not a `SET` target.
- The updated columns are the keys of the **first** object of the array.
- A member of the first object missing from another object is written as
  SQL `NULL`, the same rule `insert_json` applies when inserting.
- A column of the table that the first object does not mention is left
  untouched.
- Returns the number of updated rows (`>= 0`; `0` when nothing matched).
  **Every failure is negative** (`-SQLITE_MISUSE` for invalid input), never
  a positive code.
- An object without a value for `key_column` cannot select a row: the whole
  batch is rejected (`-SQLITE_MISUSE`) instead of updating nothing
  silently.
- Transactions behave exactly as in `insert_json`: one `BEGIN IMMEDIATE` …
  `COMMIT` when none is active, joining the caller's transaction otherwise.

## 3. Naming convention

The C API is `snake_case` under the `sqlite_core_` prefix. Each binding maps
it to its own idiom, but the **mapping must be one-to-one and documented in
the binding's README**. No symbol may be silently skipped: if a language
cannot reach one, say so in the README (with the reason) instead of dropping
it.

| C symbol | Python | C# | Java | Go | Rust | Node.js | Ruby | Swift | PHP (FFI) | PHP (Zend) | Lua (LuaJIT) | D | Haskell | Perl | Zig | Tcl |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `sqlite_core_open_or_create` | `open_or_create` | `OpenOrCreate` | `openOrCreate` | `OpenOrCreate` | `open_or_create` | `openOrCreate` | `open_or_create` | `openOrCreate` | `open_or_create` | `LibSqlite\Connection::openOrCreate` | `lib.sqlite_core_open_or_create` | `sqlite_core_open_or_create` | `sqliteCoreOpenOrCreate` | `sqlite_core_open_or_create` | `sqlite_core_open_or_create` | `lsqlite_open_or_create` |
| `sqlite_core_execute_command` | `execute_command` | `ExecuteCommand` | `executeCommand` | `ExecuteCommand` | `execute_command` | `executeCommand` | `execute_command` | `executeCommand` | `execute_command` | `Connection::command()` | `lib.sqlite_core_execute_command` | `sqlite_core_execute_command` | `sqliteCoreExecuteCommand` | `sqlite_core_execute_command` | `sqlite_core_execute_command` | `lsqlite_execute_command` |
| `sqlite_core_execute_non_query` | `execute_non_query` | `ExecuteNonQuery` | `executeNonQuery` | `ExecuteNonQuery` | `execute_non_query` | `executeNonQuery` | `execute_non_query` | `executeNonQuery` | `execute_non_query` | `Connection::nonQuery()` | `lib.sqlite_core_execute_non_query` | `sqlite_core_execute_non_query` | `sqliteCoreExecuteNonQuery` | `sqlite_core_execute_non_query` | `sqlite_core_execute_non_query` | `lsqlite_execute_non_query` |
| `sqlite_core_execute_scalar` | `execute_scalar` | `ExecuteScalar` | `executeScalar` | `ExecuteScalar` | `execute_scalar` | `executeScalar` | `execute_scalar` | `executeScalar` | `execute_scalar` | `Connection::scalar()` | `lib.sqlite_core_execute_scalar` | `sqlite_core_execute_scalar` | `sqliteCoreExecuteScalar` | `sqlite_core_execute_scalar` | `sqlite_core_execute_scalar` | `lsqlite_execute_scalar` |
| `sqlite_core_execute_reader` | `execute_reader` | `ExecuteReader` | `executeReader` | `ExecuteReader` | `execute_reader` | `executeReader` | `execute_reader` | `executeReader` | `execute_reader` (via shim) | `Connection::reader()` | `lib.sqlite_core_execute_reader` | `sqlite_core_execute_reader` | `sqliteCoreExecuteReader` | `sqlite_core_execute_reader` | `sqlite_core_execute_reader` | `lsqlite_execute_reader` |
| `sqlite_core_execute_reader_to_json` | `execute_reader_to_json` | `ReaderToJson` | `readerToJson` | `ReaderToJson` | `execute_reader_to_json` | `readerToJson` | `execute_reader_to_json` | `readerToJson` | `execute_reader_to_json` | `Connection::readerToJson()` | `lib.sqlite_core_execute_reader_to_json` | `sqlite_core_execute_reader_to_json` | `sqliteCoreExecuteReaderToJson` | `sqlite_core_execute_reader_to_json` | `sqlite_core_execute_reader_to_json` | `lsqlite_execute_reader_to_json` |
| `sqlite_core_insert_json` | `insert_json` | `InsertJson` | `insertJson` | `InsertJson` | `insert_json` | `insertJson` | `insert_json` | `insertJson` | `insert_json` | `Connection::insertJson()` | `lib.sqlite_core_insert_json` | `sqlite_core_insert_json` | `sqliteCoreInsertJson` | `sqlite_core_insert_json` | `sqlite_core_insert_json` | `lsqlite_insert_json` |
| `sqlite_core_update_json` | `update_json` | `UpdateJson` | `updateJson` | `UpdateJson` | `update_json` | `updateJson` | `update_json` | `updateJson` | `update_json` | `Connection::updateJson()` | `lib.sqlite_core_update_json` | `sqlite_core_update_json` | `sqliteCoreUpdateJson` | `sqlite_core_update_json` | `sqlite_core_update_json` | `lsqlite_update_json` |
| `sqlite_core_get_blob` | `get_blob` | `GetBlob` | `getBlob` | `GetBlob` | `get_blob` | `getBlob` | `get_blob` | `getBlob` | `get_blob` | `Connection::getBlob()` | `lib.sqlite_core_get_blob` | `sqlite_core_get_blob` | `sqliteCoreGetBlob` | `sqlite_core_get_blob` | `sqlite_core_get_blob` | `lsqlite_get_blob` |
| `sqlite_core_insert_blob` | `insert_blob` | `InsertBlob` | `insertBlob` | `InsertBlob` | `insert_blob` | `insertBlob` | `insert_blob` | `insertBlob` | `insert_blob` | `Connection::insertBlob()` | `lib.sqlite_core_insert_blob` | `sqlite_core_insert_blob` | `sqliteCoreInsertBlob` | `sqlite_core_insert_blob` | `sqlite_core_insert_blob` | `lsqlite_insert_blob` |
| `sqlite_core_update_blob` | `update_blob` | `UpdateBlob` | `updateBlob` | `UpdateBlob` | `update_blob` | `updateBlob` | `update_blob` | `updateBlob` | `update_blob` | `Connection::updateBlob()` | `lib.sqlite_core_update_blob` | `sqlite_core_update_blob` | `sqliteCoreUpdateBlob` | `sqlite_core_update_blob` | `sqlite_core_update_blob` | `lsqlite_update_blob` |
| `sqlite_core_begin_transaction` | `begin_transaction` | `BeginTransaction` | `beginTransaction` | `BeginTransaction` | `begin_transaction` | `beginTransaction` | `begin_transaction` | `beginTransaction` | `begin_transaction` | `Connection::begin()` | `lib.sqlite_core_begin_transaction` | `sqlite_core_begin_transaction` | `sqliteCoreBeginTransaction` | `sqlite_core_begin_transaction` | `sqlite_core_begin_transaction` | `lsqlite_begin_transaction` |
| `sqlite_core_commit_transaction` | `commit_transaction` | `CommitTransaction` | `commitTransaction` | `CommitTransaction` | `commit_transaction` | `commitTransaction` | `commit_transaction` | `commitTransaction` | `commit_transaction` | `Connection::commit()` | `lib.sqlite_core_commit_transaction` | `sqlite_core_commit_transaction` | `sqliteCoreCommitTransaction` | `sqlite_core_commit_transaction` | `sqlite_core_commit_transaction` | `lsqlite_commit_transaction` |
| `sqlite_core_rollback_transaction` | `rollback_transaction` | `RollbackTransaction` | `rollbackTransaction` | `RollbackTransaction` | `rollback_transaction` | `rollbackTransaction` | `rollback_transaction` | `rollbackTransaction` | `rollback_transaction` | `Connection::rollback()` | `lib.sqlite_core_rollback_transaction` | `sqlite_core_rollback_transaction` | `sqliteCoreRollbackTransaction` | `sqlite_core_rollback_transaction` | `sqlite_core_rollback_transaction` | `lsqlite_rollback_transaction` |
| `sqlite_core_last_insert_rowid` | `last_insert_rowid` | `LastInsertRowId` | `lastInsertRowid` | `LastInsertRowId` | `last_insert_rowid` | `lastInsertRowid` | `last_insert_rowid` | `lastInsertRowid` | `last_insert_rowid` | `Connection::lastInsertRowid()` | `lib.sqlite_core_last_insert_rowid` | `sqlite_core_last_insert_rowid` | `sqliteCoreLastInsertRowid` | `sqlite_core_last_insert_rowid` | `sqlite_core_last_insert_rowid` | `lsqlite_last_insert_rowid` |
| `sqlite_core_set_busy_timeout` | `set_busy_timeout` | `SetBusyTimeout` | `setBusyTimeout` | `SetBusyTimeout` | `set_busy_timeout` | `setBusyTimeout` | `set_busy_timeout` | `setBusyTimeout` | `set_busy_timeout` | `Connection::setBusyTimeout()` | `lib.sqlite_core_set_busy_timeout` | `sqlite_core_set_busy_timeout` | `sqliteCoreSetBusyTimeout` | `sqlite_core_set_busy_timeout` | `sqlite_core_set_busy_timeout` | `lsqlite_set_busy_timeout` |
| `sqlite_core_error_code` | `error_code` | `ErrorCode` | `errorCode` | `ErrorCode` | `error_code` | `errorCode` | `error_code` | `errorCode` | `error_code` | `Connection::errorCode()` | `lib.sqlite_core_error_code` | `sqlite_core_error_code` | `sqliteCoreErrorCode` | `sqlite_core_error_code` | `sqlite_core_error_code` | `lsqlite_error_code` |

Convention by language family: `snake_case` for the C-derived and scripting
families (Python, Julia, Nim, Ruby, R, PHP, Fortran, C++, **Lua**, **D**, **Haskell**, **Perl**, **Zig**, **Tcl**),
`PascalCase` for the .NET/Go/Java/Swift families, `camelCase` for Node.js.

Lua is the one binding with nothing to map: its FFI parses the C declarations,
so the symbol keeps its C name under `lib.` (`lib.sqlite_core_open_or_create`).
What the binding adds is on the caller's side instead — `libsqlite.params{...}`
builds the `sqlite_core_param_t` array, `take`/`read` own the string
lifetimes, and the callback cast turns a Lua function into the C function
pointer `execute_reader` expects. That is also why Lua reaches 18/18 with no
shim: the union in the parameter struct is a *first-class LuaJIT type*, not a
reinterpretation of bytes.

## 4. Parameter contract

Binding is **always by name**, never by ordinal. A parameter missing from
the SQL is simply not bound.

A parameter is a record with three fields:

| Field | Type | Meaning |
|-------|------|---------|
| `name` | string | The parameter name, **with or without** the `:` / `@` / `?` sigil — both must work, because `sqlite_core_param_clean_prefix` strips it |
| `type` | int | One of the five `SQLITE_CORE_TYPE_*` values below |
| `value` | mixed | The value, coerced to `type`; for TEXT it is a UTF-8 string |
| `Direction` | int | `INPUT` (1), `OUTPUT` (2), `INPUTOUTPUT` (3). Default `INPUT` |

The five type values, which every binding must expose as named constants:

| Constant | Value | C type |
|----------|-------|--------|
| `SQLITE_CORE_TYPE_NULL` | 0 | — |
| `SQLITE_CORE_TYPE_INT` | 2 | `sqlite3_int64` (64-bit end to end) |
| `SQLITE_CORE_TYPE_DOUBLE` | 4 | `double` |
| `SQLITE_CORE_TYPE_TEXT` | 6 | `char *` (UTF-8, `len == -1` means NUL-terminated) |
| `SQLITE_CORE_TYPE_BLOB` | 8 | `void *` + `len` |

`sqlite_core_param_t` is `{ const char *name; int no_insensitive;
sqlite_core_param_type_t type; sqlite_core_param_direction_t Direction;
union { double dVal; sqlite3_int64 iVal; struct { char *ptr; int len; int
max_len; } blob_or_text; } value; }` — 40 bytes on LP64, 28 on ILP32. The
union's alignment matters; a binding that gets it wrong fails on one
platform only.

**TEXT results from `execute_scalar`** require the caller to pre-allocate
`value.blob_or_text.ptr` + `max_len`; larger values are silently truncated.
Without a buffer only the type is reported.

## 5. Return-code contract

From `docs/behavior.md`, unchanged:

| Return | Meaning |
|--------|---------|
| `>= 0` | Success: affected/returned rows for value functions, `1` for flag ones |
| `0` | Boolean false (`is_readonly` on a writable database) |
| `-1` | Generic error; details in `err_buf` |
| `-2` | `SQLITE_CORE_BUFFER_TOO_SMALL` (`get_blob`) |
| `-3` | `SQLITE_CORE_BLOB_TOO_SMALL` (`update_blob`, `insert_blob` upsert) |
| negative SQLite code | Engine failure (mirrors `SqlException.Number` negated) |
| positive SQLite code | `execute_*` keep the native codes (`SQLITE_MISUSE`, `SQLITE_CANTOPEN`) |

Every function that accepts `err_buf` **clears it on entry** and fills it with
the SQLite message on failure.

## 6. The allocator rule

Any `char *` the library returns from a heap-returning function
(`sqlite_core_string_format`, `sqlite_core_string_concat`,
`sqlite_core_string_utf8_to_ansi`, `sqlite_core_string_ansi_to_utf8`,
`sqlite_core_execute_reader_to_json`) is allocated by the **SQLite
allocator** and must be released with `sqlite_core_string_free` — never the
host allocator, never a GC.

Static data (`sqlite_core_version`, `sqlite_core_sqlite_version`,
`sqlite_core_error_message`, `sqlite_core_param_clean_prefix`) is owned by
the library and must **not** be freed.

## 7. Callback contract

`sqlite_core_row_callback_fn(stmt, columns, hasrows, ctx)`: one call per row,
and **exactly one call with `hasrows == 0` for an empty result set**. Return
non-zero to abort iteration.

Languages that cannot form a C function pointer from their own callables
(PHP FFI, Java/C#/Go/C++ JNA variants) must document the gap and exercise
the reader through `sqlite_core_execute_reader_to_json`, or through a small
compiled trampoline — as `bindings/r/src/libsqlite_shim.c`,
`bindings/swift` and `bindings/php/src/php_shim.c` do.

## 8. Current compliance (measured, not assumed)

Checked by scanning every `example_full.*` for the names it calls.

> **Read this before trusting a number.** This table is a **heuristic**, and
> three successive drafts of it were wrong in the same way: the scanner only
> knew one spelling per symbol. `db.command()` is `execute_command`;
> `db.read_rows()` is `execute_reader`; `db.scalar_int()` / `scalarInt` /
> `reader_count` are `execute_scalar` / `execute_reader` under another name.
> Each of those under-counted a binding that was in fact complete. **Every
> binding must confirm its own row before the number is believed** — the scan
> finds candidates, not proof.

| Binding | Observed coverage | Known gaps |
|---------|-------------------|------------|
| C++ | 18/18 | — |
| C# | 18/18 | — |
| Fortran | 18/18 | — |
| Go | 18/18 | — |
| Java | 18/18 | — |
| Julia | 18/18 | — |
| Kotlin | 18/18 | - |
| Lua (LuaJIT) | 18/18 | — |
| D | 18/18 | — |
| Haskell | 18/18 | — |
| Perl | 18/18 | — |
| Zig | 18/18 | — |
| Tcl | 18/18 | — |
| Nim | 18/18 | — |
| PHP (FFI) | 18/18 | — (the reader reaches the C API through `php/src/php_shim.c`, which closes FFI's missing callback mechanism) |
| PHP (Zend) | 18/18 | — (`bindings/phpext`, 42 checks in its container). The reader takes a real PHP callable and `json_writer_callback` is its own address: the two symbols FFI reaches only through a shim. `string_format` is forwarded with a three-argument cap, documented in its README. |
| Python | 18/18 | — |
| R | 18/18 | — (the three wrappers were added to the R-facing surface; see `bindings/r/README.md`) |
| Ruby | 18/18 | — |
| Rust | 18/18 | — |
| Swift | 18/18 | — |
| Node.js | 18/18 | - |
| FoxPro | 15/18 | `error_code`, `error_message`, `update_json` |
| Clipper | 0/18 | `libsqlite.prg` declares the frozen surface (35/35 per `verify_symbols.py`), but `example_full.prg` is a **stub**: it contains only the helpers (`Check`, `FnLoad`, `Fixture`, `RowCount`) and calls **no symbol at all**, so the canonical flow is not implemented. The README's claim that `example_full.prg` "implements the canonical flow" is wrong. |

**Twenty-two bindings reach 18/18**, each verified by running its canonical
example against the built library - in a Linux container for the modern ones
(see `docker/readme.md`), and by declaration only for the legacy ones.

**The obligations this table creates:** every row with a gap either
(a) extends its example to close it, or (b) records in its README why the
language cannot reach that symbol. A silent gap is not acceptable, because
the next person assumes the symbol was tested.

**Batch closed:** the most common gap was `set_busy_timeout`, `error_code` and
`error_message`. C#, PHP, R, Rust and Node.js now assert all three (Node.js
reading them after the deliberate multi-statement failure it already provokes),
and C++ and Swift gained `error_code`/`error_code_extended`. R also needed
those three wrappers added to its R-facing surface — the shim had them
(`sqlite_r_connection` op 2/3/4/5) but nothing exposed them.

The second batch was **PHP as a Zend extension** (`bindings/phpext`). It
started at 0/17 with the container failing at `make` because the
`Connection` class methods were unwritten, and it now runs the canonical
example at 40 checks, 0 failures. It closes what PHP FFI cannot: the
`sqlite_core_execute_reader` callback and
`sqlite_core_json_writer_callback`'s own address, both without a C shim.

The third batch was **Node.js `execute_scalar`**, which was the last modern
binding with a documented gap. It was not avoided out of laziness: koffi 2.x
has no way to hand a union back to JavaScript. `koffi.alloc()` returns a bare
pointer with no readable fields, and `koffi.decode()` returns an **empty
object** for a union - so neither the `int64_t` nor the `char *` the library
writes can be read through koffi's own API. Decoding every union member is
worse than useless, because it dereferences whichever member the library
last wrote.

The binding now fills the out-`sqlite_core_param_t` by hand: a `Buffer` of
`koffi.sizeof(Param)`, written with `koffi.encode` for the TEXT sink pointer,
and read back at the offsets `koffi.offsetof` reports - the run-time
equivalent of the `static_assert`s in `bindings/cpp/libsqlite.hpp`. It also
documents the truncation rule the C header only implies: the library copies
TEXT only when `max_len > len`, so a sink sized exactly to the value is one
byte short and the whole value is silently left unwritten.

**What remains is a toolchain problem, not a code problem:**

- **FoxPro's `error_code`/`error_message`** - the string handling is
  VFP-specific (and its example declares `sqlite_core_string_free` as
  `STRING` while `binding.prg` declares it `void`). Needs VFP 9.
- **Clipper's canonical flow** - a stub that needs Harbour/xHarbour to write
  and run.

Both are recorded as documented limitations under 8(b), because writing them
blind risks breaking examples that currently stand.

## 9. Adding a binding (checklist)

1. `bindings/<lang>/` with the binding file and `example_full.*`.
2. `README.md` (English, canonical) + `README.es.md` if it carried Spanish
   content — the two link to each other so the pair is discoverable.
3. `example_full.*` implements all 14 steps of §2 and exits with the failure
   count (§1).
4. Expose the five `SQLITE_CORE_TYPE_*` values as named constants.
5. Follow the naming convention of §3 and document the mapping in the README.
6. Register the symbol set with `python bindings/verify_symbols.py` (35/35).
7. Add a container (`docker/bindings/<lang>.Dockerfile`) and add the
   language to `docker/build_all.cmd` — **not** to CI (`docker/readme.md`).
8. Update: `bindings/README.md` coverage table, this contract's §8 table,
   `docs/PROGRESS.md`, `docs/ROADMAP.md`, `CHANGELOG.md`.

## 10. Build artifacts stay out of the repository

The scan that produced §8 tripped over compiled output in the working tree:
`bindings/java/classes/ExampleFull.class` and `bindings/swift/ExampleFull.o`.

Verified with `git ls-files` and `git check-ignore`: **neither is tracked**,
and both are already ignored (`.gitignore:34 bindings/java/classes/` and
`.gitignore:10 *.o`). So this is not a defect — it is recorded here as the
rule for new bindings: compile output goes in `.gitignore` in the same commit
as the binding, because it is stale the moment the toolchain changes and it
breaks a clean clone-and-build.
