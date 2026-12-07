# D

[Español](README.es.md)

`libsqlite.d` declares the full frozen API (35 symbols) with `extern(C)`;
`example_full.d` is the canonical flow. No dependencies beyond LDC.

```bash
ldc2 -release -of=example_full example_full.d libsqlite.d \
     ../../bin/x64-Linux/shared/Release/libsqlite3.so
LD_LIBRARY_PATH=../../bin/x64-Linux/shared/Release ./example_full
```

The `.so` is passed **positionally** rather than through `-lsqlite3 -L…`: that
is the one way to make the binary link against exactly the library that was
just built, instead of whichever `libsqlite3.so` the linker finds first on a
system that also has a Python or Ruby with its own SQLite in it.

Notes learned while building this binding (all applied in the files):

- **`alias X = 0;` does not compile.** D's `alias` expects a *type*, so a
  manifest constant is spelled `enum Type_NULL = 0;`. The error is
  `basic type expected, not '0'`, which reads like a parse failure and is
  not: it is the alias declaration closing early.
- **`cstr()` returns `char *`, not `immutable(char) *`.**
  `Param.value.blob_or_text.ptr` is a `char *` in the C header, and a
  `char *` converts implicitly to the `const(char) *` every other parameter
  wants — while the reverse conversion does not exist. The buffer is freshly
  allocated and the library only reads it.
- **D's `toStringz` returns a GC pointer nobody references.** It allocates
  through `new` and hands back `.ptr`, so the slice can be collected while
  the library still reads it. `libsqlite.cstr()` allocates the slice itself
  and the caller keeps it — the same rule as `char[?]` buffers in LuaJIT.
- **`extern(C)` closures do not exist in D.** `sqlite_core_execute_reader`
  needs a plain C function pointer, so the callback state is module-level and
  the example is deliberately single-threaded. §7 of the contract is
  satisfied with a dedicated `extern(C)` function that returns `1`, and the
  example asserts the library calls it exactly once more — for the row where
  the return is non-zero — and never again.
- **`Param` is default-initialised to zeroes.** That is what makes
  `Param scalar;` usable as an out-parameter: only the members the library
  writes carry a value afterwards, and `type` is the one that says which.
- **`sqlite3_int64` is `long`.** D's `long` is 64 bits on every platform the
  project builds for, and identical to the C `long long` the header uses on
  LP64.
- **Union access is the plain C one.** Because D maps the C union directly,
  `p.value.iVal` and `p.value.blob_or_text.ptr` are the same members the C
  code writes, so `execute_scalar` has no special case — the TEXT sink is a
  stack `char[256]` whose `.ptr` and `.length` are stored in the out-param,
  and the value comes back with `len` bytes and no NUL. The library needs
  `max_len > len`, so a sink sized exactly to the value is one byte short
  and the value is left unwritten: both outcomes are asserted.
- Verified against the x64 build: **35 checks, 0 failures**.

## Mapping (CONTRACT.md §3)

- `sqlite_core_update_json(db, table, json, key_column, err_buf, err_buf_max)`
  updates the rows selected by `key_column` from a JSON array of objects and
  returns the number of updated rows, or a negative error code.

D keeps the C names: `sqlite_core_open_or_create` and the rest are declared
as-is inside one `extern (C)` block, so there is nothing to map and the
canonical example reads like the C one. The D-side contribution is
`cstr()` (the NUL-terminated copy), `take()`/`cstrOf()` (the two string
lifetimes) and `errbuf()`.