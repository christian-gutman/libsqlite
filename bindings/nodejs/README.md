# Node.js (koffi)

`libsqlite.js` declares the full frozen API (35 symbols) with `koffi`;
`example_full.js` is the canonical flow. Single dependency: `koffi`.

## API

- `updateJson(handle, table, json, keyColumn, err, errLength)` — updates the
  rows selected by `keyColumn` from a JSON object array, never writes the key
  column, and returns the number of updated rows (negative on failure).

```bash
npm install koffi
node example_full.js ../../bin/x64-Windows/shared/Release/libsqlite3.dll
# (or the .so / .dylib path; argv[2] overrides the default search)
```

Notes learned while building this binding (all applied in the files):

- **Unions**: pass plain JS objects to struct-pointer parameters —
  `koffi` converts them (`{ name, type, Direction, value: { iVal } }`).
- **Out pointers**: declare them in the signature with
  `koffi.out(koffi.pointer("int"))` (not the `"int *"` string) and pass
  `[0]`; `koffi` writes through it.
- **`char **` out**: `koffi` dereferences it for you — the value arrives
  already as a JS string, so **do not** call `sqlite_core_string_free` on
  it (that was a heap corruption before this was understood).
- **Callbacks**: `koffi.register(fn, koffi.pointer(proto))` where the
  proto is `koffi.proto("name", "int", ["void *", "int", "int", "void *"])`;
  the proto must be declared before the function table that uses it.
- **Unions cannot be read back.** `sqlite_core_execute_scalar`'s
  out-parameter is a whole `sqlite_core_param_t`, and koffi 2.x offers no way
  to read one: `koffi.alloc(type, count)` returns a bare pointer with no
  readable fields, and `koffi.decode()` returns an **empty object** for a
  union — so neither `value.iVal` nor `value.blob_or_text.len` can be read
  through koffi's own API. Decoding every member is worse than useless: it
  dereferences whichever union member the library wrote last.
  `libsqlite.js` therefore fills the out-struct by hand — a `Buffer` of
  `koffi.sizeof(Param)`, written with `koffi.encode` for the TEXT sink
  pointer and read back at the offsets `koffi.offsetof` reports. Those
  offsets are asserted at load time, which is the run-time equivalent of the
  `static_assert`s in `bindings/cpp/libsqlite.hpp`.
- **`execute_scalar` and TEXT need one byte of slack.** The library copies
  TEXT only when `max_len > len`, and it writes the length *without* the NUL
  while still NUL-terminating — so a sink sized exactly to the value is one
  byte short, the value is left entirely unwritten, and the call still
  returns `SQLITE_OK`. A 256-byte default sink is the safe answer.
- **An empty result set is a success.** `execute_scalar` over zero rows
  reports `type = SQLITE_CORE_TYPE_NULL` with `SQLITE_OK`, exactly like .NET
  `ExecuteScalar` returning `null`. So does a literal `NULL` column — the two
  are indistinguishable, which is the point.
- Verified against the x64 build: 34 checks, 0 failures.