# Lua (LuaJIT FFI)

[Español](README.es.md)

`libsqlite.lua` declares the full frozen API (35 symbols) with LuaJIT's FFI;
`example_full.lua` is the canonical flow. No dependencies: the FFI module
ships with LuaJIT.

```bash
luajit example_full.lua ../../bin/x64-Linux/shared/Release/libsqlite3.so
# (or the .dll / .dylib path; argv[1] overrides the default search)
```

**LuaJIT only.** `require("ffi")` does not exist in PUC Lua. A PUC Lua binding
would need an extension module (Lua::FFI or luaffi), which is the same
trade-off every script language here makes: the interpreter either parses C
declarations itself or links a shim.

Notes learned while building this binding (all applied in the files):

- **The FFI parses C.** `libsqlite.lua` does not translate the API, it copies
  the declarations from `src/sqlite/core/*.h` verbatim into one `ffi.cdef`
  block, `sqlite_core_param_t`'s union included. LuaJIT is the first binding
  in this repository that needs **no** reinterpretation of the parameter
  struct: `p.value.iVal` and `p.value.blob_or_text.ptr` are the same members
  the C code writes, so `execute_scalar` has no special case and no
  out-parameter dance.
- **`ffi.cast` to a callback uses the pointer type, not that type plus
  `*`.** `ffi.cast("sqlite_core_row_callback_fn *", fn)` is a pointer *to a*
  pointer, and LuaJIT refuses it with `cannot convert 'function' to
  'int (**)()'`. The target is `ffi.cast("sqlite_core_row_callback_fn", fn)`.
- **The callback cast owns the Lua function.** LuaJIT builds a real C thunk
  and keeps the closure alive for as long as the cdata exists, so the example
  stores the result in a local. It must not be a temporary inside the call
  expression.
- **Non-zero from the callback aborts the reader** (CONTRACT.md §7), and the
  example asserts it: the callback is called once more — for the row where it
  returns non-zero — and then never again.
- **Result buffers are `char[?]` allocated by the caller.** `err_buf` is
  `ffi.new("char[?]", 256)`; `get_blob`'s sink is sized from the fixture.
- **`char **` out-parameters** (`execute_reader_to_json`) are
  `ffi.new("char *[1]")`, and the returned pointer is a heap string owned by
  the SQLite allocator: `libsqlite.take()` reads it and calls
  `sqlite_core_string_free`, exactly like the other bindings.
- **Heap string lifetimes.** `ffi.new("char[?]", n, s)` allocates LuaJIT-managed
  memory that lives until the cdata is collected. Parameters that carry text
  keep their buffer on the returned spec table, so it outlives the call.
- **`int64_t` is a `long long` here.** `sqlite3_int64` is declared as
  `long long`, which is 64 bits on every platform the project builds for, and
  integer literals for it need no `LL` suffix in LuaJIT (a Lua number holding
  an exact integer converts to `long long` losslessly). A value past 2^53
  would not survive the trip, so the binding documents that as the
  double-precision limit of the host.
- **`sqlite_core_string_format` is variadic** and LuaJIT declares it as such.
  The example calls it with one format argument; extra arguments are passed
  as additional call arguments, which is what the C `va_list` receives.
- **`execute_scalar` and TEXT need one byte of slack**, as everywhere else:
  the library copies only when `max_len > len` and still NUL-terminates, so a
  sink sized exactly to the value is one byte short. The example asserts both
  outcomes.
- Verified against the x64 build: **34 checks, 0 failures**.

## Mapping (CONTRACT.md §3)

- `lib.sqlite_core_update_json(db, table, json, key_column, err_buf, err_buf_max)`
  updates the rows selected by `key_column` from a JSON array of objects and
  returns the number of updated rows, or a negative error code.

Lua keeps the API's own names: there is no casing convention to translate a
`snake_case` C symbol *into*, so every function is called as
`lib.sqlite_core_<name>`. The binding's contribution is the parameter
constructor (`libsqlite.params{...}`), the string helpers (`take` / `read`)
and the callback cast, so the canonical example reads as plain Lua and never
touches a cdata layout.