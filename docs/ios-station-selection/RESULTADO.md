# FuelPilot iOS · selección de estaciones

## Identificación del baseline y candidato

El baseline efectivo es HEAD `1132905b600c6eaca47d02d58ae53161c7db0603` más los cambios y archivos nuevos preexistentes enumerados en [BASELINE_EFECTIVO.md](BASELINE_EFECTIVO.md). Se preservó el workspace sucio. El diff previo relevante se guardó en `/tmp/fuelpilot-local-baseline.diff`; el baseline compila con el scheme `FuelPilotIOS` (log [baseline-build.log](evidence/baseline-build.log), DerivedData `/tmp/fuelpilot-baseline-dd`). La captura [baseline-screen.png](evidence/baseline-screen.png) registra el aspecto pre-cambio; no se usa como evidencia del bug funcional.

El candidato añade lógica en `FuelPilotModels.swift`, proyección accesible en `ContentView.swift`, costuras Debug de ubicación/modo ruta en `LocationManager.swift` y el store, el target UI XCTest en `FuelPilotIOSUITests/StationSelectionUITests.swift`, cambios al proyecto/scheme y el fixture `fixture-server.mjs`. No se reemplazó el bundle ni se tocó la configuración Release de distribución/App Attest.

Entorno: Xcode 27.0 (27A266a), iOS Simulator 26.5 (23F73). Build/install/launch Release: iPhone 17 Pro, UDID `FCEFB6A6-5911-400E-A6A7-309E3ACD49C6`; bundle `com.gustavogonzalez.fuelpilot`, versión `0.2.1` (build `2`). UI XCTest: iPhone 17e, UDID `32EBE003-163D-4CDF-A9F3-D010C872A64C`. Release conserva `APP_ATTEST_ENVIRONMENT=production` y `CODE_SIGN_ENTITLEMENTS=FuelPilotIOS/AppAttest.entitlements` en su configuración Xcode. La compilación de simulador se hizo con `CODE_SIGNING_ALLOWED=NO`; firma y atestación en dispositivo físico no se probaron.

## Causa y cambios

El baseline guarda un ID, pero `calculateRoutes()` solo calcula el conjunto de hasta seis candidatas formado por tres más baratas y tres más cercanas. La estación elegida fuera de ese conjunto no tiene ruta ni métricas. El fixture contiene nueve estaciones; `outside-1` queda fuera de ambas ternas. Una selección explícita ahora se resuelve por ID sobre el snapshot vigente. La tarea seleccionada usa la caché/ruta automática vigente si existe y, si no, calcula a demanda. El ranking y su referencia siguen limitados al grupo automático.

La tarjeta, precio, resumen, anotación resaltada, polilínea y CTA se derivan de la estación elegida. La ruta anterior se retira al comenzar otra selección. Pendiente, indisponible y desvío sobre el máximo se expresan para esa estación. Las tareas comprueban cancelación, generación de contexto, ID de selección y UUID del intento antes de publicar resultados. `AppleStationRouteProvider` enlaza cancelación con `MKDirections.cancel()`. «Navegar» pasa el `MKMapItem` de la estación seleccionada y el modo driving; la fila y Guardadas mantienen sus acciones propias.

La zona manual Canberra Civic permanece disponible con GPS denegado. El test de denegación usa `FUELPILOT_FIXTURE_LOCATION_DENIED=1`, implementado solo bajo `#if DEBUG`; se requiere porque `simctl privacy revoke` devolvió “Operation not permitted” en estos simuladores. No se hizo una denegación real del servicio Core Location del simulador.

## Pruebas y artefactos

La suite candidata pasó **11 UI tests, 0 fallos**, en iPhone 17e iOS 26.5. Resultado: [candidate-ui-suite-all-green-final.xcresult](evidence/candidate-ui-suite-all-green-final.xcresult); log: `/tmp/fuelpilot-ui-suite-all-green-final.log`. Capturas exportadas en [candidate-ui-suite-all-green-final-attachments](evidence/candidate-ui-suite-all-green-final-attachments/manifest.json). Incluye:

Revalidación en esta sesión: la misma suite pasó **11/11, 0 fallos** en el mismo UDID. XCResult: `/tmp/fuelpilot-continuation-2.xcresult`; log completo: `/tmp/fuelpilot-continuation-2.log`; DerivedData: `/tmp/fuelpilot-continuation-dd`. Una corrida inicial falló porque el servidor fixture murió al cerrar el shell que lo lanzó; esa corrida no es evidencia de producto. Se reinició el fixture en proceso persistente y la corrida final terminó `TEST SUCCEEDED` (236.4 s). La copia aislada del baseline efectivo también compiló Debug: `/tmp/fuelpilot-baseline-continuation-build.log`, DerivedData `/tmp/fuelpilot-baseline-continuation-dd`.

- cambio de filas near-1 → near-2 con tarjeta/precio/trazo coherentes;
- selección por pin y fila de `outside-1`, ruta previa retirada, estado pendiente, cálculo posterior y ranking/referencia sin cambios;
- A→B→C con C resuelto primero, error tardío de B y éxito tardío de A;
- ruta fallida para la estación seleccionada, precio/identidad conservados, trazado previo retirado y CTA aún activo;
- desvío sobre el límite en modo ruta, ranking/savings protegidos, destino final de FuelPilot en el cálculo y estación elegida en el CTA;
- navegación directa de una fila sin sustituir la estación de recomendación seleccionada;
- refresh en el mismo query, precio de `outside-1` actualizado y descarte/fallback cuando desaparece;
- GPS denegado mediante el adaptador Debug, zona manual, selección y CTA;
- refresh/selección persistente entre U91 y E10, precio coherente en lista/pin/tarjeta y respuesta U91 tardía o combustible inválido rechazada;
- apertura de Apple Maps desde el CTA de estación mientras su cálculo está pendiente.

La prueba del CTA también comprueba el payload capturado en `openInMaps`: nombre `Fixture Outside Target`, coordenadas `-35.2809, 149.1400` y `MKLaunchOptionsDirectionsModeDriving`. Esto comprueba el límite de apertura. XCTest observó Apple Maps en foreground y cerró el modal inicial. La pantalla resultante muestra “Choose Start”, con Location Services apagado y búsqueda vacía; por tanto, el destino final visible dentro de Maps queda **No verificado** aunque el payload enviado sí corresponde a la estación elegida. La captura A13 está en [las capturas del xcresult final](evidence/candidate-ui-suite-all-green-final-attachments/manifest.json); el log es `/tmp/fuelpilot-ui-suite-all-green-final.log`.

Build Release final: **BUILD SUCCEEDED**, log [candidate-release-build-final.log](evidence/candidate-release-build-final.log). La app fue instalada e iniciada con `simctl` en el iPhone 17 Pro indicado; `simctl appinfo` está en [candidate-release-appinfo-final.txt](evidence/candidate-release-appinfo-final.txt). Comandos:

```bash
xcrun simctl install FCEFB6A6-5911-400E-A6A7-309E3ACD49C6 /tmp/fuelpilot-release-dd/Build/Products/Release-iphonesimulator/FuelPilotIOS.app
xcrun simctl launch FCEFB6A6-5911-400E-A6A7-309E3ACD49C6 com.gustavogonzalez.fuelpilot
xcrun simctl appinfo FCEFB6A6-5911-400E-A6A7-309E3ACD49C6 com.gustavogonzalez.fuelpilot
```

`swift test` pasó 4 pruebas FuelMath en `/tmp/fuelpilot-swift-test.log`. `git diff --check` pasó después de los cambios de código.

## Reproducción

Arranca el servidor local en el puerto 8768 y ejecuta la suite contra el UDID indicado. Solo escucha en loopback; todas las estaciones y precios están fijados en el fixture.

```bash
FUELPILOT_FIXTURE_PORT=8768 node docs/ios-station-selection/fixture-server.mjs
xcodebuild test -project FuelPilotIOS/FuelPilotIOS.xcodeproj -scheme FuelPilotIOS \
  -destination 'platform=iOS Simulator,id=32EBE003-163D-4CDF-A9F3-D010C872A64C' \
  -derivedDataPath /tmp/fuelpilot-clean-fixture-dd -parallel-testing-enabled NO \
  CODE_SIGNING_ALLOWED=NO -only-testing:FuelPilotIOSUITests/StationSelectionUITests \
  -resultBundlePath docs/ios-station-selection/evidence/candidate-ui-suite-all-green-final.xcresult
```

Cada XCTest limpia el estado remoto con `POST /__debug/reset`. `/__debug/gates` retiene respuestas de ruta por ID de estación; `/__debug/pending` muestra IDs pendientes y `/__debug/release` entrega éxito (`distance`, `expectedTravelTime`) o `fail:true`. Así se reproducen respuestas fuera de orden sin depender de `MKRoute` fabricado. `/__debug/snapshot-control` acepta `priceOverrides` y `omitIDs` para refrescos con precios actualizados o estaciones desaparecidas. `/__debug/hold-fuel`, `/__debug/empty-fuels`, `/__debug/mismatch-fuels` y `/__debug/release-fuel` controlan fixtures de combustible. Los tests configuran el endpoint al iniciar la app Debug. El CTA se captura con `FUELPILOT_FIXTURE_CAPTURE_MAPS=1`; usa `0` para invocar el handoff del sistema.

Para fixtures propios, edita la lista `stations` en `fixture-server.mjs` con IDs únicos, coordenadas/valores distintos y mantén las tres baratas, tres cercanas y una fuera de ambas. Usa `/__debug/gates` y libera los IDs según el orden que quieras probar. La fixture/adaptadores se limitan a Debug y tests; el Release no lee estas variables de entorno.

## No verificado / límites

- **No verificado:** rojo conductual del baseline con la regresión de UI equivalente. Se reconstruyó una copia aislada desde HEAD más `/tmp/fuelpilot-local-baseline.diff`, se restauraron los dos archivos locales de App Attest referenciados por el proyecto y compiló. No se portó el target/seams de pruebas a esa copia ni se produjo un `.xcresult` rojo. La causa estructural consta en el baseline (`select` solo escribe `selectedID`, mientras `calculateRoutes()` calcula únicamente `automaticCandidates`), pero no se afirma comparación rojo/verde simétrica.
- **No verificado:** rojo separado de la regresión de contaminación del ranking para el candidato anterior a la corrección del auditor. La versión actual limita `ranked` a `automaticCandidates`, y A02 comprueba que seleccionar `outside-1` no cambia `rankedIDs`, `referenceID` ni `comparedCount`; no se conservó una build identificada del candidato previo a ese arreglo ni se ejecutó allí una mutación controlada.
- **No verificado:** respuestas tardías bajo cambios independientes de origen, destino y preferencias del vehículo. La invalidación de contexto se comprueba indirectamente con A→B→C, refresh con cambio de snapshot y combustible, y el caso de modo ruta.
- **No verificado:** que Apple Maps presente `Fixture Outside Target` como destino final en su UI. El simulador tenía Location Services apagado y Maps mostró “Choose Start”; el nombre/coordenadas/modo entregados por FuelPilot al límite `openInMaps` sí se comprobaron.
- **No verificado:** permiso denegado por Core Location real y escenario sin fix/error GPS real; la comprobación de denegación usa el seam Debug descrito arriba. La selección y zona manual siguen accesibles porque esos controles no se deshabilitan durante la espera.
- El fixture de ruta prueba distancia/tiempo/geométría mínima y la lógica de coste del store; no certifica precisión de rutas reales de Apple Maps ni datos FuelCheck de producción.
