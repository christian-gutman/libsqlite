# Zig

[Español](README.es.md)

`libsqlite.zig` declares the full frozen API (35 symbols) with `extern struct`
and `extern fn`; `example_full.zig` is the canonical flow. No dependencies
beyond the Zig toolchain.

```bash
zig build-exe example_full.zig -lc -L<dir> -lsqlite3
LD_LIBRARY_PATH=<dir> ./example_full
```

## JSON API

- `sqlite_core_update_json` — updates the rows selected by `key_column` from a
  JSON array of objects and returns the number of updated rows, or a negative
  error code on failure.

The container (`docker/bindings/zig.Dockerfile`) builds with Zig 0.13.0, which
is not in `debian:bookworm-slim` and is fetched from ziglang.org.

Notes learned while building this binding (all applied in the files):

- **`extern union` and `extern struct` are expressions, not declarations.**
  `pub extern union Value { ... }` fails with *"expected variable declaration
  or function, found 'union'"*; both are written as
  `pub const Value = extern union { ... }`.
- **A Zig function cannot capture anything.** The reader callback needs
  counters, so they are module-level `var`s and the callbacks sit beside
  them — the same trade-off the D and Rust bindings make, and the example is
  deliberately single-threaded.
- **`take()` must allocate, not slice.** `std.mem.span()` builds a
  pointer-plus-length *view* of the library's buffer, so returning it
  directly hands back a slice over memory `sqlite_core_string_free` has just
  released. The string looks right at first and is garbage by the time it is
  printed — the reader-to-JSON check failed exactly that way until the copy
  was added.
- **Zig refuses an untyped literal in a variadic call.** `%d` with a bare `42`
  is *"integer and float literals passed to variadic function must be casted
  to a fixed-size number type"*, so the example passes `@as(c_int, 42)`.
  Zig is the one binding here that reaches the real C `va_list`, so
  `sqlite_core_string_format` keeps every arity the library supports.
- **`dupeZ`, not `dupeZSentinel`.** The latter does not exist in 0.13's
  `std.mem.Allocator`.
- **`var` that is never mutated is a compile error, not a warning.** Zig
  enforces constness, so `const bytes = try allocator.alloc(...)` even though
  the slice's contents are written through a pointer.
- **`outParam` zeroes its fields.** The library does not clear what it does
  not write, so an uninitialised record reads back as garbage in every field
  the call left alone — the same rule as the Perl and Node.js bindings.
- Verified against the x64 build: **34 checks, 0 failures**.

## Mapping (CONTRACT.md §3)

The C name, because Zig's `extern fn` keeps it: `lib.sqlite_core_...`. The
Zig-side contribution is `cstr` (the NUL-terminated copy), `take`/`read` (the
two string lifetimes), `errbuf`/`errtext` and the `intParam`/`textParam`/
`outParam` builders, so the canonical example reads as plain Zig and never
touches a pointer field.