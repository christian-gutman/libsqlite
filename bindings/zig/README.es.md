# Zig

[English](README.md)

`libsqlite.zig` declara la API congelada completa (35 símbolos) con
`extern struct` y `extern fn`; `example_full.zig` es el flujo canónico. Sin
dependencias más allá del toolchain de Zig.

```bash
zig build-exe example_full.zig -lc -L<dir> -lsqlite3
LD_LIBRARY_PATH=<dir> ./example_full
```

## API JSON

- `sqlite_core_update_json` — actualiza las filas seleccionadas por
  `key_column` desde un array JSON de objetos y devuelve el número de filas
  actualizadas, o un código de error negativo si la llamada falla.

El contenedor (`docker/bindings/zig.Dockerfile`) compila con Zig 0.13.0, que
no está en `debian:bookworm-slim` y se descarga de ziglang.org.

Notas aprendidas al construir este binding (todas aplicadas en los ficheros):

- **`extern union` y `extern struct` son expresiones, no declaraciones.**
  `pub extern union Value { ... }` falla con *"expected variable declaration
  or function, found 'union'"*; ambos se escriben
  `pub const Value = extern union { ... }`.
- **Una función de Zig no puede capturar nada.** El callback del reader
  necesita contadores, así que son `var` de nivel de módulo y los callbacks
  viven al lado — la misma disyuntiva de los bindings de D y Rust, y el
  ejemplo es deliberadamente de un solo hilo.
- **`take()` tiene que reservar memoria, no sacar un slice.** `std.mem.span()`
  construye una *vista* de puntero-más-longitud sobre el buffer de la
  librería, así que devolverla directamente entrega un slice sobre memoria
  que `sqlite_core_string_free` acaba de liberar. El string parece correcto al
  principio y es basura cuando se imprime: el check de reader-to-JSON fallaba
  exactamente así hasta que se agregó la copia.
- **Zig rechaza un literal sin tipo en una llamada variádica.** `%d` con un
  `42` pelado es *"integer and float literals passed to variadic function must
  be casted to a fixed-size number type"*, así que el ejemplo pasa
  `@as(c_int, 42)`. Zig es el único binding de acá que alcanza el `va_list` de
  C real, así que `sqlite_core_string_format` conserva todas las aridades que
  soporta la librería.
- **`dupeZ`, no `dupeZSentinel`.** Este último no existe en el
  `std.mem.Allocator` de 0.13.
- **Un `var` que nunca se muta es error de compilación, no un aviso.** Zig
  fuerza la constancia, así que `const bytes = try allocator.alloc(...)`
  aunque el contenido del slice se escriba por un puntero.
- **`outParam` pone sus campos a cero.** La librería no limpia lo que no
  escribe, así que un registro sin inicializar devuelve basura en cada campo
  que la llamada no tocó — la misma regla que en los bindings de Perl y
  Node.js.
- Verificado contra la build x64: **34 checks, 0 fallos**.

## Mapeo (CONTRACT.md §3)

El nombre de C, porque el `extern fn` de Zig lo conserva: `lib.sqlite_core_...`.
La contribución del lado Zig es `cstr` (la copia terminada en NUL),
`take`/`read` (las dos vidas de los strings), `errbuf`/`errtext` y los
constructores `intParam`/`textParam`/`outParam`, para que el ejemplo canónico
se lea como Zig plano y nunca toque un campo puntero.