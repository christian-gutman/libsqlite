# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/)
and this project adheres to [Semantic Versioning](https://semver.org/).

Version numbers follow `major.minor.patch`, where `major` is `0` while the
API is considered unstable. The embedded SQLite engine version is reported
separately by `sqlite_core_sqlite_version()`.

## [Unreleased]

### Added

- **`sqlite_core_update_json`** - the UPDATE mirror of `sqlite_core_insert_json`,
  and the **35th** exported symbol:

  ```c
  int sqlite_core_update_json(sqlite3 *db, const char *table_name,
                              const char *json_str, const char *key_column,
                              char *err_buf, int err_buf_max);
  ```

  The JSON array is parsed by the embedded JSON1 engine, exactly as on the
  insert side. The one new argument is the **key column**: the column that
  selects the row (`WHERE "table"."key" = ?`). The key column is the match
  condition and is **never written** - it is not a `SET` target. The updated
  columns are the keys of the **first** object of the array; a member of that
  first object missing from another object is written as SQL `NULL` (the same
  rule `insert_json` applies), and a table column the first object does not
  mention is left untouched. Values travel as bound parameters prepared from
  the JSON1 engine, so an INTEGER stays an INTEGER and a REAL stays a REAL;
  identifiers are quoted, so a hostile table or column name cannot alter the
  statement. The return value is the number of updated rows (`0` when nothing
  matched) and **every failure is negative** (`-SQLITE_MISUSE` for invalid
  input), never a positive code. An object without a value for the key column
  cannot select a row, so the whole batch is rejected instead of silently
  updating nothing. Transactions behave exactly as in `insert_json`: one
  `BEGIN IMMEDIATE` ... `COMMIT` when none is active, joining the caller's
  transaction otherwise.

  Three findings from writing it, all of them sharp edges that would bite
  again:

  - **`je.value` needs the alias.** `json_each(?1)` alone leaves `je.value`
    unresolvable; the statement has to say `json_each(?1) AS je`. The insert
    path already did, the update path did not, and the engine said
    *"no such column: je.value"* instead of pointing at the missing alias.
  - **The SQL must not be assembled into a guessed buffer.** The first
    version sized the statement with a hand-written estimate and
    `snprintf` silently truncated it, producing a statement that parsed as
    something else entirely. The two builders now grow the buffer with
    `vsnprintf` measuring the length first, so a long table or column name
    can never truncate the statement again.
  - **`++col` and `col - 1` in the same call is undefined behaviour.** The
    order in which a C compiler evaluates function arguments is unspecified,
    so the source column was read before the counter was incremented and
    every value was written as NULL. The counter is now incremented in its
    own statement.

  The C core is covered by `test_regression.c` (three new groups: the update
  behaviour and its validation, the injection guard, and the transaction
  guard) and the example `src/sqlite/examples/json.c` shows the flow. All 22
  verified bindings expose it under their own idiom - `update_json`,
  `UpdateJson`, `updateJson`, `lsqlite_update_json`,
  `Connection::updateJson()` - and the canonical flow is now **20 steps**,
  **18/18** per binding (`bindings/CONTRACT.md` §2 and §8).

- **Node.js `execute_scalar`** - the last documented gap among the modern
  bindings, closed. `bindings/nodejs/libsqlite.js` fills the
  out-`sqlite_core_param_t` by hand, because koffi 2.x cannot hand a union
  back to JavaScript: `koffi.alloc()` returns a bare pointer with no readable
  fields and `koffi.decode()` returns an **empty object** for a union, so
  neither `value.iVal` nor `value.blob_or_text.len` can be read through
  koffi's own API. Decoding every union member dereferences whichever member
  the library wrote last. The out-struct is now a `Buffer` of
  `koffi.sizeof(Param)`, written with `koffi.encode` for the TEXT sink
  pointer and read back at the offsets `koffi.offsetof` reports - the
  run-time equivalent of the `static_assert`s in
  `bindings/cpp/libsqlite.hpp`. Node.js is at **18/18** and its example at
  **34 checks, 0 failures**.
- **Tcl binding** (`bindings/tcl`) - `libsqlite.tcl` + `example_full.tcl`,
  verified in `docker/bindings/tcl.Dockerfile` at **36 checks, 0 failures**.
  Tcl has no FFI at all, so this is the third shim in the repository after R
  and PHP: `critcl` compiles a C block that declares the frozen API one to
  one, on first use.
  **The finding worth the whole binding:** critcl's `string` resulttype is
  `TCL_DYNAMIC` - it takes ownership of the returned `char*` and releases it
  with **`Tcl_Free`**. Every `const char *` in this API points at memory the
  *library* owns, so handing it to a `string` resulttype makes Tcl free a
  block it never allocated and the process aborts with
  `alloc: invalid block`. Four procs became `ccommand`s that set the result
  explicitly and leave the ownership alone. Also recorded: a `char*`
  *argument* is a Tcl string's bytes, so the error buffer has to be C memory
  (`lsqlite_buf`), and Tcl's `eq` compares by UTF-8 characters, so the blob
  round trip is compared as hex. `verify_symbols.py` reports tcl 35/35.

- **Zig binding** (`bindings/zig`) - `libsqlite.zig` + `example_full.zig`,
  verified in `docker/bindings/zig.Dockerfile` at **34 checks, 0 failures**.
  Zig is the one binding here that reaches the real C `va_list`, so
  `sqlite_core_string_format` keeps every arity the library supports instead
  of a recorded fixed-argument limitation. `extern struct` maps the union, so
  the out-parameter of `execute_scalar` is read back as the same union the C
  code wrote. `verify_symbols.py` reports zig 35/35.

- **Perl binding** (`bindings/perl`) - `LibSqlite.pm` + `example_full.pl`,
  verified in `docker/bindings/perl.Dockerfile` at **34 checks, 0 failures**.
  Perl is the only binding in the repository with **no type at all** for
  `sqlite_core_param_t`, and for two different reasons:
  `FFI::Platypus::Record` documents that *"Unions ... are missing, and
  unlikely to be added"*, and the module it recommends instead - `FFI::C` -
  has unions but no string members, and the struct's first member is a
  `const char *`. The parameter is therefore packed with Perl's own `pack`
  and read back with `unpack`, with the offsets asserted at load time. Also
  found and documented: Platypus does not convert a Perl scalar into an
  `opaque` pointer, so every `opaque` argument goes through
  `scalar_to_pointer`; and splitting the `const char *` returns from the
  `char *` returns is what stops `read()` from treating `"1.0.0"` as an
  address. `verify_symbols.py` reports perl 35/35.

- **Haskell binding** (`bindings/haskell`) - `LibSqlite.hs` + `ExampleFull.hs`,
  verified in `docker/bindings/haskell.Dockerfile` at **34 checks, 0
  failures**, compiled with `ghc -Wall -Werror`. GHC maps the C union through
  a hand-written `Storable` instance whose `peek` chooses the union member by
  `type` - the same rule the C code follows - so `execute_scalar` is a plain
  call. `verify_symbols.py` reports haskell 35/35.

- **D binding** (`bindings/d`) - `libsqlite.d` + `example_full.d`, verified in
  `docker/bindings/d.Dockerfile` at **35 checks, 0 failures**. D maps the C
  union directly through `extern(C)`, so like Lua it needs no shim and no
  out-parameter reinterpretation. `verify_symbols.py` reports d 35/35.

- **Lua binding** (`bindings/lua`) - `libsqlite.lua` + `example_full.lua`,
  verified in `docker/bindings/lua.Dockerfile` at **34 checks, 0 failures**.
  LuaJIT's FFI parses C, so the binding copies the declarations from
  `src/sqlite/core/*.h` into one `ffi.cdef` block instead of re-expressing
  them, and `sqlite_core_param_t` arrives as a real LuaJIT type **with its
  union included** - which makes `execute_scalar` the plainest of the 18
  bindings, with no shim, no out-parameter reinterpretation and no
  `int64_t` workaround. `verify_symbols.py` reports lua 35/35.

### Fixed

- **Binding containers**: `docker/bindings/{python,csharp,go,rust,nodejs,java}.Dockerfile`
  plus `docker/build_all.cmd`, which runs every verified language in Linux
  (library build + CTest suite + canonical example against the real `.so`)
  and prints a pass/fail matrix; each image is removed after its run so
  docker disk usage stays flat. FoxPro and Clipper are excluded on purpose
  (Windows-only 16/32-bit consumers of the DLL).
- **Container for the Zend extension** (`docker/bindings/phpext.Dockerfile`):
  builds `bindings/phpext` with phpize, reaching the extension's own code
  instead of stopping at configure. It fixed an include-path bug in
  `config.m4` (the headers were not reachable from the build directory), and
  it now fails at `make` **on purpose**: the `Connection` class methods of
  `bindings/CONTRACT.md` §3 are still unwritten, so the container reports
  exactly which method is missing. Not part of CI.
- **PHP as a native Zend extension** (`bindings/phpext`) - the second of the
  two PHP routes, and the one that reaches what FFI cannot.
  `bindings/phpext/libsqlite.c` is a complete Zend extension over the frozen
  35-symbol API: `LibSqlite\Connection` carries the 26 symbols that need a
  handle, with the `sqlite3*` owned by the object and closed from its
  destructor, seven module-level functions cover the string and version
  helpers, and the five `LIBSQLITE_TYPE_*` constants are registered as
  globals.

  **The reader takes a real PHP callable.** `sqlite_core_execute_reader`'s
  callback is a C function pointer built from a PHP callable, and
  `sqlite_core_json_writer_callback` is exposed by its own address. Both are
  the two frozen symbols PHP FFI cannot reach - which is why this extension
  exists alongside `bindings/php`. `example_full.php` runs the canonical
  flow at **42 checks, 0 failures**.

  Pair of READMEs (`bindings/phpext/README.md` + `README.es.md`) carry the
  one-to-one C -> PHP mapping and the ten extension-specific findings.

### Fixed

- **`config.m4` did not put the library on the link line.** The link rule
  uses `$(LIBSQLITE_SHARED_LIBADD)`, and assigning it (directly, or through
  `PHP_EVAL_LIBLINE` / `PHP_ADD_LIBRARY_WITH_PATH`) left the generated
  Makefile without it. The `.so` built with **every** `sqlite_core_*` symbol
  unresolved - `ld` allows that in a shared module - and `dlopen` failed at
  load time with `undefined symbol: sqlite_core_json_writer_callback` while
  `readelf -d` showed a DT_NEEDED holding only `libc.so.6`. Now
  `PHP_SUBST(LIBSQLITE_SHARED_LIBADD)` after the assignment, and `-lsqlite3`
  (not `-llibsqlite3`, which would look for `liblibsqlite3.so`). The
  container asserts the DT_NEEDED before writing the `.ini`, so that failure
  mode has a name.
- The extension is enabled through **a real `.ini`**
  (`30-libsqlite.ini` in the conf.d `php -i` reports), not a `-d` flag on
  the command line: the difference between proving the `.so` exists and
  proving the engine loads it.

### Limitations

- `libsqlite_string_format` accepts **at most three arguments**. PHP cannot
  build a C `va_list` at run time, so the wrapper dispatches on each
  argument's PHP type. Every combination of up to three int/float/string
  arguments works; a fourth, or any other type, raises.
- `sqlite_core_string_free` is internal: the extension copies every returned
  `char*` into a `zend_string`, so PHP never owns a library pointer.

### Fixed

- **Rust binding with rustc 1.97+**: `#![allow(dead_code)]` inside an
  `include!`d file is rejected ("an inner attribute is not permitted in
  this context"), so the example stopped compiling with current
  toolchains. The attribute moved to `bindings/rust/example_full.rs` (the
  file that does the include) and `libsqlite.rs` documents why.
- **Rust linking on Unix**: `#[link(name = "libsqlite3")]` becomes
  `-llibsqlite3` and the linker looks for `liblibsqlite3.so`. The name is
  now platform-specific (`libsqlite3` on Windows, where the import library
  is `libsqlite3.lib`; `sqlite3` on Unix, which maps to `libsqlite3.so`),
  and no `-l:libsqlite3.so` link-arg is needed: `-L native=<dir>` suffices
  everywhere. Both defects were found by the Rust Linux container — the
  host-only verification had used an older rustc and never linked on Linux.
- **Container exit codes**: every `bindings/<lang>.Dockerfile` now captures
  the example's exit status and re-raises it (`rc=$?; echo ..._EXIT=$rc;
  exit $rc`). The trailing `echo` used to mask failures, so `docker run`
  reported success even when the example failed.
- **Language bindings** (`bindings/`): Python, C#, C++, Swift, Go, Rust,
  Node.js, Java and R now wrap the frozen API, each with a canonical
  example verified against a real build (25/25, 25/25, 32/32, 36/36,
  21/21, 25/25, 34/34, 26/26 and 27/27 checks respectively, all of them
  also inside their Linux containers). Every binding is checked against
  `src/sqlite/core/sqlite.def` by `bindings/verify_symbols.py` (35/35
  symbols in all of them).
- **Swift binding** (`bindings/swift`): `include/libsqlite.h` +
  `module.modulemap` make the frozen surface importable with `import
  libsqlite3`, and `LibSqlite.swift` adds the Swift layer — `Connection`
  (class, closes in `deinit`), `ParamSet` (own native copies of name and
  value, allocated stable array), `takeString` / `staticString` following
  the allocator rule, the dedicated `sqlite_core_begin/commit/
  rollback_transaction` wrappers, a `@_silgen_name` binding for the C
  variadic `sqlite_core_string_format` (Swift marks imported variadics
  unavailable) and a C counting trampoline (`sqlite3_stmt*`+context, because
  a C function pointer cannot be formed from a context-capturing closure).
  `readerJsonCallback()` also drives `sqlite_core_json_writer_callback`.
- **Swift container**: `docker/bindings/swift.Dockerfile` (`swift:6.0`)
  compiles with `swiftc -I include` against the Linux shared object.
- **Ruby binding** (`bindings/ruby`): `libsqlite.rb` binds the frozen
  35-symbol surface with the `ffi` gem. `Fiddle` from the standard library
  was tried first and rejected: `Fiddle::Closure` is broken on Ruby 3.x
  (calling the trampoline raises "undefined method 'call' for an instance
  of Fiddle::Closure"), so the binding uses ffi's first-class callbacks (a
  Ruby `Proc` passed to the attached `execute_reader`). `ParamSet` builds
  `sqlite_core_param_t[]` in raw memory (offsets from
  `FFI::Platform::ADDRESS_SIZE / 8`, valid on LP64 and ILP32), and every
  returned string follows the allocator rule (`take_string` releases the
  heap ones with `sqlite_core_string_free`).
- **Ruby container**: `docker/bindings/ruby.Dockerfile` (`ruby:3.3`) runs
  the example against the Linux shared object; ruby joins `build_all.cmd`
  (ten languages).
- **Julia binding** (`bindings/julia`): `libsqlite.jl` binds the frozen
  35-symbol surface with `ccall` — no packages. The library is loaded with
  `Libdl.dlopen(path, RTLD_LAZY | RTLD_GLOBAL)` and reached with the
  name-only `ccall` form (Julia 1.11 rejects a pointer in the library
  position). `ParamSet` builds `sqlite_core_param_t[]` in raw memory, the
  row callback is a Julia function wrapped with `@cfunction` (the state
  lives in module-level `Ref`s, since a closure cannot be used there), and
  `json_writer_callback` drives the exported
  `sqlite_core_json_writer_callback`. The gate
  (`bindings/verify_symbols.py`) caught three symbols the first version did
  not wrap (`sqlite_core_open_ex`, `sqlite_core_string_ansi_to_utf8`,
  `sqlite_core_string_utf8_to_ansi`); they are now bound and exercised by
  the example (34 checks).
- **Julia container**: `docker/bindings/julia.Dockerfile` (`julia:1.11`)
  adds only the compiler + cmake the library needs, then runs the example
  against the Linux shared object; julia joins `build_all.cmd` (eleven
  languages).
- **Fortran binding** (`bindings/fortran`): `libsqlite.f90` declares the
  frozen 35-symbol surface with `iso_c_binding` (`interface` blocks with
  `bind(c, name=...)` plus `bind(C)` derived types), and the union of
  `sqlite_core_param_t` is represented by a single `(addr, len, max_len)`
  type where `dVal`/`iVal` share bytes with `blob_or_text.ptr` (written with
  `transfer()`). The reader callback is a Fortran function passed with
  `c_funloc`. Fortran's memory rule — `c_loc()` of a local buffer would
  dangle — is documented, and every string the C side read is owned by the
  caller.
- **Fortran container**: `docker/bindings/fortran.Dockerfile` runs on
  `ubuntu:24.04`, because the official `gcc:<ver>` images cannot install
  `gfortran` (the Debian `gfortran` alternatives package fails its
  post-installation script there); it compiles the module first (gfortran
  emits `libsqlite.mod`) and runs the example.
- **Kotlin binding** (`bindings/kotlin`): mirror of the Java binding on the
  JVM side (JNA interface with the 35 symbols), with a Kotlin layer
  (`Sqlite.ParamSet` building the `sqlite_core_param_t[]` array in native
  memory, and `Sqlite.Connection` wrapping the handle). `sqlite_core_json_writer_callback`
  is bound but not passed as a callback (a symbol bound with `Native.load`
  has no address you can hand to JNA), which is the same choice the Java,
  C#, Go and C++ bindings make; the reader callback is a Kotlin `fun
  interface ... : Callback` (SAM conversion).
- **Kotlin container**: `docker/bindings/kotlin.Dockerfile`
  (`eclipse-temurin:17`) installs the Kotlin compiler (GitHub release) and
  the JNA jar (Maven Central) and then compiles/runs the example with
  `kotlinc` / `kotlin`; kotlin joins `build_all.cmd` (thirteen languages).
- **Nim binding** (`bindings/nim`): `libsqlite.nim` declares the frozen
  35-symbol surface with `{.importc, dynlib: libname.}` — Nim resolves the
  symbols in the library at run time, so there is no wrapper library and no
  link-time dependency — and the C union of `sqlite_core_param_t` is declared
  with Nim's `{.union.}` pragma (exact 16-byte layout on LP64). The reader
  callback is a top-level `{.cdecl.}` proc (a cdecl proc cannot capture the
  environment), `ParamSet` owns the `cstring` copies, and the JSON document
  is also built by driving `sqlite_core_execute_reader` with the exported
  `sqlite_core_json_writer_callback`.
- **Nim container**: `docker/bindings/nim.Dockerfile` (`nimlang/nim:2.0.14`)
  builds the library, runs the CTest suite and compiles/runs the example
  with `nim c -d:release`; nim joins `build_all.cmd` (fourteen languages).
- **R shim no longer calls engine internals**: the JSON path used
  `sqlite3_mprintf` / `sqlite3_realloc` / `sqlite3_free`, which the frozen
  export list does not contain (they link on Linux, where the shared object
  is built with default visibility, but **not** against the Windows DLL).
  The document is now assembled with `sqlite_core_string_format` /
  `sqlite_core_string_concat` / `sqlite_core_string_free` — all part of the
  35 exported symbols.
- **R binding** (`bindings/r`): `libsqlite.R` + `src/libsqlite_shim.c`
  (compiled with `R CMD SHLIB`). The shim is unavoidable — R's `.C()`
  discards the C return value (the `sqlite3*` handle would be unreachable),
  cannot build `sqlite_core_param_t` (a union with native pointers), has no
  `sqlite3_int64` representation and cannot turn an R closure into the
  `execute_reader` callback. It re-implements nothing: every entry point
  calls the frozen API, including `sqlite_core_json_writer_callback`
  (`reader_json_callback()`), and releases every returned string with
  `sqlite_core_string_free`.
- **R container**: `docker/bindings/r.Dockerfile` (`r-base` + `r-base-dev`)
  compiles the shim and runs the example against the Linux shared object.
- **Chunked BLOB writes**: `sqlite_core_insert_blob` and
  `sqlite_core_update_blob` stream a file into a BLOB column through the
  incremental blob I/O API in chunks (64 KiB default, configurable;
  constant memory). `insert_blob` inserts a new row (`zeroblob`) or upserts
  an existing `rowid`; `update_blob` writes onto an existing row and never
  grows the column silently (`SQLITE_CORE_BLOB_TOO_SMALL`, -3).
- **`sqlite_core_last_insert_rowid`**: exported wrapper for the rowid of
  the last insert (the engine call is not exported in shared builds, so
  consumers had to run `SELECT last_insert_rowid()` through
  `sqlite_core_execute_scalar`).
- Shared internals moved to a private header
  (`core/sqlite_core_internal.h`): single-statement guard, UTF-8 prepare
  helper, identifier quoting and error copying now live in
  `sqlite_core.c`, so the modules cannot drift apart.
- **PHP binding** (`bindings/php`): `libsqlite.php` declares the frozen
  35-symbol surface with PHP's compiled-in FFI (no external packages) and
  `example_full.php` runs the canonical example. Verified in the Linux
  container: 28 checks, 0 failures, CTest 7/7.
  What the container forced (all of it encoded in the files):
  1. The official `php:*` images are compiled from source **without FFI**
     (`php -m` shows no FFI and there is no `/etc/php/*/mods-available`
     tree to phpenmod it), so the Dockerfile uses `debian:bookworm-slim`
     with `php-cli` + `php8.2-ffi`.
  2. FFI must be detected with `extension_loaded('ffi')` /
     `class_exists('FFI')` — `defined('FFI_SCOPE')` is **false** even when
     FFI is loaded, so that check rejected every valid runtime.
  3. `die()` exits with status **0**, which masks a failure in a container
     CMD that reports the example's exit code: the binding writes to STDERR
     and `exit(2)`.
  4. `FFI::load()` takes one argument (a header *file*); declaring inline
     code and linking a library is `FFI::cdef($code, $lib)`.
  5. Types are declared in C syntax (`int(*)(void*,int,int,void*)`), not
     PHP closure syntax — `FFI::type()` raises a ParserException on the
     latter.
  6. Custom structs must be allocated through the **instance**
     (`$lib->new('sqlite_core_param_t', ...)`): the static `FFI::new()`
     resolves against the preloaded scope, which does not know this cdef.
  7. FFI refuses to assign an **owned** pointer into a struct's `char *`
     field ("Attempt to perform assign of owned C pointer"), so parameter
     buffers are created non-owned and pinned in a keep-list.
  8. A C function returning `char *` is converted by FFI into a PHP
     string, destroying the pointer before it can be released; the
     heap-returning functions are declared `void *` so the allocator rule
     (`sqlite_core_string_free`) can still be honoured.
  9. `memcpy` of `strlen+1` bytes from a PHP string raises "Attempt to
     read over string boundary": copy the length and terminate by hand.
  10. `addr`, `memcpy`, `sizeof`, `string`, `isNull` and `cast` have **no
      instance form** (the FFI object's `__call` falls through to a C
      function lookup) — only `new` and `type` do; those two go through
      the instance, the rest are static.
  11. **PHP FFI has no callback mechanism at all** (`FFI::callback` does
      not exist — the full method list is cdef, load, scope, new, free,
      cast, type, typeof, arrayType, addr, sizeof, alignof, memcpy,
      memcmp, memset, string, isNull), so pure FFI cannot drive
      `sqlite_core_execute_reader` nor hand it the exported
      `sqlite_core_json_writer_callback` — the same limitation the Java,
      C#, Go, C++ and Kotlin bindings hit.
- **PHP C shim** (`bindings/php/src/php_shim.c`, built as
  `libsqlite_shim.so` / `.dll`): ~120 lines that close that gap without
  re-implementing any behaviour, exactly like the R shim and the Swift
  trampoline. `sqlite_php_reader_rows` drives `execute_reader` through a C
  trampoline; `sqlite_php_reader_json` drives it with the exported
  `sqlite_core_json_writer_callback` plus a `sqlite_core_json_builder_t`
  context, wrapping the document with the same `"[\n"…"\n]"` protocol
  `execute_reader_to_json` uses; `sqlite_php_json_writer_callback` exposes
  the frozen callback's address. The example compares the shim's document
  with `execute_reader_to_json` **byte for byte**. The shim is compiled
  inside each container for the platform that runs it, so nothing prebuilt
  is shipped, and it includes `<stdint.h>` for `uintptr_t` (the same fix
  `sqlite_core_builder.c` needed on Linux).
- **Two PHP containers, neither in CI**:
  `docker/bindings/php.Dockerfile` (`debian:bookworm-slim` + `php-cli`/
  `php8.2-ffi`, verified: 28 checks, 0 failures) and
  `docker/bindings/php-windows.Dockerfile`
  (`mcr.microsoft.com/windows/servercore`, MinGW-w64), which needs a
  Windows host and is written but not yet verified there. No binding
  container is wired into `ci.yml`; `docker/readme.md` now says so
  explicitly, and why.
- **CI macOS runners**: `macos-latest` stopped being assigned a runner —
  the macOS jobs sat in the queue with `steps: []` and `runner_id: 0`
  (not a single step executed, not even the checkout) and were cancelled
  after 15 minutes, while every Windows and Ubuntu job passed. A commit
  that only touched READMEs "failed" the same way, which confirms it was
  never the code. The matrix pins `macos-14` (arm64, matching the
  documented `bin/arm64-Darwin` output) and both jobs carry
  `timeout-minutes: 30`, so a queue problem now fails fast instead of
  hanging.

### Fixed

- **Linux/Unix compilation**: `sqlite_core_builder.c` now includes
  `<stdint.h>` explicitly. `SIZE_MAX` was only available through headers
  MSVC pulls in transitively, so the shared library failed to build with
  gcc/clang (found by the CI Linux jobs).
- **Unix linkage**: the library now links `Threads::Threads`,
  `${CMAKE_DL_LIBS}` and `m` explicitly. Required by `SQLITE_THREADSAFE=1`
  and by the engine's runtime extension/math use on distributions where
  glibc has not merged them into libc.
- **Regression suite on Unix**: the long-string conversion check no longer
  assumes Windows-only ANSI conversion; on Linux/macOS the documented
  UTF-8 passthrough is verified instead (this was the CI macOS failure).

### Documentation

- **Error diagnostics are engine-level, and that is now written where the
  functions live.** `error_code`, `error_code_extended` and `error_message`
  wrap `sqlite3_errcode` / `sqlite3_errmsg`, so they report what the
  **engine** last did, not what the library last did. A library guard
  (multi-statement text, plain-text transaction control, NULL arguments)
  returns `SQLITE_MISUSE` and writes its reason to `err_buf` **without
  reaching the engine**, so at that moment the return value and `err_buf`
  carry a real error while `error_code` reads `SQLITE_OK` and
  `error_message` reads `"not an error"` — a **non-empty string**, which is
  why `strlen(error_message) > 0` is not a failure test.

  The precedence rule: **the return value is authoritative** and alone
  decides success or failure; the two accessors add engine detail only
  after a failure the engine actually produced. Documented in
  `src/sqlite/core/sqlite_core_error.h` (Doxygen on the three accessors,
  comments only — no declaration changed), `src/sqlite/core/sqlite_core_command.h`
  (the same rule at the guard), `bindings/cpp/README.md`,
  `bindings/php/README.md` + `README.es.md`, and `docs/behavior.md` +
  `behavior.es.md`. Three bindings (C#, R, Node.js) had asserted
  `error_code != 0` right after a multi-statement rejection until each
  provoked a real engine error first.

- The project is referred to as **libsqlite** in all documentation
  (the repository name); the produced artifacts keep their historical
  names (`libsqlite3.dll`, `libsqlite3.so`, `libsqlite3.dylib`).

## [1.0.0] — 2026-11-21

First stable release. The library was audited end to end, the public API was
renamed and frozen, the build is cross-platform, and the .NET behavior
contract is enforced by tests.

### Added

- **Stable public API in English**: 31 exported symbols under the
  `sqlite_core_*` prefix (e.g. `sqlite_core_open`,
  `sqlite_core_execute_reader`, `sqlite_core_insert_json`) with types
  (`sqlite_core_param_t`, ...) and the `SQLITE_CORE_API` export macro.
  `sqlite.def` is the single source of truth for Windows exports.
- **`sqlite_core_execute_reader_to_json`**: result set as an RFC 8259 JSON
  array of objects (`[]` when empty).
- **`sqlite_core_insert_json`**: bulk insert of a JSON array of objects,
  parsed server-side by the embedded SQLite JSON1 engine — nested documents,
  escaped strings and numeric formats handled natively; values are bound as
  parameters (no SQL injection); the batch runs in a transaction the library
  owns only when none is active.
- **`sqlite_core_open_ex` / `sqlite_core_open_uri_readonly`**: full flag
  control and URI-mode read-only open without touching the global
  `sqlite3_config`.
- **`SQLITE_CORE_BUFFER_TOO_SMALL`** (`-2`) for `sqlite_core_get_blob`.
- **Test suites** (CTest): `regression` (audited bug fixes), `api`
  (.NET parity: named parameters, output parameters via `RETURNING`, reader
  callback abort, error paths, busy-timeout clamping, encoding round-trip)
  and `exports` (all 31 public symbols resolve at runtime).
- **GitHub Actions CI** (`.github/workflows/ci.yml`): shared-build matrix on
  Windows Win32/x64, Linux and macOS, plus a static-build job; every job
  runs `ctest`.
- **Documentation**: `docs/behavior.md` (behavioral contract with .NET) and
  `docs/behavior.es.md` (Spanish), bilingual `README.md` / `README.es.md`
  with quickstart and API reference, and `CHANGELOG.md`.
- **`LICENSE`**: MIT (© 2026 Christian Gutman).

### Changed

- **Cross-platform build**: one CMake project builds on Windows, Linux and
  macOS, shared or static (`BUILD_SHARED_LIBS`), with unified output layout
  `bin/<arch>-<os>/{shared,static}/<config>/`.
- **Self-contained sources**: the only pieces used from the former external
  dependencies (core-c-sdk / libstring) were absorbed into
  `src/sqlite/core/compat/` — export macro, encoding-detection family and
  case-insensitive comparators. No network access at build time.
- **Unified error contract**: return-value table documented in
  `docs/behavior.md` (`>= 0` success, `-1` generic error, `-2`
  buffer-too-small, negative SQLite codes for engine failures).
- **Unified encoding**: every `Execute*` entry point accepts ANSI or UTF-8
  SQL text and converts transparently on Windows.
- Version is parsed from `sqlite_core.h` (single source); the Windows
  resource file is generated from it so the DLL version can never drift.

### Fixed

- `sqlite_core_is_readonly` returned the inverted result.
- `sqlite_core_insert_json` dropped the last character of the document,
  concatenated values into the SQL (injection) and stole transactions owned
  by the caller.
- The JSON writer escaped incorrectly, mishandled UTF-8 and did not emit a
  valid array wrapper (rewritten).
- `sqlite_core_get_blob` was declared but not implemented.
- `_alloca` usage replaced with heap allocation (no stack overflow on large
  buffers).
- SQL text conversion to UTF-8 was inconsistent between entry points.
- URI opens required a global `sqlite3_config` side effect.
- Integer values were truncated below 64 bits.
- Diagnostics/error messages are now English and consistent.

### Removed

- FoxPro FLL remnants (`cmp_fll.bat`), the out-of-tree `shell.c` copy,
  `sqlite3ext.h` and the drifted in-tree doc header.

### Breaking

- The public API was renamed to English with **no aliases**: the previous
  `SqlLite_Core_*` names no longer exist. Rename your calls to the
  `sqlite_core_*` equivalents listed in `README.md`.

[Unreleased]: https://github.com/christian-gutman/libsqlite/compare/v1.0.0...HEAD
[1.0.0]: https://github.com/christian-gutman/libsqlite/releases/tag/v1.0.0
