# Perl (FFI::Platypus)

[Español](README.es.md)

`LibSqlite.pm` declares the full frozen API (35 symbols) with
`FFI::Platypus`; `example_full.pl` is the canonical flow. One dependency:
`FFI::Platypus` (Debian: `libffi-platypus-perl`).

```bash
sudo apt install libffi-platypus-perl
perl example_full.pl ../../bin/x64-Linux/shared/Release/libsqlite3.so
# (argv[1] overrides the default search, and $ENV{LIBSQLITE3} wins over both)
```

## JSON API

- `LibSqlite::sqlite_core_update_json($db, $table, $json, $key_column, $err_buf, $err_buf_max)`
  — updates the rows selected by `key_column` from a JSON array of objects and
  returns the number of updated rows, or a negative error code on failure.

## The one thing to know about this binding

**Perl has no type that describes `sqlite_core_param_t`.** The two modules
that come closest are both short of what the struct needs, and the reasons
are different:

- **`FFI::Platypus::Record` has no union support at all.** Its own
  documentation is explicit: *"Unions ... are missing, and unlikely to be
  added."* It can declare `name`, `no_insensitive`, `type` and `Direction`
  and can go no further.
- **`FFI::C` — the module `FFI::Platypus::Record` recommends instead — has
  unions, but no string members in this version.** The struct's first member
  is a `const char *`, and `FFI::C->struct(name => 'string', ...)` fails with
  *"undefined or unsupported type: string"*. There is no way around it either:
  declaring the member `opaque` leaves the binding to produce the pointer
  itself, and `FFI::C`'s `struct()` installs a `new` method into the caller's
  package, which makes a plain script-level declaration emit
  `main::new already defined`.

So the parameter is **packed with Perl's own `pack` and read back with
`unpack`**, exactly like the Node.js binding pokes its out-struct with
`koffi.offsetof`. The offsets are named constants, and `check_layout()`
asserts at load time that the template really produces 40 bytes and that
`int64_t` and a pointer are 8 bytes each — the run-time equivalent of the
`static_assert`s in `bindings/cpp/libsqlite.hpp`.

## Other notes learned while building this binding (all applied)

- **Platypus does not turn a Perl scalar into an `opaque` pointer for you.**
  Hand it the scalar, and it passes the scalar's *contents*: the error
  message is `Argument "\0\0\0\0..." isn't numeric in subroutine entry`.
  Every `opaque` argument goes through `FFI::Platypus::Buffer`'s
  `scalar_to_pointer`, and the scalar is returned alongside the pointer so
  the caller can keep it alive *and* read the message back out of it.
- **Split the `const char *` returns from the `char *` returns, or you get a
  segmentation fault.** A `const char *` (version, error message,
  `param_clean_prefix`) is declared `=> 'string'`, so Platypus converts it
  and the result is already a Perl string; passing that string to `read()`,
  which expects an `opaque`, treats `"1.0.0"` as an address. A `char *`
  (`string_concat`, `string_format`, `utf8_to_ansi`, `ansi_to_utf8`) is
  declared `=> 'opaque'` and goes through `take()`, which copies and frees.
- **`calloc`, not `malloc`, for out-parameters.** The library does not clear
  what it does not write, so an uninitialised record reads back as garbage in
  every field the call left alone — `len` reported 48 on an `INT` result
  until the record was zeroed.
- **`use strict 'refs'` refuses `LibSqlite::$FUNCS`.** A symbol table entry
  qualified from outside the package is a symbolic reference, so the module
  exposes `LibSqlite::f()` and `LibSqlite::lib()` accessors instead.
- **The callback is `$ffi->closure(\&sub)`**, and it has to stay referenced
  for the duration of the call, like the JS `koffi.register` result.
- **`sqlite_core_string_format` is variadic**, and Platypus declares it with
  the arity the binding needs — the same recorded limitation as the Haskell
  binding.
- Verified against the x64 build: **34 checks, 0 failures**.

## Mapping (CONTRACT.md §3)

The C name, as everywhere else in Perl's case: `lib.sqlite_core_...` is
simply the function name, so `$LibSqlite::f->{execute_non_query}->(...)`. The
Perl-side contribution is `pack_params`/`unpack_param`, `out_param`,
`out_int`/`read_int`, `sink`, `take`/`read` and `errbuf`.