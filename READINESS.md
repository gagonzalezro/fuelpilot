# Estado de FuelPilot — 10 septiembre 2026

## Completado y comprobado

- Sustituidos los datos demostrativos por integración oficial FuelCheck mediante proxy.
- Acceso de prueba explícitamente publicado por API NSW: token y consulta de precios reales con HTTP 200.
- Consulta Canberra: U91 33 estaciones, P95 19, P98 37, DL 13 en el momento de la prueba. Los recuentos cambian.
- Ruta real OSRM y comparación de seis candidatos con carga + coste de combustible del viaje.
- Web instalable: selección GPS/zona/destino, mapa, combustible, preferencias y guardadas persistentes.
- iOS: pantallas funcionales y compilación correcta para simulador después de las correcciones.
- 13 pruebas Node aprobadas; 4 pruebas Swift aprobadas; TypeScript strict sin errores.
- Sin precios ficticios en los clientes activos. El diseño anterior permanece archivado en docs/prototype.

## Límites que permanecen

- Acceso de prueba FuelCheck, no credenciales propias de suscriptor; no garantiza disponibilidad continua.
- Rutas web OSRM sin tráfico; servicios comunitarios adecuados para esta prueba personal con caché/límites, no despliegue público masivo.
- Candidatos: tres más baratos y tres más cercanos. En ruta se buscan estaciones a hasta 50 km de la salida; no es búsqueda exhaustiva a lo largo de viajes nacionales.
- El ahorro compara carga + combustible de viaje con la alternativa de menor tiempo de desplazamiento evaluada. No contempla peajes, descuentos, tiempo monetizado ni reserva/autonomía del vehículo.
- iPhone físico y CarPlay propio todavía no verificados. Firma automática preparada, sin certificado válido encontrado. Entitlement CarPlay requiere Apple.
- Inicio de sesión nativo para el sitio privado pendiente de verificación; la web es la vía directa desde Safari.

El objetivo completo incluye uso real desde el teléfono/coche. Compilación, tests y consultas HTTP por sí solos no acreditan ese último paso.

## Continuación nativa 0.2.1

- Preferencias editadas como borrador: no mezclan litros/consumo nuevos con resultados anteriores. El guardado aplica la configuración y recalcula conjuntamente.
- Precios caducados se invalidan al volver a primer plano y durante la sesión. Prueba de límite de 15 minutos añadida (4 pruebas Swift aprobadas).
- GPS descarta ubicaciones si el permiso fue revocado y deja de indicar espera cuando hay un error.
- Versión/build y esquema compartido de Xcode añadidos, junto con el icono nativo.
- Bloqueo de entorno verificado: Xcode tiene SDK 26.5, pero solo runtime iOS 27. `actool` rechaza esa combinación. La compilación completa de estos recursos está pendiente del runtime compatible.
- Descarga oficial iniciada con `xcodebuild -downloadPlatform iOS -buildVersion 26.5 -architectureVariant arm64` (8,52 GB). No confundir descarga en curso con instalación completada.
- iPhone físico continúa unavailable y hay 0 identidades de firma válidas.
- Los cambios de código 0.2.1 compilan en simulador al excluir temporalmente `Assets.xcassets` por línea de comandos. Esta comprobación no valida el empaquetado completo del icono; no se cambió el proyecto para omitirlo.

## Runtime instalado y empaquetado completo verificado

- La descarga oficial terminó con código 0; iOS 26.5 (23F73) está instalado y disponible.
- El SDK 26.5.1 (23F81a) seguía seleccionando por defecto un runtime ausente. Se configuró la selección con `xcrun simctl runtime match set iphoneos26.5 23F73 --sdkBuild 23F81a`. Es un ajuste del entorno local, reversible con `xcrun simctl runtime match set iphoneos26.5 --default --sdkBuild 23F81a`.
- Compilaciones completas Debug para `iphonesimulator` e `iphoneos` aprobadas, incluyendo `Assets.xcassets`, sin exclusiones. Se usó `CODE_SIGNING_ALLOWED=NO`; el paquete de dispositivo todavía necesita firma antes de instalarse físicamente.
- El paquete completo se instaló y arrancó en el simulador iOS 26.5 FCEFB6A6-5911-400E-A6A7-309E3ACD49C6. Mostró correctamente la pantalla de acceso del servicio privado; la autenticación del usuario sigue pendiente.
- Evidencia local: `/tmp/fuelpilot-full-simulator-build.log`, `/tmp/fuelpilot-full-device-build.log` y `/tmp/fuelpilot-ios265-launch.png`.
- Permanecen dos advertencias de empaquetado no fatales: AccentColor ausente y orientaciones de iPad. No se verificó uso en iPad.
- El iPhone físico continúa no disponible y no hay identidades válidas de firma. Instalación física y prueba en el coche pendientes.
