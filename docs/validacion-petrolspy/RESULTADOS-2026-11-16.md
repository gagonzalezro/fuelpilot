# Validación exploratoria · FuelPilot y PetrolSpy

**Fecha:** 16 de noviembre de 2026, aproximadamente 11:41–11:43 AEDT. Precios y rutas son una instantánea histórica; no usarlos como precios actuales.

## Diagnóstico

FuelPilot obtuvo precios reales para las cinco áreas consultadas en ACT/NSW. En **52 pares estación–combustible identificados por nombre**, el precio coincidió con el texto público de PetrolSpy, sin diferencias observadas. En **9 de 15 escenarios hipotéticos** de carga U91, la opción de menor coste estimado fue diferente de la estación con menor precio por litro entre los candidatos evaluados. Es una señal para seguir investigando, no una prueba de impacto real ni de preferencia de usuarios.

FuelCheck describe su cobertura como NSW y ACT en su [página oficial](https://www.fuelcheck.nsw.gov.au/App/Home/About). La prueba confirma que el servicio devuelve resultados en ACT, no que incluya todas las estaciones reales.

## Método y límites

- Se llamó directamente al servicio `createFuelService` de FuelPilot con el acceso público de prueba de API NSW, no a la interfaz ni a App Attest. Las 20 consultas (5 orígenes × U91, P95, P98, DL) se sirvieron a partir del mismo snapshot, con radio de 10 km en línea recta. Las coordenadas representan puntos aproximados de cada área.
- Se descargó el texto público de cinco páginas de ubicación de PetrolSpy, aproximadamente 30 segundos después de obtener el snapshot. Solo expone un subconjunto de su mapa; las coincidencias se mapearon por nombre y marca, no mediante un identificador compartido verificado para cada sitio. Se compararon 52 precios que podían emparejarse de forma razonable. Los registros y direcciones observados están en [comparación JSON](comparacion-observada-2026-11-16.json) y [páginas JSON](petrolspy-pages-2026-11-16.json). No prueba ausencia de estaciones, ni exactitud en el surtidor. La ficha de PetrolSpy indica que usa FuelCheck para NSW: la coincidencia tampoco es validación independiente de la fuente.
- Se calcularon rutas de ida y vuelta con el mismo módulo OSRM de la web para hasta seis candidatos U91 por origen, sin Costco y con consumo de 8 L/100 km. Se probaron 20, 40 y 60 L sobre las mismas rutas y precios. Se compara contra el candidato con menor precio por litro y ruta disponible; ante empate se elige el más cercano en línea recta. Este comparador es para el experimento y **no** es la referencia de menor tiempo que usa la tarjeta de FuelPilot.
- Las 15 combinaciones no son 15 conductores independientes: comparten cinco lugares y una sola captura de precios. Rutas OSRM sin tráfico; el cálculo no monetiza tiempo ni incluye peajes, descuentos, autonomía o cambios de consumo. iOS utiliza MapKit y puede producir otras rutas.
- Los snapshots y resultados completos están en [datos FuelPilot](fuelpilot-snapshot-2026-11-16.json). Sus precios incluyen el campo `reportedAt` del proveedor; la fecha de captura del snapshot no demuestra que cada precio haya cambiado recientemente.

## Cobertura de resultados de FuelPilot

Conteo de estaciones devueltas dentro del radio, incluidas las de membresía. No son conteos de estaciones físicas ni de cobertura de PetrolSpy.

| Origen | U91 | P95 | P98 | Diesel |
|---|---:|---:|---:|---:|
| Civic | 32 | 19 | 37 | 12 |
| Queanbeyan | 23 | 13 | 24 | 10 |
| Belconnen | 28 | 16 | 31 | 10 |
| Woden | 27 | 19 | 31 | 11 |
| Gungahlin | 24 | 14 | 27 | 9 |

## Coste estimado: 40 litros de U91

La diferencia compara el coste total del candidato más barato por litro con el ganador por coste total entre los candidatos con ruta. Distancias son ida y vuelta en carretera. Importe redondeado a centavos.

| Origen | Menor precio por litro | Menor coste estimado | Ahorro estimado |
|---|---|---|---:|
| Civic | Metro Fyshwick, 216,9 c/L, 17,9 km | La misma estación | $0,00 |
| Queanbeyan | Pearl Energy, 215,9 c/L, 1,9 km | La misma estación | $0,00 |
| Belconnen | 7-Eleven Braddon, 227,9 c/L, 17,5 km | Metro Scullin, 228,9 c/L, 5,8 km | $1,74 |
| Woden | Metro Fyshwick, 216,9 c/L, 20,9 km | BP Fyshwick, 217,9 c/L, 18,4 km | $0,02 |
| Gungahlin | United Sutton, 227,9 c/L, 20,4 km | Reddy Express Gungahlin, 230,8 c/L, 1,5 km | $2,29 |

Con 20 L las diferencias correspondientes fueron $0,28, $0,00, $2,17, $0,57 y $2,87; con 60 L fueron $0,00, $0,00, $1,54, $0,00 y $1,71. No se evaluaron todas las estaciones de cada radio: el algoritmo filtra a las tres más baratas y tres más cercanas sin duplicados. Las 28 rutas de candidatos solicitadas se obtuvieron correctamente durante este ejercicio.

## Lo que aún falta

1. Validar presencialmente o con usuarios que las estaciones, precios y horarios coinciden con la realidad; incluir escenarios reales, distintas horas y varios días.
2. Realizar una comparación interactiva de mapas completos de ambas aplicaciones, con igualdad de ubicación y filtros. Las páginas públicas anteriores no cubren necesariamente el mapa completo ni permiten medir cobertura relativa.
3. Probar en iPhone físico el flujo de permisos, consulta, selección y entrega a Apple Maps. Una compilación o la consulta directa al módulo de servidor no lo prueban.
4. Verificar firma App Attest de producción, HTTPS, cuenta Apple y backend real; la excepción temporal Debug no acredita protección Release.
5. Poner delante de conductores la comparación de coste y tiempo, y observar si cambia su decisión. Aún no hay entrevistas, pilotos ni evidencia de disposición a pagar.

## Reproducibilidad

Los JSON guardan coordenadas aproximadas, estaciones, precios, fechas y resultados; no incluyen credenciales ni ubicación personal. Las búsquedas son reproducibles conceptualmente con `backend/fuelcheck.ts`, `domain.js` y `backend/maps.ts`, pero los resultados cambian con precios y rutas.

## Presentación de la recomendación iOS

La tarjeta ahora muestra la diferencia de coste y minutos frente a la opción más rápida evaluada cuando existen precios vigentes y ambos trayectos son válidos. Para una estación que cuesta más, usa «coste extra»; no presenta un ahorro numérico si falta la referencia. Se compiló Debug para simulador y pasaron las 4 pruebas `swift test`; no se validó la presentación mediante interacción visual en esta revisión. La instalación en iPhone quedó pendiente de firma: Xcode informó que no encontraba la cuenta del equipo o un perfil de aprovisionamiento. Una identidad de certificado detectada no basta para firmar la app.

## Verificación posterior en iPhone físico

El 16 de noviembre se compiló y firmó una versión Debug para el iPhone conectado, se instaló y se inició tras habilitar la confianza del desarrollador. El usuario confirmó que veía precios y recomendación, y que al pulsar «Navegar» Apple Maps abrió la estación seleccionada. La comprobación dependió de un backend temporal en el Mac, acceso de prueba FuelCheck y una excepción de autorización de desarrollo. El backend temporal se detuvo al finalizar; la app instalada no tendrá acceso al servicio mientras no se configure uno disponible. No se verificó App Attest de producción, un despliegue HTTPS, CarPlay ni todos los estados y combustibles.
