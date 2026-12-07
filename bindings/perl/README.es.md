# Perl (FFI::Platypus)

[English](README.md)

`LibSqlite.pm` declara la API congelada completa (35 símbolos) con
`FFI::Platypus`; `example_full.pl` es el flujo canónico. Una dependencia:
`FFI::Platypus` (Debian: `libffi-platypus-perl`).

```bash
sudo apt install libffi-platypus-perl
perl example_full.pl ../../bin/x64-Linux/shared/Release/libsqlite3.so
# (argv[1] pisa la búsqueda por defecto, y $ENV{LIBSQLITE3} gana a los dos)
```

## API JSON

- `LibSqlite::sqlite_core_update_json($db, $table, $json, $key_column, $err_buf, $err_buf_max)`
  — actualiza las filas seleccionadas por `key_column` desde un array JSON de
  objetos y devuelve el número de filas actualizadas, o un código de error
  negativo si la llamada falla.

## Lo único que hay que saber de este binding

**Perl no tiene ningún tipo que describa `sqlite_core_param_t`.** Los dos
módulos que más se acercan se quedan cortos los dos, y por razones
distintas:

- **`FFI::Platypus::Record` no soporta uniones, ni una.** Su propia
  documentación es explícita: *"Unions ... are missing, and unlikely to be
  added"*. Puede declarar `name`, `no_insensitive`, `type` y `Direction`, y
  de ahí no pasa.
- **`FFI::C` — el módulo que `FFI::Platypus::Record` recomienda en su lugar —
  tiene uniones, pero no tiene miembros string en esta versión.** El primer
  miembro del struct es un `const char *`, y
  `FFI::C->struct(name => 'string', ...)` falla con *"undefined or
  unsupported type: string"*. Tampoco hay vuelta: declarar el miembro
  `opaque` deja el puntero en manos del binding, y el `struct()` de `FFI::C`
  instala un método `new` en el paquete del llamante, lo que hace que una
  declaración a nivel de script emita `main::new already defined`.

Así que el parámetro se **empaqueta con el `pack` de Perl y se lee con
`unpack`**, igual que el binding de Node.js escribe su out-struct con
`koffi.offsetof`. Los offsets son constantes con nombre, y `check_layout()`
afirma al cargar que la plantilla produce realmente 40 bytes y que `int64_t`
y un puntero son 8 bytes cada uno — el equivalente en tiempo de ejecución de
los `static_assert` de `bindings/cpp/libsqlite.hpp`.

## Otras notas aprendidas al construir este binding (todas aplicadas)

- **Platypus no convierte un escalar de Perl en un puntero `opaque` por vos.**
  Le pasás el escalar y pasa el *contenido* del escalar: el mensaje es
  `Argument "\0\0\0\0..." isn't numeric in subroutine entry`. Todos los
  argumentos `opaque` pasan por el `scalar_to_pointer` de
  `FFI::Platypus::Buffer`, y el escalar se devuelve junto al puntero para que
  quien llama lo mantenga vivo **y** pueda leer el mensaje después.
- **Separá los retornos `const char *` de los `char *`, o tenés un
  segmentation fault.** Un `const char *` (version, error message,
  `param_clean_prefix`) se declara `=> 'string'`, así que Platypus lo
  convierte y el resultado ya es un string de Perl; pasar ese string a
  `read()`, que espera un `opaque`, trata `"1.0.0"` como una dirección. Un
  `char *` (`string_concat`, `string_format`, `utf8_to_ansi`,
  `ansi_to_utf8`) se declara `=> 'opaque'` y pasa por `take()`, que lo copia
  y lo libera.
- **`calloc`, no `malloc`, para los parámetros de salida.** La librería no
  limpia lo que no escribe, así que un registro sin inicializar devuelve
  basura en cada campo que la llamada no tocó: `len` reportaba 48 en un
  resultado `INT` hasta que el registro se puso a cero.
- **`use strict 'refs'` rechaza `LibSqlite::$FUNCS`.** Una entrada de la
  tabla de símbolos calificada desde fuera del paquete es una referencia
  simbólica, así que el módulo expone los accesores `LibSqlite::f()` y
  `LibSqlite::lib()`.
- **El callback es `$ffi->closure(\&sub)`**, y tiene que quedar referenciado
  durante toda la llamada, igual que el resultado de `koffi.register` en JS.
- **`sqlite_core_string_format` es variádica**, y Platypus la declara con la
  aridad que el binding necesita — la misma limitación documentada que en el
  binding de Haskell.
- Verificado contra la build x64: **34 checks, 0 fallos**.

## Mapeo (CONTRACT.md §3)

El nombre de C, como en el resto de los casos: `lib.sqlite_core_...` es
simplemente el nombre de la función, así que
`$LibSqlite::f->{execute_non_query}->(...)`. La contribución del lado Perl es
`pack_params`/`unpack_param`, `out_param`, `out_int`/`read_int`, `sink`,
`take`/`read` y `errbuf`.