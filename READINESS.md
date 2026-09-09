# Estado de FuelPilot — 10 septiembre 2026

## Completado y comprobado

- Sustituidos los datos demostrativos por integración oficial FuelCheck mediante proxy.
- Acceso de prueba explícitamente publicado por API NSW: token y consulta de precios reales con HTTP 200.
- Consulta Canberra: U91 33 estaciones, P95 19, P98 37, DL 13 en el momento de la prueba. Los recuentos cambian.
- Ruta real OSRM y comparación de seis candidatos con carga + coste de combustible del viaje.
- Web instalable: selección GPS/zona/destino, mapa, combustible, preferencias y guardadas persistentes.
- iOS: pantallas funcionales y compilación correcta para simulador después de las correcciones.
- 13 pruebas Node aprobadas; 3 pruebas Swift aprobadas; TypeScript strict sin errores.
- Sin precios ficticios en los clientes activos. El diseño anterior permanece archivado en docs/prototype.

## Límites que permanecen

- Acceso de prueba FuelCheck, no credenciales propias de suscriptor; no garantiza disponibilidad continua.
- Rutas web OSRM sin tráfico; servicios comunitarios adecuados para esta prueba personal con caché/límites, no despliegue público masivo.
- Candidatos: tres más baratos y tres más cercanos. En ruta se buscan estaciones a hasta 50 km de la salida; no es búsqueda exhaustiva a lo largo de viajes nacionales.
- El ahorro compara carga + combustible de viaje con la alternativa de menor tiempo de desplazamiento evaluada. No contempla peajes, descuentos, tiempo monetizado ni reserva/autonomía del vehículo.
- iPhone físico y CarPlay propio todavía no verificados. Firma automática preparada, sin certificado válido encontrado. Entitlement CarPlay requiere Apple.
- Inicio de sesión nativo para el sitio privado pendiente de verificación; la web es la vía directa desde Safari.

El objetivo completo incluye uso real desde el teléfono/coche. Compilación, tests y consultas HTTP por sí solos no acreditan ese último paso.
