# Lua (LuaJIT FFI)

[English](README.md)

`libsqlite.lua` declara la API congelada completa (35 símbolos) con el FFI de
LuaJIT; `example_full.lua` es el flujo canónico. Sin dependencias: el módulo
FFI viene con LuaJIT.

```bash
luajit example_full.lua ../../bin/x64-Linux/shared/Release/libsqlite3.so
# (o la ruta del .dll / .dylib; argv[1] pisa la búsqueda por defecto)
```

**Sólo LuaJIT.** `require("ffi")` no existe en PUC Lua. Un binding para PUC
Lua necesitaría un módulo de extensión (Lua::FFI o luaffi), que es la misma
disyuntiva de todos los lenguajes de script de acá: o el intérprete parsea
declaraciones C él mismo, o enlaza un shim.

Notas aprendidas al construir este binding (todas aplicadas en los ficheros):

- **El FFI parsea C.** `libsqlite.lua` no traduce la API: copia literalmente
  las declaraciones de `src/sqlite/core/*.h` a un único bloque `ffi.cdef`,
  incluida la unión de `sqlite_core_param_t`. LuaJIT es el primer binding de
  este repositorio que **no** necesita reinterpretar el struct de parámetros:
  `p.value.iVal` y `p.value.blob_or_text.ptr` son los mismos miembros que
  escribe el código en C, así que `execute_scalar` no tiene caso especial ni
  baile de parámetros de salida.
- **`ffi.cast` a un callback usa el tipo puntero, no ese tipo más `*`.**
  `ffi.cast("sqlite_core_row_callback_fn *", fn)` es un puntero *a* puntero, y
  LuaJIT lo rechaza con `cannot convert 'function' to 'int (**)()'`. El
  destino es `ffi.cast("sqlite_core_row_callback_fn", fn)`.
- **El cast del callback es dueño de la función Lua.** LuaJIT arma un thunk en
  C real y mantiene la closure viva mientras el cdata exista, así que el
  ejemplo guarda el resultado en una local. No puede ser un temporal dentro de
  la expresión de la llamada.
- **Un retorno distinto de cero aborta el reader** (CONTRACT.md §7), y el
  ejemplo lo afirma: el callback se llama una vez más —por la fila donde
  retorna distinto de cero— y nunca otra vez.
- **Los buffers de resultado los reserva quien llama.** `err_buf` es
  `ffi.new("char[?]", 256)`; el destino de `get_blob` se dimensiona desde el
  fixture.
- **Parámetros de salida `char **`** (`execute_reader_to_json`): son
  `ffi.new("char *[1]")`, y el puntero devuelto es un string de heap que posee
  el alojador de SQLite: `libsqlite.take()` lo lee y llama
  `sqlite_core_string_free`, igual que los demás bindings.
- **Vida de los strings de heap.** `ffi.new("char[?]", n, s)` reserva memoria
  gestionada por LuaJIT que vive hasta que el cdata se coleccione. Los
  parámetros que llevan texto guardan su buffer en la tabla del spec
  devuelta, así que sobrevive a la llamada.
- **`int64_t` es un `long long` acá.** `sqlite3_int64` se declara
  `long long`, que son 64 bits en todas las plataformas que el proyecto
  compila, y los literales enteros no necesitan sufijo `LL` en LuaJIT (un
  number de Lua con valor entero exacto convierte a `long long` sin pérdida).
  Un valor más allá de 2^53 no sobreviviría el viaje, así que el binding
  documenta ese límite de precisión del host.
- **`sqlite_core_string_format` es variádica** y LuaJIT la declara como tal. El
  ejemplo la llama con un argumento de formato; los argumentos extra se pasan
  como argumentos adicionales de la llamada, que es lo que recibe el
  `va_list` de C.
- **`execute_scalar` con TEXT necesita un byte de holgura**, como en todos los
  demás: la librería copia sólo cuando `max_len > len` y aun así termina con
  NUL, así que un buffer del tamaño exacto del valor se queda corto por un
  byte. El ejemplo afirma los dos resultados.
- Verificado contra la build x64: **34 checks, 0 fallos**.

## Mapeo (CONTRACT.md §3)

- `lib.sqlite_core_update_json(db, table, json, key_column, err_buf, err_buf_max)`
  actualiza las filas seleccionadas por `key_column` desde un array JSON de
  objetos y devuelve cuántas filas actualizó, o un código de error negativo.

Lua conserva los nombres de la API: no hay convención de capitalización a la
que traducir un símbolo `snake_case` de C, así que cada función se llama
`lib.sqlite_core_<nombre>`. La contribución del binding es el constructor de
parámetros (`libsqlite.params{...}`), los helpers de string (`take` / `read`)
y el cast del callback, para que el ejemplo canónico se lea como Lua plano y
nunca toque el layout de un cdata.