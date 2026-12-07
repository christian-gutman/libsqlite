# Tcl (critcl shim)

[Español](README.es.md)

`libsqlite.tcl` declares the full frozen API (35 symbols) through a `critcl`
C shim; `example_full.tcl` is the canonical flow. Two dependencies:
`critcl` and a C compiler (Debian: `critcl`, which pulls both).

```bash
sudo apt install critcl
tclsh8.6 example_full.tcl ../../bin/x64-Linux/shared/Release/libsqlite3.so
# (argv[1] overrides the default search, and $env(LIBSQLITE3) wins over both)
```

## JSON API

- `lsqlite_update_json(db, table, json, key_column, err_buf, err_buf_max)` —
  updates the rows selected by `key_column` from a JSON array of objects and
  returns the number of updated rows, or a negative error code on failure.

## Why a shim and not an FFI

**Tcl has no foreign-function interface.** The only Debian-packaged way to
reach a C library is `critcl` (C Runtime In Tcl), which compiles a C shim into
the interpreter on first use. That is the same shape as the R and PHP shims in
this repository, and `critcl` is not an FFI in the koffi/FFI::Platypus sense:
the C block in `libsqlite.tcl` declares the frozen API one to one, and the Tcl
procs are the caller's surface.

Notes learned while building this binding (all applied in the files):

- **A `string` resulttype is `TCL_DYNAMIC`, and that is a trap.** critcl takes
  ownership of the returned `char*` and releases it with **`Tcl_Free`** — not
  `free`, and not "leave it alone". Every `const char *` in this API points
  at memory the *library* owns, so handing it to a `string` resulttype makes
  Tcl free a block it never allocated and the process aborts with
  `alloc: invalid block`. The four procs that return library text
  (`version`, `sqlite_version`, `error_message`, `param_clean_prefix`) and the
  two that copy out of a buffer are therefore `ccommand`s that set the result
  explicitly and leave the ownership alone.
- **A `char*` argument is a Tcl string's bytes, not a C buffer.** The error
  buffer cannot be a Tcl string: critcl hands the object's contents to the
  library and the library writes into them, which corrupts Tcl's heap. Every
  out-buffer is allocated with `lsqlite_buf` (C memory) and passed as a
  `wideint` address.
- **Pointers cross the boundary as `wideint`,** a Tcl wide integer holding the
  address. critcl 3 has no `pointer` or `long-long` argtype, and inventing one
  through `critcl::argtype` would hide the conversion that actually has to
  happen. `char*` is kept for strings only, where Tcl's own conversion is right.
- **A `cproc` body is emitted as a plain C function with no interpreter in
  scope,** so it cannot set a Tcl result and cannot call another `cproc`
  (each one is a separate static function with a generated name). The
  parameter helpers share a plain C helper, `lsqlite_set_name`, and every
  proc that has to *return* bytes is a `ccommand` instead.
- **`-Wl,-rpath` needs a directory.** Without it the shim links but does not
  load: the linker records the library's *basename* in DT_NEEDED, so
  `libsqlite3.so` cannot be found. Handing `-rpath` a file name silently does
  nothing.
- **`expr {$cond ? ...}` inside a helper does not work.** `expr` substitutes
  the variable once and never re-parses the fragment it inserts, so a
  condition passed as `{$handle > 0}` arrives as a bare word. The example's
  `check` evaluates in the caller's scope with `uplevel 1 [list expr $cond]`.
- **Binary comparison goes through `binary encode hex`.** Tcl's `eq` /
  `string equal` compare by UTF-8 characters, and a binary payload is not
  guaranteed to survive that: the DB blob and the fixture file held the same
  1024 bytes and still compared unequal until they were encoded.
- **`offsetof` is not guaranteed to be in scope** — the shim includes
  `<stddef.h>` explicitly rather than trusting critcl's preamble.
- Verified against the x64 build: **36 checks, 0 failures**.

## Mapping (CONTRACT.md §3)

The C name, as everywhere in a shim binding: `lsqlite_<name>` is the proc, and
the C function is called by its own name. The Tcl-side contribution is
`lsqlite_params` (the named-parameter list), `lsqlite_param_out`,
`lsqlite_buf`/`lsqlite_buf_read`, `lsqlite_take` and `lsqlite_errbuf`.