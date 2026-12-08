#!/usr/bin/env bash
# Para cada bug: restriccion del modelo -> estado de la BD -> llamada a la API -> estado de la BD.
# Uso: demo-db.sh <puerto> <escena>   (escena: tarifa | usuario | ubicacion | titular)
PORT=$1; ESCENA=$2
DIR=$(cd "$(dirname "$0")" && pwd)
B=http://127.0.0.1:$PORT/api
SQL() { echo "  SQL> $1"; node "$DIR/h2sql.js" "$PORT" "$1" | sed 's/^/  /'; echo; }
API() { # metodo url [json]
  echo "  API> $1 ${2#$B}"
  if [ -n "$3" ]; then OUT=$(curl -s -X "$1" "$2" -H 'Content-Type: application/json' -d "$3" -w '\n%{http_code}')
  else OUT=$(curl -s -X "$1" "$2" -w '\n%{http_code}'); fi
  CODE=$(echo "$OUT" | tail -1); BODY=$(echo "$OUT" | sed '$d')
  echo "  <<< HTTP $CODE $(echo "$BODY" | cut -c1-110)"; echo
}
J() { echo "$BODY" | node -pe "const o=JSON.parse(require('fs').readFileSync(0));$1"; }
SUF=$(date +%s | tail -c 7)

case $ESCENA in
tarifa)
  echo "MODELO  tipo_entrada: UNIQUE (id_evento, nombre_tipo_entrada) = uq_tipo_entrada_evento_nombre"; echo
  API POST $B/eventos "{\"titulo_evento\":\"Recital $SUF\",\"descripcion_evento\":\"demo\",\"ubicacion_id\":1,\"fecha_evento\":\"2027-02-10\",\"hora_evento\":\"21:00:00\",\"precio_entrada_evento\":15000,\"cupos_totales_evento\":100,\"estado_publicacion_evento\":\"BORRADOR\",\"categoria_id\":1,\"organizador_id_evento\":2,\"tipos_entrada\":[{\"nombre\":\"General\",\"descripcion\":\"Acceso\",\"precio\":15000,\"activo\":true}]}"
  EV=$(J o.id_evento)
  SQL "SELECT id_tipo_entrada, id_evento, nombre_tipo_entrada, precio_tipo_entrada FROM tipo_entrada WHERE id_evento=$EV"
  echo "  # Editar: el body reenvia la tarifa \"General\" SIN id_tipo_entrada (precio 18000)"
  API PUT $B/eventos/$EV "{\"version\":0,\"titulo_evento\":\"Recital $SUF\",\"descripcion_evento\":\"demo\",\"ubicacion_id\":1,\"fecha_evento\":\"2027-02-10\",\"hora_evento\":\"21:00:00\",\"precio_entrada_evento\":18000,\"cupos_totales_evento\":100,\"categoria_id\":1,\"organizador_id_evento\":2,\"tipos_entrada\":[{\"nombre\":\"General\",\"descripcion\":\"Acceso\",\"precio\":18000,\"activo\":true}]}"
  SQL "SELECT id_tipo_entrada, id_evento, nombre_tipo_entrada, precio_tipo_entrada FROM tipo_entrada WHERE id_evento=$EV"
  ;;
usuario)
  echo "MODELO  auditoria_seguridad.id_usuario -> usuario.id_usuario (FK, bitacora append-only)"; echo
  API POST $B/auth/register "{\"nombre_usuario\":\"Lucia\",\"apellido_usuario\":\"Gomez\",\"dni_usuario\":\"4$SUF\",\"email_usuario\":\"lucia.$SUF@butaca.com\",\"password_usuario\":\"secreto123\",\"rol_usuario\":\"CLIENTE\",\"telefono\":\"1155551234\"}"
  U=$(J o.id_usuario)
  SQL "SELECT id_auditoria, id_usuario, accion_auditoria, entidad_afectada FROM auditoria_seguridad WHERE id_usuario=$U"
  API DELETE $B/admin/usuarios/$U
  SQL "SELECT id_usuario, email_usuario, estado_usuario FROM usuario WHERE id_usuario=$U"
  ;;
ubicacion)
  echo "MODELO  ubicacion: UNIQUE (nombre_ubicacion, direccion_ubicacion) = uq_ubicacion_nombre_direccion"; echo
  API POST $B/admin/ubicaciones "{\"nombre_lugar\":\"Teatro Gran Rex\",\"direccion\":\"Av. Corrientes 857, CABA\",\"capacidad_maxima\":3262,\"activo\":true}"
  echo "  # Bruno original: renombra la ubicacion 1 con el mismo nombre+direccion"
  API PUT $B/admin/ubicaciones/1 "{\"nombre_lugar\":\"Teatro Gran Rex\",\"direccion\":\"Av. Corrientes 857, CABA\",\"capacidad_maxima\":3300,\"activo\":true}"
  SQL "SELECT id_ubicacion, nombre_ubicacion, direccion_ubicacion, capacidad_maxima_ubicacion FROM ubicacion WHERE id_ubicacion=1 OR nombre_ubicacion='Teatro Gran Rex'"
  ;;
titular)
  echo "MODELO  entrada.id_persona_titular -> persona (dni_persona UNIQUE)"; echo
  SQL "SELECT p.id_persona, p.dni_persona, p.nombre_persona, u.email_usuario FROM persona p LEFT JOIN usuario u ON u.id_persona=p.id_persona WHERE p.dni_persona=30111222"
  echo "  # Bruno original: asistente {dni 30111222, nombre \"juan\"} -> ese DNI es del admin"
  API POST $B/compras '{"evento_id":1,"tipo_entrada_id":1,"usuario_id":4,"cantidad":1,"pasarela_pago":"MERCADO_PAGO","medio_pago":"TARJETA_CREDITO","ultimos_cuatro_digitos":"4242","token_pago":"tok_demo_ok","tipo_comprobante":"FACTURA_B","asistentes":[{"dni_asistente":"30111222","nombre_asistente":"juan"}]}'
  C=$(J o.id)
  SQL "SELECT e.id_entrada, e.id_compra, p.dni_persona, p.nombre_persona, p.apellido_persona FROM entrada e JOIN persona p ON p.id_persona=e.id_persona_titular WHERE e.id_compra=$C"
  ;;
esac
