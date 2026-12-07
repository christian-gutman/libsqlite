# Python (ctypes)

No compilation, no external packages. Full frozen API in `binding.py`.

## API

- `Lib.update_json(db, table, json, key_column, err_buf, err_buf_max)` — updates the rows selected by `key_column` from a JSON array of objects and returns the number of updated rows, or a negative error code.

```bash
# from bindings/python, against a locally built library
python example_full.py ../../bin/x32-Windows/shared/Release/libsqlite3.dll
python example_full.py ../../bin/x64-Linux/shared/Release/libsqlite3.so
```

Notes:

- Verified in the Linux container (`docker\build.cmd python`): **25 checks, 0 failures**, CTest 7/7.

- Strings returned by the library are decoded as UTF-8 and released with
  `sqlite_core_string_free` (see `Lib.string`) — never with `free()`.
- `SqliteCoreParam` mirrors the C union; `text()`/`integer()` build the
  common parameter kinds.
- The row callback receives `hasrows == 0` once for empty result sets.
