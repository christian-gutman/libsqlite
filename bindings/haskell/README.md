# Haskell (GHC FFI)

[Español](README.es.md)

`LibSqlite.hs` declares the full frozen API (35 symbols) with GHC's FFI;
`ExampleFull.hs` is the canonical flow. No dependencies beyond GHC.

```bash
ghc --make -O2 -Wall -Werror -o examplefull ExampleFull.hs LibSqlite.hs \
    -L../../bin/x64-Linux/shared/Release -lsqlite3
LD_LIBRARY_PATH=../../bin/x64-Linux/shared/Release ./examplefull
```

## JSON API

- `sqliteCoreInsertJson` — inserts a JSON array of objects into a table.
- `sqliteCoreUpdateJson` — updates rows selected by `key_column` from a JSON
  array of objects; returns the number of updated rows, or a negative error
  code on failure.

Notes learned while building this binding (all applied in the files):

- **`sqlite_core_execute_reader` must be `safe`, not `unsafe`.** It is the
  one function in the frozen surface that calls *back* into Haskell, and an
  `unsafe` import that re-enters the runtime kills the process with
  `schedule: re-entered unsafely`. Same for the `"wrapper"` import that
  builds the callback. Every other import in the module stays `unsafe`,
  because none of them re-enters.
- **An explicit import list is the one place Haskell will not find a type
  you forgot.** `FunPtr` lives in `Foreign.Ptr`, but `import Foreign.Ptr
  (Ptr, nullPtr, castPtr)` excludes it, and the error message points at the
  right module and the wrong reason.
- **`-Werror` is load-bearing here.** The example compiles with
  `-Wall -Werror` in the container, so the three warnings it raised while
  being written (an unused `Foreign.C.String` import, a shadowed `v`, an
  `err`/`errLen` pair `get_blob` never takes) are fixed rather than
  suppressed.
- **`ghc --make` is required with `-o`.** Without `--make`, GHC compiles each
  file separately and reports `<no location info>: output was redirected
  with -o, but no output will be generated because there is no Main module`.
- **`-Wunused-imports` also catches the module you import for one type and
  then stop using.**
- **The parameter struct is a hand-written `Storable` instance.** The layout
  is 40 bytes with the union at offset 24, and `poke` writes exactly one
  union member because `Value` is a sum type, not a record: `VInt` for an
  integer, `VBlob ptr len max_len` for a TEXT destination. `peek` chooses
  the member by `pType`, which is the same rule the C code follows — so
  `execute_scalar` is a plain call and not a reinterpretation of bytes.
- **`Param` is zero-initialised by `poke`,** which is what makes it usable as
  an out-parameter: after the call only the members the library wrote carry a
  value, and `pType` says which.
- **`sqlite_core_string_format` is variadic and GHC cannot build a C
  `va_list`.** The import gives it a fixed three-argument signature
  (format, one `CInt`, one `CString`) — the combinations the example needs
  work, and anything else is not reachable from Haskell. `takeCString`
  releases the result, exactly as `php` does.
- **`ghc` needs the library on `-L` plus `-l`, not a positional path.** The
  `-L` directory is the one the container just built, so the binary links
  against that build rather than whatever the host has installed.
- Verified against the x64 build: **34 checks, 0 failures**.

## Mapping (CONTRACT.md §3)

The C name, lower-cased where the header used a capital:
`sqlite_core_open_or_create` → `sqliteCoreOpenOrCreate`. The Haskell-side
contribution is `Value` (the union as a sum type), `takeCString`/`peekMaybe`
(the two string lifetimes), `withErrBuf`, `withParams` and `cstr`.