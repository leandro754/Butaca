# Bug en las pruebas de API con Bruno

Video de la demostración: [bruno-bug-demo.mp4](bruno-bug-demo.mp4) (3 min 30 s).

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

Al revisar las respuestas aparecieron tres bugs reales que la colección nunca detectó.

- **Bug A, editar un evento duplica la tarifa.** `PUT /eventos/{id}` reenvía `tipos_entrada` sin `id_tipo_entrada`, como lo hace el formulario. `EventoService.aplicarTiposEntrada` creaba un `TipoEntrada` nuevo llamado "General" en el mismo evento. Eso viola `uq_tipo_entrada_evento_nombre`, toda la transacción se revierte y la API responde `500`.
- **Bug B, borrar un usuario siempre falla.** Todo usuario registrado tiene al menos una fila en `auditoria_seguridad`, que es append-only y lo referencia por FK. `DELETE /admin/usuarios/{id}` violaba esa FK y respondía `500`.
- **Bug C, el titular de la entrada se toma de otra persona.** `CompraService.resolverPersonaTitular` buscaba la persona por DNI y, si existía, la usaba sin mirar el nombre. Comprar con el DNI `30111222` y el nombre "juan" emitía la entrada a nombre de **Admin Sistema** y descartaba "juan" sin aviso.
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

### Bug C · `entrada.id_persona_titular -> persona` (`dni_persona` UNIQUE)

```text
id_persona | dni_persona | nombre_persona | apellido_persona | entradas_titular
1          | 30111222    | Admin          | Sistema          | 0
POST /compras  asistente {dni 30111222, nombre "juan"}
  antes:   HTTP 201  ->  entradas_titular del Admin pasa a 1 (ticket a nombre de alguien que no compró)
  después: HTTP 400 {"error":"El DNI 30111222 ya está registrado con otro nombre. Revisá el nombre del asistente"}
           entradas_titular sigue en 0
```

## Corrección

**Backend**

- `EventoService.aplicarTiposEntrada`: un tipo sin `id_tipo_entrada` cuyo nombre coincide (sin distinguir mayúsculas) con una tarifa existente del evento actualiza esa tarifa en lugar de insertar otra.
- `ApiExceptionHandler`: `DataIntegrityViolationException` responde `409`, y los errores no controlados se registran en el log.
- `UsuarioService.eliminar`: si el usuario tiene historial responde `409` y sugiere pasarlo a `INACTIVO`.
- `CompraService.resolverPersonaTitular`: si el DNI del asistente ya existe, el nombre declarado tiene que coincidir con el nombre o el apellido de esa persona (sin distinguir mayúsculas ni acentos). Si no coincide, responde `400`. El checkout ya precarga el nombre y el DNI del comprador, así que la compra normal no cambia.
- `EventConfigurationTests`: el helper de compra usaba el DNI del cliente con el nombre "Asistente Prueba 0" y DNIs de acompañantes del seed. Ahora declara el nombre real del comprador y usa DNIs libres.

**Colección Bruno**

- Cada request tiene tests de status y de reglas de negocio: 75 en total en 46 requests. Por ejemplo, verifica que no se expongan passwords, que la tarifa no se duplique, que la entrada congele el precio editado, que el KYC quede `VERIFICADA` y que la entrada pase a `USADA`.
- Los ids se encadenan con variables: `eventoId`, `tipoEntradaId`, `compraId`, `entradaId`, `codigoEntrada`, `nuevoUsuarioId`, `categoriaId`, `ubicacionId` y `notificacionId`.
- `collection.bru` genera en cada corrida un sufijo único (DNI, email y nombres) y una fecha de evento 60 días a futuro.
- `fixtures/` tiene imágenes PNG para la foto del DNI y la selfie del KYC.
- `Comprar con DNI de Otra Persona` verifica que se rechace el caso del bug C.
- "Cancelar Evento" pasa a `11 - Cierre`, para no anular la entrada antes de validarla y usarla.

## Resultado

| Colección | Backend | Resultado |
|---|---|---|
| Original | original | `PASS` 45/45, tests 0/0 (errores ocultos) |
| Nueva | original | `FAIL` 42/46, tests 68/75 (detecta los bugs A, B y C) |
| Nueva | corregido | `PASS` 46/46, tests 75/75, también en una segunda corrida |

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
