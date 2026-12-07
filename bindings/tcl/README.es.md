# Tcl (shim con critcl)

[English](README.md)

`libsqlite.tcl` declara la API congelada completa (35 símbolos) a través de un
shim en C con `critcl`; `example_full.tcl` es el flujo canónico. Dos
dependencias: `critcl` y un compilador de C (Debian: `critcl`, que trae las
dos).

```bash
sudo apt install critcl
tclsh8.6 example_full.tcl ../../bin/x64-Linux/shared/Release/libsqlite3.so
# (argv[1] pisa la búsqueda por defecto, y $env(LIBSQLITE3) gana a los dos)
```

## API JSON

- `lsqlite_update_json(db, table, json, key_column, err_buf, err_buf_max)` —
  actualiza las filas seleccionadas por `key_column` desde un array JSON de
  objetos y devuelve el número de filas actualizadas, o un código de error
  negativo si la llamada falla.

## Por qué un shim y no un FFI

**Tcl no tiene interfaz de funciones foráneas.** La única forma empaquetada en
Debian de llegar a una librería de C es `critcl` (C Runtime In Tcl), que
compila un shim en C dentro del intérprete en el primer uso. Es la misma forma
que los shims de R y PHP en este repositorio, y `critcl` no es un FFI al estilo
de koffi/FFI::Platypus: el bloque de C de `libsqlite.tcl` declara la API
congelada uno a uno, y los procs de Tcl son la superficie de quien llama.

Notas aprendidas al construir este binding (todas aplicadas en los ficheros):

- **Un resulttype `string` es `TCL_DYNAMIC`, y eso es una trampa.** critcl toma
  propiedad del `char*` devuelto y lo libera con **`Tcl_Free`** — no con
  `free`, y no lo deja en paz. Todos los `const char *` de esta API apuntan a
  memoria que la *librería* posee, así que pasarlos a un resulttype `string`
  hace que Tcl libere un bloque que nunca reservó y el proceso aborta con
  `alloc: invalid block`. Los cuatro procs que devuelven texto de la librería
  (`version`, `sqlite_version`, `error_message`, `param_clean_prefix`) y los dos
  que copian de un buffer son por eso `ccommand`s que fijan el resultado
  explícitamente y no tocan la propiedad.
- **Un argumento `char*` son los bytes de un string de Tcl, no un buffer de C.**
  El buffer de error no puede ser un string de Tcl: critcl entrega el contenido
  del objeto a la librería y la librería escribe en él, lo que corrompe el heap
  de Tcl. Todos los buffers de salida se reservan con `lsqlite_buf` (memoria de
  C) y se pasan como dirección `wideint`.
- **Los punteros cruzan la frontera como `wideint`**, un entero ancho de Tcl que
  guarda la dirección. critcl 3 no tiene argtype `pointer` ni `long-long`, e
  inventar uno con `critcl::argtype` escondería la conversión que tiene que
  ocurrir. `char*` se reserva sólo para los strings, donde la conversión propia
  de Tcl es la correcta.
- **El cuerpo de un `cproc` se emite como una función de C pelada, sin
  intérprete en el ámbito**, así que no puede fijar un resultado de Tcl ni
  llamar a otro `cproc` (cada uno es una función estática aparte con un nombre
  generado). Los helpers de parámetros comparten un helper de C común,
  `lsqlite_set_name`, y todo proc que tenga que *devolver* bytes es un
  `ccommand`.
- **`-Wl,-rpath` necesita un directorio.** Sin él el shim enlaza pero no carga:
  el linker guarda el *nombre base* de la librería en el DT_NEEDED, así que
  `libsqlite3.so` no se encuentra. Pasarle a `-rpath` un nombre de fichero no
  hace nada, en silencio.
- **`expr {$cond ? ...}` dentro de un helper no funciona.** `expr` sustituye la
  variable una vez y nunca reinterpreta el fragmento que inserta, así que una
  condición pasada como `{$handle > 0}` llega como palabra pelada. El `check`
  del ejemplo evalúa en el ámbito de quien llama con
  `uplevel 1 [list expr $cond]`.
- **La comparación binaria pasa por `binary encode hex`.** El `eq` /
  `string equal` de Tcl comparan por caracteres UTF-8, y un payload binario no
  sobrevive a eso garantizado: el blob de la base y el fichero fixture tenían
  los mismos 1024 bytes y aun así comparaban desigual hasta codificarlos.
- **`offsetof` no está garantizado en el ámbito** — el shim incluye `<stddef.h>`
  explícitamente en vez de confiar en el preámbulo de critcl.
- Verificado contra la build x64: **36 checks, 0 fallos**.

## Mapeo (CONTRACT.md §3)

El nombre de C, como en todo binding con shim: `lsqlite_<nombre>` es el proc, y
la función de C se llama por su propio nombre. La contribución del lado Tcl es
`lsqlite_params` (la lista de parámetros nombrados), `lsqlite_param_out`,
`lsqlite_buf`/`lsqlite_buf_read`, `lsqlite_take` y `lsqlite_errbuf`.