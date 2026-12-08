# Bug en las pruebas de API con Bruno

Video de la demostración: [bruno-bug-demo.mp4](bruno-bug-demo.mp4) (3 min).

## Qué pasaba

La colección `bruno/` terminaba con **45/45 PASS** aunque la API respondía tres errores `500` y seis `400`:

| Request | Respuesta |
|---|---|
| Editar Evento | `500 Error interno del servidor` |
| Actualizar Usuario | `500 Error interno del servidor` |
| Actualizar Ubicacion | `500 Error interno del servidor` |
| Cancelar Evento, Validar Entrada, Verificar Identidad, Eliminar Usuario/Categoria/Ubicacion | `400` |

### Causa en la colección

1. **Ningún request tenía bloque `tests { }`.** Sin tests, Bruno solo marca como fallido un request que no llega al servidor: un `500` cuenta como "Passed".
2. **IDs y datos fijos** que no coincidían con los datos semilla: `evento_id: 19`, `/entradas/1/usar`, borrar los ids `99`, el código de entrada fijado en el environment y el DNI `30111222`, que pertenece al usuario admin.
3. **No se podía ejecutar dos veces**: el email del registro, los nombres de categoría y ubicación y la entrada usada ya existían en la segunda corrida.
4. **Fecha fija** (`2026-12-20`): el evento queda en el pasado y la validación lo rechaza.

### Causa en el backend

Al revisar los `500` aparecieron dos bugs reales que la colección nunca detectó.

- **Bug A, editar un evento duplica la tarifa.** `PUT /eventos/{id}` reenvía `tipos_entrada` sin `id_tipo_entrada`, como lo hace el formulario. `EventoService.aplicarTiposEntrada` creaba un `TipoEntrada` nuevo llamado "General" en el mismo evento. Eso viola `uq_tipo_entrada_evento_nombre`, toda la transacción se revierte y la API responde `500`.
- **Bug B, borrar un usuario siempre falla.** Todo usuario registrado tiene al menos una fila en `auditoria_seguridad`, que es append-only y lo referencia por FK. `DELETE /admin/usuarios/{id}` violaba esa FK y respondía `500`.
- **Errores genéricos.** `ApiExceptionHandler` no manejaba `DataIntegrityViolationException`, así que cualquier violación de una restricción única o foránea terminaba en un `500` sin mensaje y sin traza en el log.

## Cambios en la base de datos vs. el modelo

Se reproducen con `demo-db.sh` (más abajo). Para cada caso se muestra la restricción del modelo (`butaca.dbml`), el estado de la base, la llamada a la API y el estado posterior.

### Bug A · `tipo_entrada` — `UNIQUE (id_evento, nombre_tipo_entrada)`

Antes:

```text
id_tipo_entrada | id_evento | nombre_tipo_entrada | precio_tipo_entrada
22              | 22        | General             | 15000.00
PUT /eventos/22  (General, precio 18000, sin id)  ->  HTTP 500
22              | 22        | General             | 15000.00      <- rollback, el precio no cambió
```

Después:

```text
24              | 24        | General             | 15000.00
PUT /eventos/24  ->  HTTP 200
24              | 24        | General             | 18000.00      <- misma fila, sin duplicar
```

### Bug B · `auditoria_seguridad.id_usuario -> usuario` (FK, append-only)

```text
id_auditoria | id_usuario | accion_auditoria | entidad_afectada
9            | 5          | REGISTRO         | USUARIO
DELETE /admin/usuarios/5
  antes:   HTTP 500 {"error":"Error interno del servidor"}
  después: HTTP 409 {"error":"El usuario tiene historial asociado (auditoria, compras o entradas). Cambiá su estado a INACTIVO"}
```

En los dos casos el usuario sigue en la base. El modelo no permite borrar el historial, así que lo correcto es desactivar al usuario, y ahora la API lo informa.

### Datos de Bruno · `ubicacion` — `UNIQUE (nombre_ubicacion, direccion_ubicacion)`

La colección original creaba "Teatro Gran Rex, Av. Corrientes 857" y después renombraba la ubicación 1 con el mismo nombre y la misma dirección. La base lo rechaza. Antes la API respondía `500`; ahora responde `409`. La colección nueva edita la ubicación que ella misma creó.

### Datos de Bruno · `entrada.id_persona_titular -> persona` (`dni_persona` UNIQUE)

La compra original enviaba el asistente `{dni 30111222, nombre "juan"}`. Ese DNI ya existe como persona del admin, así que la entrada quedó a nombre de **Admin Sistema** y el nombre "juan" se ignoró sin aviso:

```text
id_entrada | id_compra | dni_persona | nombre_persona | apellido_persona
9          | 5         | 30111222    | Admin          | Sistema
```

La colección nueva compra con el DNI del cliente logueado. El backend todavía no rechaza un DNI existente con otro nombre: queda pendiente decidir si debe hacerlo.

## Corrección

**Backend**

- `EventoService.aplicarTiposEntrada`: un tipo sin `id_tipo_entrada` cuyo nombre coincide (sin distinguir mayúsculas) con una tarifa existente del evento actualiza esa tarifa en lugar de insertar otra.
- `ApiExceptionHandler`: `DataIntegrityViolationException` responde `409`, y los errores no controlados se registran en el log.
- `UsuarioService.eliminar`: si el usuario tiene historial responde `409` y sugiere pasarlo a `INACTIVO`.

**Colección Bruno**

- Cada request tiene tests de status y de reglas de negocio: 73 en total. Por ejemplo, verifica que no se expongan passwords, que la tarifa no se duplique, que la entrada congele el precio editado, que el KYC quede `VERIFICADA` y que la entrada pase a `USADA`.
- Los ids se encadenan con variables: `eventoId`, `tipoEntradaId`, `compraId`, `entradaId`, `codigoEntrada`, `nuevoUsuarioId`, `categoriaId`, `ubicacionId` y `notificacionId`.
- `collection.bru` genera en cada corrida un sufijo único (DNI, email y nombres) y una fecha de evento 60 días a futuro.
- `fixtures/` tiene imágenes PNG para la foto del DNI y la selfie del KYC.
- "Cancelar Evento" pasa a `11 - Cierre`, para no anular la entrada antes de validarla y usarla.

## Resultado

| Colección | Backend | Resultado |
|---|---|---|
| Original | original | `PASS` 45/45, tests 0/0 (errores ocultos) |
| Nueva | original | `FAIL` 42/45, tests 68/73 (detecta los bugs A y B) |
| Nueva | corregido | `PASS` 45/45, tests 73/73, también en una segunda corrida |

`mvnw compile` y `mvnw test` pasan (22 tests).

## Cómo reproducirlo

```bash
# Backend demo (H2) en 8082
./mvnw spring-boot:run -Dspring-boot.run.profiles=demo -Dspring-boot.run.arguments=--server.port=8082

# Colección completa
cd bruno
npx @usebruno/cli run -r --env "Local Demo (8082)"

# Comparación API vs. base de datos (consulta la H2 por /h2-console)
bash docs/demo/demo-db.sh 8082 tarifa      # también: usuario | ubicacion | titular
```
