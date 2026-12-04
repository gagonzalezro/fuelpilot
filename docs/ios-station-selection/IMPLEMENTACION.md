# FuelPilot iOS · Plan de implementación

## Encargo del agente

Implementa la corrección en la app SwiftUI del repositorio. Al elegir una estación visible desde la lista o el mapa, la tarjeta, el precio, el resumen, el resaltado y el destino de «Navegar» deben corresponder a la misma estación. Conserva la interfaz existente, verifica en simulador y entrega evidencia reproducible al auditor independiente.

## Punto de partida observado

- HEAD observado: `1132905`, con cambios locales previos en el proyecto Xcode, scheme, código Swift y App Attest, entre otros. Captura `git status --short` y `git diff` antes de editar. Conserva ese estado al preparar baseline y candidato. HEAD solo no representa el baseline.
- `FuelPilotIOS/FuelPilotIOS/ContentView.swift`: fila activa y botón de anotación llaman a `store.select`. Tarjeta, pin, trazo y navegación ya consumen directa o indirectamente la selección. La tarjeta muestra un `routeMessage` global y omite las métricas si faltan en `trips`.
- `FuelPilotModels.swift`: `select` solo escribe el ID. `calculateRoutes` calcula la unión deduplicada de tres baratas y tres cercanas. Fuera de ese grupo no hay cálculo por selección. En modo ruta también se descartan desvíos sobre el límite. `refresh` borra snapshot, selección y rutas. `navigate` abre el `MKMapItem` de la estación.
- `LocationManager.swift` y los callbacks de `ContentView` gestionan GPS. El store parte de Canberra Civic como zona manual y ya permite consultar sin GPS.
- El proyecto tiene un target de aplicación y scheme `FuelPilotIOS`. `swift test` solo cubre FuelMath. Xcode 27.0 y un iPhone 17 Pro con iOS 26.5 estaban disponibles. Revalida al ejecutar.
- No confirmado: comportamiento real de hit testing del pin, apertura externa en simulador y causalidad de cada síntoma del usuario.

## Contrato observable

| Suceso | Resultado esperado |
|---|---|
| Tap en fila activa o pin | El ID explícito y el contenido de tarjeta cambian de inmediato. Un pin seleccionado. La acción de tarjeta apunta a la estación nueva aunque su ruta siga pendiente. |
| Ruta de esa estación ya disponible para el contexto actual | Reutilizar métricas y trazado, con la unidad y redondeo existentes. |
| Fuera del grupo automático, con contexto válido | Calcular al seleccionarla, con estado pendiente para esa estación. Mostrar métricas y geometría al resolver. |
| Error, ausencia de ruta o modo ruta sin destino | Identidad, precio vigente y navegación siguen disponibles. Mostrar estado localizado; retirar trazo y métricas de la estación anterior de inmediato. |
| Desvío supera el máximo | Mostrar el cálculo como desvío fuera del límite si está disponible. Excluir de la recomendación automática y no presentar ahorro como opción elegible. La elección y la apertura de Maps siguen disponibles. |
| Precio vencido o caché degradada | Mantener el marcador y la información estática disponibles, usar «—» para precio/ahorro y suprimir comparación y rutas vencidas. |
| GPS denegado, restringido, sin fix o con error | Usar la zona manual existente para comparar. Permitir «Buscar zona», selección y entrega a Maps sin depender del permiso de FuelPilot. Conservar etiqueta de zona y mensajes existentes. |
| Actualización del mismo contexto | Conservar selección explícita mientras refresca el mismo conjunto de búsqueda; resolver por ID contra los datos nuevos. Si desaparece o se filtra, descartar el ID y aplicar fallback. |
| Cambio efectivo de origen, destino, modo o combustible | Reiniciar selección conforme al comportamiento de búsqueda actual e invalidar resultados previos. Una modificación de preferencias con estación aún visible puede conservar la elección si no altera el contexto de búsqueda; recalcular los resultados afectados. |

«Cualquier estación» significa cualquier resultado visible de la búsqueda activa. Guardadas conserva «Buscar en esta zona» y su navegación directa. La navegación de una fila sigue apuntando a su propia estación. En modo ruta, «Navegar» abre la estación como destino de Apple Maps. El destino final de FuelPilot interviene en el cálculo del desvío.

## Secuencia de trabajo

1. **Preservar el baseline.** Identifica cambios locales y archivos nuevos requeridos por Xcode. Registra el binario, scheme, SDK y bundle ID efectivos. Usa DerivedData y preferencias de prueba aisladas. Arranca la app base y captura el aspecto de tarjeta, lista y mapa con datos equivalentes al candidato.
2. **Reproducir antes de arreglar.** Prepara un conjunto fresco de al menos ocho estaciones, con tres más baratas y tres más cercanas conocidas, y una séptima fuera de ambas ternas. Usa precios y coordenadas distintos. Selecciona una con trazo y después la excluida desde lista y pin. Registra las cinco salidas por separado. Define un test que falle por la ausencia del cálculo solicitado o por una salida demostrablemente incorrecta. Si el pin no cambia el ID, investiga el control y la propagación de eventos antes de cambiar MapKit. Si el ID sí cambia, inspecciona la lectura del snapshot, los resultados por ID y los callbacks asíncronos. Documenta cuál de esos mecanismos queda demostrado.
3. **Establecer un punto de entrada común.** Haz que solo el store modifique la elección explícita. Valida el ID contra las estaciones del snapshot visible y resuelve la estación desde ese snapshot, no desde los campos de un objeto viejo. El fallback debe estar separado de la elección explícita y seguir el ranking elegible o la primera estación disponible. Completar el ranking jamás debe sustituir una elección válida. Mantén tap repetido idempotente.
4. **Separar cálculo automático y cálculo bajo demanda.** Extrae el cálculo compartido de ruta a estación, vuelta o continuación, diferencia respecto a la ruta directa y `FuelCost.calculate`. Captura origen, destino, modo y preferencias antes del primer await. Conserva el grupo automático y su política de ranking. La selección debe consultar la caché válida y compartir trabajo pendiente para el mismo ID/contexto o priorizarlo de forma explícita. Una elección puntual no debe ampliar silenciosamente la población usada para recomendar ni cambiar la referencia de ahorro. Si usas la misma colección para rutas visibles y ranking, restringe explícitamente la elegibilidad por grupo y desvío.
5. **Controlar vigencia y tareas.** Usa un identificador de contexto para búsqueda y rutas, más identidad del trabajo pendiente cuando pueda haber dos intentos con el mismo contexto. Incluye en la invalidación snapshot/combustible, origen, destino, modo y preferencias de cálculo. Comprueba cancelación y vigencia tras cada await y antes de publicar éxito, error o fin de carga. Al cambiar A→B, una respuesta tardía de A puede reutilizarse solo bajo un contexto aún válido y no puede afectar al estado visible de B. Al refrescar, caducar o mutar contexto, descarta resultados incompatibles incluso si el proveedor ignora la cancelación. Lleva `MKDirections.cancel()` al trabajo real. Evita lanzar un cálculo por cada pin mostrado.
6. **Proyectar el estado por ID.** En `ContentView`, deriva tarjeta, texto de ruta, métricas, ahorro, pin y polilíneas de la misma estación y del mismo resultado vigente. Distingue pendiente, calculada, indisponible y fuera del límite con los estilos de estado existentes. Mantén los colores, tipografía, márgenes, altura del mapa, formato monetario, controles y labels principales. Añade identificadores accesibles estables para fila, pin, tarjeta y acción; expón accesiblemente el estado seleccionado. Usa el tap de anotación existente si el repro demuestra que funciona. Evita callbacks bidireccionales de selección si necesitas cambiar cómo recibe taps MapKit.
7. **Navegación y ubicación.** Mantén el nombre y las coordenadas de la estación como datos de `MKMapItem`, con opciones driving. La acción de tarjeta debe leer la selección efectiva y la acción de fila debe mantener su destino directo. Usa el punto de llegada observado para comprobar el handoff. No introduzcas un origen GPS sintético ni uses el destino final como destino de Maps. Si GPS falla al solicitarlo, elimina la espera y conserva la zona elegida. Un update tardío de GPS no debe reemplazar una zona manual elegida después de pedirlo.
8. **Crear seams de verificación mínimos.** Inyecta proveedor de rutas y apertura de Maps en los límites que realmente consume el store. Permite fixtures de estaciones y estado de ubicación en el entorno de tests o Debug, con valores por defecto de producción idénticos a los actuales. El fake de rutas debe controlar orden, errores y cancelación sin necesitar fabricar un `MKRoute` privado. Usa una representación mínima de distancia, tiempo y geometría si hace falta. Captura el `MKMapItem` y las opciones en el límite de apertura. No desactives App Attest ni ATS en la configuración de distribución. Si se necesita un target de tests, intégralo al scheme compartido y conserva las configuraciones existentes.
9. **Ejecutar y limpiar.** Corre baseline rojo y candidato verde con la misma prueba aplicable, y después simulador con datos controlados. Corre `swift test` si reutilizas o tocas FuelMath. Revisa `git diff --check`, retira instrumentación temporal y comprueba que no se incluyeron secretos, cambios ajenos ni artefactos de build.

## Build y handoff

Desde la raíz. Verifica un UDID disponible en el host y usa su valor para evitar coincidencias entre runtimes.

```bash
xcodebuild -version
xcrun simctl list devices available
SIM_ID=FCEFB6A6-5911-400E-A6A7-309E3ACD49C6
xcrun simctl boot "$SIM_ID"
xcrun simctl bootstatus "$SIM_ID" -b
xcodebuild -project FuelPilotIOS/FuelPilotIOS.xcodeproj -scheme FuelPilotIOS \
  -configuration Debug -destination "platform=iOS Simulator,id=$SIM_ID" \
  -derivedDataPath /tmp/fuelpilot-impl-dd CODE_SIGNING_ALLOWED=NO build
```

Omite `boot` si ya está iniciado. Instala la app generada con `xcrun simctl install` y lánzala por el bundle ID obtenido del Info.plist generado. Si has agregado el target de pruebas, corre `xcodebuild test` con el mismo destino y un `-resultBundlePath` nuevo. Guarda los comandos exactos, ruta a logs y xcresult, capturas antes/después, ID/coords esperados y observados del handoff, y estado de ubicación. Documenta por separado el resultado de build, flujo de UI, apertura real de Maps y limitaciones de entorno. Entrega el diff identificable, archivos tocados y setup reproducible de fixtures al auditor.
