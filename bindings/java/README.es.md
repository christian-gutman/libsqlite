# Java — resumen en español

> Traducción del resumen de [`README.md`](README.md). La documentación
> canónica está en inglés (ver `CONTRIBUTING.md`); este fichero conserva la
> versión en español.

Binding Java completo con JNA: `LibSqlite.java` (los 35 símbolos congelados
+ las estructuras `sqlite_core_param_t` y el callback de filas) y
`ExampleFull.java` (el flujo canónico). Dependencia única: el jar de JNA,
que se descarga con `get_jna.ps1` y **no** se versiona. Trampas documentadas:
forzar `jna.encoding=UTF-8`, la lista `getFieldOrder()` terminante, los
pines de memoria nativa, y `toArray(n)` para los arrays de parámetros
contiguos.

## API

- `LibSqlite.SqliteCore.updateJson(db, table, json, keyColumn, errBuf, max)` — actualiza las filas seleccionadas por `keyColumn` desde un array JSON de objetos y devuelve el número de filas actualizadas, o un código de error negativo.

Verificado en el contenedor Linux: 26 checks, 0 fallos.