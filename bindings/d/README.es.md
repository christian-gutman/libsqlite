# D

[English](README.md)

`libsqlite.d` declara la API congelada completa (35 símbolos) con `extern(C)`;
`example_full.d` es el flujo canónico. Sin dependencias más allá de LDC.

```bash
ldc2 -release -of=example_full example_full.d libsqlite.d \
     ../../bin/x64-Linux/shared/Release/libsqlite3.so
LD_LIBRARY_PATH=../../bin/x64-Linux/shared/Release ./example_full
```

El `.so` se pasa **posicionalmente** y no con `-lsqlite3 -L…`: es la única
forma de que el binario enlace contra exactamente la librería que se acaba de
compilar, en vez del primer `libsqlite3.so` que el linker encuentre en un
sistema que además tiene un Python o un Ruby con su propio SQLite.

Notas aprendidas al construir este binding (todas aplicadas en los ficheros):

- **`alias X = 0;` no compila.** El `alias` de D espera un *tipo*, así que una
  constante manifiesta se escribe `enum Type_NULL = 0;`. El error es
  `basic type expected, not '0'`, que parece un fallo de parseo y no lo es: es
  la declaración de alias cerrándose antes.
- **`cstr()` devuelve `char *`, no `immutable(char) *`.**
  `Param.value.blob_or_text.ptr` es un `char *` en la cabecera C, y un
  `char *` convierte implícitamente al `const(char) *` que quieren todos los
  demás parámetros — mientras que la conversión inversa no existe. El buffer
  se reserva nuevo y la librería sólo lo lee.
- **El `toStringz` de D devuelve un puntero de GC que nadie referencia.**
  Reserva con `new` y devuelve `.ptr`, así que la slice puede coleccionarse
  mientras la librería todavía la lee. `libsqlite.cstr()` reserva la slice
  él mismo y quien llama la guarda — la misma regla que los buffers
  `char[?]` de LuaJIT.
- **En D no existen las closures `extern(C)`.**
  `sqlite_core_execute_reader` necesita un puntero a función C pelado, así que
  el estado del callback está a nivel de módulo y el ejemplo es
  deliberadamente de un solo hilo. El §7 del contrato se satisface con una
  función `extern(C)` dedicada que devuelve `1`, y el ejemplo afirma que la
  librería la llama exactamente una vez más —por la fila donde el retorno es
  distinto de cero— y nunca otra vez.
- **`Param` se inicializa a ceros por defecto.** Eso es lo que hace que
  `Param scalar;` sirva como parámetro de salida: sólo los miembros que
  escribe la librería llevan valor después, y `type` es el que dice cuál.
- **`sqlite3_int64` es `long`.** El `long` de D es de 64 bits en todas las
  plataformas que el proyecto compila, e idéntico al `long long` de C que usa
  la cabecera en LP64.
- **El acceso a la unión es el de C.** Como D mapea la unión de C
  directamente, `p.value.iVal` y `p.value.blob_or_text.ptr` son los mismos
  miembros que escribe el código en C, así que `execute_scalar` no tiene caso
  especial: el buffer de TEXT es un `char[256]` de pila cuyo `.ptr` y
  `.length` se guardan en el parámetro de salida, y el valor vuelve con `len`
  bytes y sin NUL. La librería necesita `max_len > len`, así que un buffer del
  tamaño exacto del valor se queda corto por un byte y el valor queda sin
  escribir: el ejemplo afirma los dos resultados.
- Verificado contra la build x64: **35 checks, 0 fallos**.

## Mapeo (CONTRACT.md §3)

- `sqlite_core_update_json(db, table, json, key_column, err_buf, err_buf_max)`
  actualiza las filas seleccionadas por `key_column` desde un array JSON de
  objetos y devuelve cuántas filas actualizó, o un código de error negativo.

D conserva los nombres de C: `sqlite_core_open_or_create` y el resto se
declaran tal cual dentro de un único bloque `extern (C)`, así que no hay nada
que mapear y el ejemplo canónico se lee como el de C. La contribución del lado
D es `cstr()` (la copia terminada en NUL), `take()`/`cstrOf()` (las dos vidas
de los strings) y `errbuf()`.