# C# / .NET

`LibSqlite.cs` declares the full frozen API (35 functions) with
P/Invoke; `Param` reproduces the `sqlite_core_param_t` union with
`[FieldOffset]` and the callback is a `RowCallback` delegate.

## API

- `Lib.UpdateJson(db, table, json, keyColumn, errBuf, max)` — updates the rows selected by `keyColumn` from a JSON array of objects and returns the number of updated rows, or a negative error code.

```bash
# from bindings/csharp (targets net8.0; see csharp.csproj)
dotnet build -c Release
cp ../../bin/x64-Windows/shared/Release/libsqlite3.dll bin/Release/net6.0/
dotnet run --no-build -c Release
```

Notes:

- `Lib.PtrToStringAnsi` reads static strings (versions, error messages);
  `Lib.PtrToStringFree` also releases the SQLite-allocated ones
  (`string_format`, `string_concat`, `*_to_ansi/utf8`,
  `execute_reader_to_json`). Never free with `Marshal.FreeHGlobal`.
- `Lib.Text` keeps the parameter text in unmanaged memory
  (`StringToHGlobalAnsi`) — release the handles after the call
  (`Marshal.FreeHGlobal`) as the example does.
- Verified in the Linux container (`docker\build.cmd csharp`): **25 checks, 0 failures**.