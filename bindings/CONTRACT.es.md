# Contrato de interfaz de los bindings

[English](CONTRACT.md) · **Español**

> Traducción de [`CONTRACT.md`](CONTRACT.md). La documentación canónica está
> en inglés (ver `CONTRIBUTING.md`); este fichero conserva la versión en
> español.

Todos los bindings de esta carpeta envuelven la **API congelada de 35
símbolos** (`src/sqlite/core/sqlite.def`). Este documento es el contrato de
interfaz que todos deben cumplir, para que un ejemplo canónico produzca el
mismo comportamiento en cualquier lenguaje y los resultados se puedan
comparar línea a línea.

Cubre: nombres, parámetros, tipos de datos, códigos de retorno, la regla del
alocador y las aserciones exigidas en cada paso.

## 1. Contrato del código de salida

Todo `example_full.*` **sale con el número de checks fallidos** (`0` si todo
pasa). Es lo que hace que un ejemplo sirva de smoke test: un `CMD` de
contenedor que reporta el código de salida falla cuando el ejemplo falla.

> Dos bugs contra los que existe este contrato: `die()` en PHP sale con
> estado 0, y `System.exit` de Java ante una excepción no capturada es
> distinto de cero pero silencioso. Imprimí siempre
> `N checks, N failures` y salí con el contador de fallos.

## 2. El flujo canónico (20 pasos)

Cada paso nombra el símbolo congelado que debe llamar y qué afirma.

| # | Símbolo congelado | Afirma |
|---|-------------------|--------|
| 1 | `sqlite_core_open_or_create` | El handle no es `NULL` y `out_rc == SQLITE_OK` |
| 2 | `sqlite_core_execute_command` | `CREATE TABLE person(id INTEGER PRIMARY KEY, name TEXT, data BLOB)` devuelve `SQLITE_OK` |
| 3 | `sqlite_core_execute_non_query` | `INSERT INTO person(id, name) VALUES (:id, :name)` con id `42`, nombre `"Ada"` → **1** fila |
| 4 | `sqlite_core_execute_reader` | `SELECT id, name FROM person ORDER BY id` → el callback visita **1** fila; un retorno distinto de cero aborta |
| 5 | `sqlite_core_execute_scalar` | `SELECT COUNT(*) FROM person` → **1** |
| 6 | `sqlite_core_execute_reader_to_json` | `SELECT id, name FROM person ORDER BY id` → 1 fila, el documento empieza con `[` y contiene `{"id": 42, "name": "Ada"}` |
| 7 | `sqlite_core_insert_json` | `[{"id":2,"name":"Line1"},{"id":3,"name":"Line2"}]` en `person` → **2** filas |
| 8 | `sqlite_core_update_json` | `[{"id":2,"name":"Updated"},{"id":3,"name":"Updated"}]` en `person`, con clave `id` → **2** filas actualizadas; `SELECT COUNT(*) FROM person WHERE name = 'Updated'` → **2** |
| 9 | `sqlite_core_insert_blob` → `sqlite_core_get_blob` → `sqlite_core_last_insert_rowid` | Fichero de 1024 bytes con `0x00` dentro; `insert_blob` devuelve el número de bytes; `get_blob` coincide byte a byte; `last_insert_rowid > 0` |
| 10 | `sqlite_core_commit_transaction` → `sqlite_core_begin_transaction` → `sqlite_core_rollback_transaction` | commit sin transacción falla; begin funciona; insert dentro de la transacción; rollback funciona; el contador vuelve a 3 |
| 11 | `sqlite_core_update_blob` | Un fichero del doble de tamaño → `SQLITE_CORE_BLOB_TOO_SMALL` (-3) |
| 12 | `sqlite_core_open_readonly` | Abrir un fichero inexistente falla con `SQLITE_CANTOPEN` |
| 13 | `sqlite_core_execute_non_query` | `SELECT 1; SELECT 2` → `SQLITE_MISUSE` |
| 14 | `sqlite_core_close` | Devuelve **1** |

Los pasos 9 a 14 son la mitad difícil: es donde todos los bindings han
encontrado bugs de verdad.

### `sqlite_core_update_json` en detalle

El espejo en UPDATE de `sqlite_core_insert_json`. La firma añade un
argumento, la **columna clave**:

```c
int sqlite_core_update_json(sqlite3 *db, const char *table_name,
                            const char *json_str, const char *key_column,
                            char *err_buf, int err_buf_max);
```

- `json_str` es un array JSON de objetos, parseado por el motor JSON1
  embebido.
- `key_column` nombra la columna que selecciona la fila. Es la condición del
  `WHERE` y **nunca** se escribe: no es un destino del `SET`.
- Las columnas actualizadas son las claves del **primer** objeto del array.
- Un miembro del primer objeto que falte en otro objeto se escribe como
  SQL `NULL`, la misma regla que aplica `insert_json` al insertar.
- Una columna de la tabla que el primer objeto no menciona no se toca.
- Devuelve el número de filas actualizadas (`>= 0`; `0` si no coincidió
  ninguna). **Todo fallo es negativo** (`-SQLITE_MISUSE` ante entrada
  inválida), nunca un código positivo.
- Un objeto sin valor para `key_column` no puede seleccionar fila: se
  rechaza el lote entero (`-SQLITE_MISUSE`) en vez de no actualizar nada en
  silencio.
- Las transacciones se comportan igual que en `insert_json`: un
  `BEGIN IMMEDIATE` … `COMMIT` si no hay ninguna activa; si la hay, se une a
  la del llamante.

## 3. Convención de nombres

La API C es `snake_case` bajo el prefijo `sqlite_core_`. Cada binding lo
mapea a su propio idioma, pero el mapeo debe ser **uno a uno y documentado en
el README del binding**. Ningún símbolo puede omitirse en silencio: si un
lenguaje no alcanza alguno, se dice en el README (con el motivo) en vez de
descartarlo.

| Símbolo C | Python | C# | Java | Go | Rust | Node.js | Ruby | Swift | PHP (FFI) | PHP (Zend) | Lua (LuaJIT) | D | Haskell | Perl | Zig | Tcl |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `sqlite_core_open_or_create` | `open_or_create` | `OpenOrCreate` | `openOrCreate` | `OpenOrCreate` | `open_or_create` | `openOrCreate` | `open_or_create` | `openOrCreate` | `open_or_create` | `LibSqlite\Connection::openOrCreate` | `lib.sqlite_core_open_or_create` | `sqlite_core_open_or_create` | `sqliteCoreOpenOrCreate` | `sqlite_core_open_or_create` | `sqlite_core_open_or_create` | `lsqlite_open_or_create` |
| `sqlite_core_execute_command` | `execute_command` | `ExecuteCommand` | `executeCommand` | `ExecuteCommand` | `execute_command` | `executeCommand` | `execute_command` | `executeCommand` | `execute_command` | `Connection::command()` | `lib.sqlite_core_execute_command` | `sqlite_core_execute_command` | `sqliteCoreExecuteCommand` | `sqlite_core_execute_command` | `sqlite_core_execute_command` | `lsqlite_execute_command` |
| `sqlite_core_execute_non_query` | `execute_non_query` | `ExecuteNonQuery` | `executeNonQuery` | `ExecuteNonQuery` | `execute_non_query` | `executeNonQuery` | `execute_non_query` | `executeNonQuery` | `execute_non_query` | `Connection::nonQuery()` | `lib.sqlite_core_execute_non_query` | `sqlite_core_execute_non_query` | `sqliteCoreExecuteNonQuery` | `sqlite_core_execute_non_query` | `sqlite_core_execute_non_query` | `lsqlite_execute_non_query` |
| `sqlite_core_execute_scalar` | `execute_scalar` | `ExecuteScalar` | `executeScalar` | `ExecuteScalar` | `execute_scalar` | `executeScalar` | `execute_scalar` | `executeScalar` | `execute_scalar` | `Connection::scalar()` | `lib.sqlite_core_execute_scalar` | `sqlite_core_execute_scalar` | `sqliteCoreExecuteScalar` | `sqlite_core_execute_scalar` | `sqlite_core_execute_scalar` | `lsqlite_execute_scalar` |
| `sqlite_core_execute_reader` | `execute_reader` | `ExecuteReader` | `executeReader` | `ExecuteReader` | `execute_reader` | `executeReader` | `execute_reader` | `executeReader` | `execute_reader` (vía shim) | `Connection::reader()` | `lib.sqlite_core_execute_reader` | `sqlite_core_execute_reader` | `sqliteCoreExecuteReader` | `sqlite_core_execute_reader` | `sqlite_core_execute_reader` | `lsqlite_execute_reader` |
| `sqlite_core_execute_reader_to_json` | `execute_reader_to_json` | `ReaderToJson` | `readerToJson` | `ReaderToJson` | `execute_reader_to_json` | `readerToJson` | `execute_reader_to_json` | `readerToJson` | `execute_reader_to_json` | `Connection::readerToJson()` | `lib.sqlite_core_execute_reader_to_json` | `sqlite_core_execute_reader_to_json` | `sqliteCoreExecuteReaderToJson` | `sqlite_core_execute_reader_to_json` | `sqlite_core_execute_reader_to_json` | `lsqlite_execute_reader_to_json` |
| `sqlite_core_insert_json` | `insert_json` | `InsertJson` | `insertJson` | `InsertJson` | `insert_json` | `insertJson` | `insert_json` | `insertJson` | `insert_json` | `Connection::insertJson()` | `lib.sqlite_core_insert_json` | `sqlite_core_insert_json` | `sqliteCoreInsertJson` | `sqlite_core_insert_json` | `sqlite_core_insert_json` | `lsqlite_insert_json` |
| `sqlite_core_update_json` | `update_json` | `UpdateJson` | `updateJson` | `UpdateJson` | `update_json` | `updateJson` | `update_json` | `updateJson` | `update_json` | `Connection::updateJson()` | `lib.sqlite_core_update_json` | `sqlite_core_update_json` | `sqliteCoreUpdateJson` | `sqlite_core_update_json` | `sqlite_core_update_json` | `lsqlite_update_json` |
| `sqlite_core_get_blob` | `get_blob` | `GetBlob` | `getBlob` | `GetBlob` | `get_blob` | `getBlob` | `get_blob` | `getBlob` | `get_blob` | `Connection::getBlob()` | `lib.sqlite_core_get_blob` | `sqlite_core_get_blob` | `sqliteCoreGetBlob` | `sqlite_core_get_blob` | `sqlite_core_get_blob` | `lsqlite_get_blob` |
| `sqlite_core_insert_blob` | `insert_blob` | `InsertBlob` | `insertBlob` | `InsertBlob` | `insert_blob` | `insertBlob` | `insert_blob` | `insertBlob` | `insert_blob` | `Connection::insertBlob()` | `lib.sqlite_core_insert_blob` | `sqlite_core_insert_blob` | `sqliteCoreInsertBlob` | `sqlite_core_insert_blob` | `sqlite_core_insert_blob` | `lsqlite_insert_blob` |
| `sqlite_core_update_blob` | `update_blob` | `UpdateBlob` | `updateBlob` | `UpdateBlob` | `update_blob` | `updateBlob` | `update_blob` | `updateBlob` | `update_blob` | `Connection::updateBlob()` | `lib.sqlite_core_update_blob` | `sqlite_core_update_blob` | `sqliteCoreUpdateBlob` | `sqlite_core_update_blob` | `sqlite_core_update_blob` | `lsqlite_update_blob` |
| `sqlite_core_begin_transaction` | `begin_transaction` | `BeginTransaction` | `beginTransaction` | `BeginTransaction` | `begin_transaction` | `beginTransaction` | `begin_transaction` | `beginTransaction` | `begin_transaction` | `Connection::begin()` | `lib.sqlite_core_begin_transaction` | `sqlite_core_begin_transaction` | `sqliteCoreBeginTransaction` | `sqlite_core_begin_transaction` | `sqlite_core_begin_transaction` | `lsqlite_begin_transaction` |
| `sqlite_core_commit_transaction` | `commit_transaction` | `CommitTransaction` | `commitTransaction` | `CommitTransaction` | `commit_transaction` | `commitTransaction` | `commit_transaction` | `commitTransaction` | `commit_transaction` | `Connection::commit()` | `lib.sqlite_core_commit_transaction` | `sqlite_core_commit_transaction` | `sqliteCoreCommitTransaction` | `sqlite_core_commit_transaction` | `sqlite_core_commit_transaction` | `lsqlite_commit_transaction` |
| `sqlite_core_rollback_transaction` | `rollback_transaction` | `RollbackTransaction` | `rollbackTransaction` | `RollbackTransaction` | `rollback_transaction` | `rollbackTransaction` | `rollback_transaction` | `rollbackTransaction` | `rollback_transaction` | `Connection::rollback()` | `lib.sqlite_core_rollback_transaction` | `sqlite_core_rollback_transaction` | `sqliteCoreRollbackTransaction` | `sqlite_core_rollback_transaction` | `sqlite_core_rollback_transaction` | `lsqlite_rollback_transaction` |
| `sqlite_core_last_insert_rowid` | `last_insert_rowid` | `LastInsertRowId` | `lastInsertRowid` | `LastInsertRowId` | `last_insert_rowid` | `lastInsertRowid` | `last_insert_rowid` | `lastInsertRowid` | `last_insert_rowid` | `Connection::lastInsertRowid()` | `lib.sqlite_core_last_insert_rowid` | `sqlite_core_last_insert_rowid` | `sqliteCoreLastInsertRowid` | `sqlite_core_last_insert_rowid` | `sqlite_core_last_insert_rowid` | `lsqlite_last_insert_rowid` |
| `sqlite_core_set_busy_timeout` | `set_busy_timeout` | `SetBusyTimeout` | `setBusyTimeout` | `SetBusyTimeout` | `set_busy_timeout` | `setBusyTimeout` | `set_busy_timeout` | `setBusyTimeout` | `set_busy_timeout` | `Connection::setBusyTimeout()` | `lib.sqlite_core_set_busy_timeout` | `sqlite_core_set_busy_timeout` | `sqliteCoreSetBusyTimeout` | `sqlite_core_set_busy_timeout` | `sqlite_core_set_busy_timeout` | `lsqlite_set_busy_timeout` |
| `sqlite_core_error_code` | `error_code` | `ErrorCode` | `errorCode` | `ErrorCode` | `error_code` | `errorCode` | `error_code` | `errorCode` | `error_code` | `Connection::errorCode()` | `lib.sqlite_core_error_code` | `sqlite_core_error_code` | `sqliteCoreErrorCode` | `sqlite_core_error_code` | `sqlite_core_error_code` | `lsqlite_error_code` |

Convención por familia de lenguajes: `snake_case` para las familias
derivadas de C y de scripting (Python, Julia, Nim, Ruby, R, PHP, Fortran,
C++), `PascalCase` para .NET/Go/Java/Swift, `camelCase` para Node.js.

## 4. Contrato de parámetros

El enlace es **siempre por nombre**, nunca por ordinal. Un parámetro ausente
del SQL simplemente no se enlaza.

Un parámetro es un registro con tres campos:

| Campo | Tipo | Significado |
|-------|------|-------------|
| `name` | string | El nombre del parámetro, **con o sin** el sigilo `:` / `@` / `?` — ambos deben funcionar, porque `sqlite_core_param_clean_prefix` lo quita |
| `type` | int | Uno de los cinco valores `SQLITE_CORE_TYPE_*` de abajo |
| `value` | mixto | El valor, coercionado a `type`; para TEXT es un string UTF-8 |
| `Direction` | int | `INPUT` (1), `OUTPUT` (2), `INPUTOUTPUT` (3). Por defecto `INPUT` |

Los cinco valores de tipo, que todo binding debe exponer como constantes con
nombre:

| Constante | Valor | Tipo C |
|----------|-------|--------|
| `SQLITE_CORE_TYPE_NULL` | 0 | — |
| `SQLITE_CORE_TYPE_INT` | 2 | `sqlite3_int64` (64 bits de punta a punta) |
| `SQLITE_CORE_TYPE_DOUBLE` | 4 | `double` |
| `SQLITE_CORE_TYPE_TEXT` | 6 | `char *` (UTF-8, `len == -1` significa terminado en NUL) |
| `SQLITE_CORE_TYPE_BLOB` | 8 | `void *` + `len` |

`sqlite_core_param_t` es `{ const char *name; int no_insensitive;
sqlite_core_param_type_t type; sqlite_core_param_direction_t Direction;
union { double dVal; sqlite3_int64 iVal; struct { char *ptr; int len; int
max_len; } blob_or_text; } value; }` — 40 bytes en LP64, 28 en ILP32. La
alineación de la unión importa: un binding que se equivoque falla solo en
una plataforma.

**Resultados TEXT de `execute_scalar`**: quien llama debe reservar antes
`value.blob_or_text.ptr` + `max_len`; los valores mayores se truncan de forma
silenciosa. Sin buffer solo se reporta el tipo.

## 5. Contrato de códigos de retorno

De `docs/behavior.md`, sin cambios:

| Retorno | Significado |
|--------|-------------|
| `>= 0` | Éxito: filas afectadas/devueltas en funciones con valor, `1` en las de bandera |
| `0` | Booleano falso (`is_readonly` sobre una base escribible) |
| `-1` | Error genérico; detalles en `err_buf` |
| `-2` | `SQLITE_CORE_BUFFER_TOO_SMALL` (`get_blob`) |
| `-3` | `SQLITE_CORE_BLOB_TOO_SMALL` (`update_blob`, upsert de `insert_blob`) |
| Código SQLite negativo | Fallo del motor (refleja `SqlException.Number` negado) |
| Código SQLite positivo | Las `execute_*` conservan los códigos nativos (`SQLITE_MISUSE`, `SQLITE_CANTOPEN`) |

Toda función que acepte `err_buf` **lo limpia al entrar** y lo rellena con el
mensaje de SQLite en caso de fallo.

## 6. La regla del alocador

Cualquier `char *` que devuelva la librería desde una función que retorna
memoria del heap (`sqlite_core_string_format`,
`sqlite_core_string_concat`, `sqlite_core_string_utf8_to_ansi`,
`sqlite_core_string_ansi_to_utf8`, `sqlite_core_execute_reader_to_json`) se
reserva con el **alocador de SQLite** y debe liberarse con
`sqlite_core_string_free` — nunca el alocador del huésped, nunca un GC.

Los datos estáticos (`sqlite_core_version`, `sqlite_core_sqlite_version`,
`sqlite_core_error_message`, `sqlite_core_param_clean_prefix`) son de la
librería y **no** deben liberarse.

## 7. Contrato del callback

`sqlite_core_row_callback_fn(stmt, columns, hasrows, ctx)`: una llamada por
fila, y **exactamente una con `hasrows == 0` cuando el conjunto está vacío**.
Devolver distinto de cero aborta la iteración.

Los lenguajes que no pueden formar un puntero a función C desde sus propios
callables (PHP FFI, las variantes JNA de Java/C#/Go/C++) deben documentar el
hueco y ejercitar el reader mediante
`sqlite_core_execute_reader_to_json`, o mediante un pequeño trampolín
compilado — como hacen `bindings/r/src/libsqlite_shim.c`, `bindings/swift` y
`bindings/php/src/php_shim.c`.

## 8. Cumplimiento actual (medido, no supuesto)

Comprobado escaneando cada `example_full.*` por los nombres que llama.

> **Leé esto antes de confiar en un número.** Esta tabla es una
> **heurística**, y tres borradores seguidos se equivocaron de la misma
> forma: el escáner solo conocía una ortografía por símbolo. `db.command()`
> es `execute_command`; `db.read_rows()` es `execute_reader`; `scalar_int` /
> `scalarInt` / `reader_count` son `execute_scalar` / `execute_reader` con
> otro nombre. Cada una de esas infravaloró un binding que de hecho estaba
> completo. **Cada binding debe confirmar su propia fila antes de creer el
> número**: el escaneo encuentra candidatos, no pruebas.

| Binding | Cobertura observada | Huecos conocidos |
|---------|---------------------|------------------|
| C++ | 18/18 | - |
| C# | 18/18 | - |
| Fortran | 18/18 | - |
| Go | 18/18 | - |
| Java | 18/18 | - |
| Julia | 18/18 | - |
| Kotlin | 18/18 | - |
| Lua (LuaJIT) | 18/18 | - |
| D | 18/18 | - |
| Haskell | 18/18 | - |
| Perl | 18/18 | - |
| Zig | 18/18 | - |
| Tcl | 18/18 | - |
| Nim | 18/18 | - |
| PHP (FFI) | 18/18 | - (el reader llega a la API C por `php/src/php_shim.c`, que cierra el mecanismo de callback que FFI no tiene) |
| PHP (Zend) | 18/18 | - (`bindings/phpext`, 42 checks en su contenedor). El reader recibe un callable de PHP real y `json_writer_callback` es su propia dirección: los dos símbolos que FFI solo alcanza por shim. `string_format` se reenvía con un tope de tres argumentos, documentado en su README. |
| Python | 18/18 | - |
| R | 18/18 | - (se añadieron los tres wrappers a la superficie R; ver `bindings/r/README.md`) |
| Ruby | 18/18 | - |
| Rust | 18/18 | - |
| Swift | 18/18 | - |
| Node.js | 18/18 | - |
| FoxPro | 15/18 | `error_code`, `error_message`, `update_json` |
| Clipper | 0/18 | `libsqlite.prg` declara la superficie congelada (35/35 según `verify_symbols.py`), pero `example_full.prg` es un **stub**: contiene solo los helpers (`Check`, `FnLoad`, `Fixture`, `RowCount`) y **no llama a ningún símbolo**, así que el flujo canónico no está implementado. La afirmación del README de que `example_full.prg` "implementa el flujo canónico" es falsa. |

**Veintidós bindings llegan a 18/18**, cada uno verificado ejecutando su ejemplo
canónico contra la librería construida - en un contenedor Linux para los
modernos (ver `docker/readme.md`) y solo por declaración para los legacy.

**Las obligaciones que crea esta tabla:** cada fila con huecos, o
(a) amplía su ejemplo para cerrarlos, o (b) documenta en su README por qué el
lenguaje no alcanza ese símbolo. Un hueco silencioso no es aceptable, porque
la siguiente persona asume que el símbolo se probó.

**Lote cerrado:** el hueco más común era `set_busy_timeout`, `error_code` y
`error_message`. C#, PHP, R, Rust y Node.js ahora afirman los tres (Node.js
leyéndolos tras el fallo deliberado de multi-sentencia que ya provoca), y C++ y
Swift ganaron `error_code`/`error_code_extended`. R también necesitaba esos
tres wrappers en su superficie R: el shim los tenía (`sqlite_r_connection` op
2/3/4/5) pero nada los exponía.

El segundo lote fue **PHP como extensión Zend** (`bindings/phpext`). Empezó en
0/17 con el contenedor fallando en `make` porque los métodos de `Connection`
estaban sin escribir, y ahora corre el ejemplo canónico con 40 checks y 0
fallos. Cierra lo que PHP FFI no puede: el callback de
`sqlite_core_execute_reader` y la dirección propia de
`sqlite_core_json_writer_callback`, ambos sin shim en C.

El tercer lote fue **`execute_scalar` de Node.js**, el último hueco documentado
entre los bindings modernos. No se evitaba por pereza: koffi 2.x no tiene forma
de devolver una unión a JavaScript. `koffi.alloc()` devuelve un puntero crudo
sin campos legibles, y `koffi.decode()` devuelve un **objeto vacío** para una
unión - así que ni el `int64_t` ni el `char *` que escribe la librería se
pueden leer con la API propia de koffi. Decodificar todos los miembros de la
unión es peor que inútil, porque desreferencia el miembro que la librería
escribió último.

El binding ahora rellena el `sqlite_core_param_t` de salida a mano: un `Buffer`
de `koffi.sizeof(Param)`, escrito con `koffi.encode` para el puntero del buffer
de TEXT, y leído después en los offsets que reporta `koffi.offsetof` - el
equivalente en tiempo de ejecución de los `static_assert` de
`bindings/cpp/libsqlite.hpp`. También deja documentada la regla de truncado que
la cabecera en C sólo insinúa: la librería copia TEXT sólo cuando
`max_len > len`, así que un buffer del tamaño exacto del valor se queda corto
por un byte y el valor completo queda sin escribir, en silencio.

**Lo que queda es un problema de toolchain, no de código:**

- **`error_code`/`error_message` de FoxPro** - el manejo de strings es
  específico de VFP (y su ejemplo declara `sqlite_core_string_free` como
  `STRING` mientras `binding.prg` lo declara `void`). Necesita VFP 9.
- **El flujo canónico de Clipper** - un stub que necesita Harbour/xHarbour
  para escribirlo y correrlo.

Los dos quedan anotados como limitaciones documentadas bajo 8(b), porque
escribirlos a ciegas arriesga romper un ejemplo que hoy se mantiene.

## 9. Añadir un binding (checklist)

1. `bindings/<lang>/` con el fichero del binding y `example_full.*`.
2. `README.md` (inglés, canónico) + `README.es.md` si llevaba contenido en
   español — los dos se enlazan entre sí para que el par sea descubrible.
3. `example_full.*` implementa los 14 pasos del §2 y sale con el contador de
   fallos (§1).
4. Expone los cinco valores `SQLITE_CORE_TYPE_*` como constantes con nombre.
5. Sigue la convención de nombres del §3 y documenta el mapeo en el README.
6. Registra el conjunto de símbolos con `python bindings/verify_symbols.py`
   (35/35).
7. Añade un contenedor (`docker/bindings/<lang>.Dockerfile`) y el lenguaje a
   `docker/build_all.cmd` — **no** al CI (`docker/readme.md`).
8. Actualiza: tabla de cobertura de `bindings/README.md`, la tabla §8 de este
   contrato, `docs/PROGRESS.md`, `docs/ROADMAP.md`, `CHANGELOG.md`.

## 10. Los artefactos de compilación se quedan fuera del repositorio

El escaneo que produjo el §8 tropezó con salida compilada en el árbol de
trabajo: `bindings/java/classes/ExampleFull.class` y
`bindings/swift/ExampleFull.o`.

Verificado con `git ls-files` y `git check-ignore`: **ninguno está
trackeado**, y ambos ya están ignorados (`.gitignore:34
bindings/java/classes/` y `.gitignore:10 *.o`). Así que esto no es un
defecto: se deja anotado como la regla para bindings nuevos — la salida de
compilación va en `.gitignore` en el mismo commit que el binding, porque
queda obsoleta en cuanto cambia el toolchain y rompe un clonar-y-compilar
limpio.
