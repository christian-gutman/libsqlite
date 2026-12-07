# Haskell (FFI de GHC)

[English](README.md)

`LibSqlite.hs` declara la API congelada completa (35 símbolos) con el FFI de
GHC; `ExampleFull.hs` es el flujo canónico. Sin dependencias más allá de GHC.

```bash
ghc --make -O2 -Wall -Werror -o examplefull ExampleFull.hs LibSqlite.hs \
    -L../../bin/x64-Linux/shared/Release -lsqlite3
LD_LIBRARY_PATH=../../bin/x64-Linux/shared/Release ./examplefull
```

## API JSON

- `sqliteCoreInsertJson` — inserta un array JSON de objetos en una tabla.
- `sqliteCoreUpdateJson` — actualiza las filas seleccionadas por
  `key_column` desde un array JSON de objetos; devuelve el número de filas
  actualizadas o un código de error negativo si la llamada falla.

Notas aprendidas al construir este binding (todas aplicadas en los ficheros):

- **`sqlite_core_execute_reader` tiene que ser `safe`, no `unsafe`.** Es la
  única función de la superficie congelada que *llama de vuelta* a Haskell, y
  un import `unsafe` que reingresa al runtime mata el proceso con
  `schedule: re-entered unsafely`. Lo mismo para el import `"wrapper"` que
  arma el callback. Todos los demás imports del módulo siguen `unsafe`,
  porque ninguno reingresa.
- **Una lista de imports explícita es el único lugar donde Haskell no va a
  encontrar un tipo que te olvidaste.** `FunPtr` vive en `Foreign.Ptr`, pero
  `import Foreign.Ptr (Ptr, nullPtr, castPtr)` lo excluye, y el mensaje de
  error apunta al módulo correcto con la razón equivocada.
- **`-Werror` acá sostiene el ejemplo.** Compila con `-Wall -Werror` en el
  contenedor, así que los tres avisos que aparecieron mientras se escribía
  (un import de `Foreign.C.String` sin usar, una `v` que tapaba otra, un par
  `err`/`errLen` que `get_blob` no recibe) están corregidos y no suprimidos.
- **`ghc --make` es obligatorio con `-o`.** Sin `--make`, GHC compila cada
  fichero por separado y reporta `<no location info>: output was redirected
  with -o, but no output will be generated because there is no Main module`.
- **`sqlite_core_param_t` es una instancia `Storable` escrita a mano.** El
  layout son 40 bytes con la unión en el offset 24, y `poke` escribe
  exactamente un miembro de la unión porque `Value` es un tipo suma, no un
  registro: `VInt` para un entero, `VBlob ptr len max_len` para un destino de
  TEXT. `peek` elige el miembro según `pType`, que es la misma regla que
  sigue el código en C — así que `execute_scalar` es una llamada común y no
  una reinterpretación de bytes.
- **`Param` queda inicializado a ceros al hacer `poke`**, que es lo que hace
  que sirva como parámetro de salida: después de la llamada sólo los miembros
  que escribió la librería llevan valor, y `pType` dice cuál.
- **`sqlite_core_string_format` es variádica y GHC no puede armar un
  `va_list` de C.** El import le da una signatura fija de tres argumentos
  (formato, un `CInt`, un `CString`): las combinaciones que necesita el
  ejemplo funcionan, y cualquier otra no es alcanzable desde Haskell.
  `takeCString` libera el resultado, igual que en `php`.
- **`ghc` necesita la librería en `-L` más `-l`, no una ruta posicional.** El
  directorio de `-L` es el que el contenedor acaba de compilar, así que el
  binario enlaza contra esa build y no contra lo que tenga instalado el host.
- Verificado contra la build x64: **34 checks, 0 fallos**.

## Mapeo (CONTRACT.md §3)

El nombre de C, en minúsculas donde la cabecera usaba mayúscula:
`sqlite_core_open_or_create` → `sqliteCoreOpenOrCreate`. La contribución del
lado Haskell es `Value` (la unión como tipo suma), `takeCString`/`peekMaybe`
(las dos vidas de los strings), `withErrBuf`, `withParams` y `cstr`.