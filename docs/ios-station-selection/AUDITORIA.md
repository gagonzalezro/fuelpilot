# FuelPilot iOS · Plan de auditoría independiente

## Encargo del auditor

Intenta refutar que cualquier estación visible pueda gobernar las cinco salidas de FuelPilot iOS. Trabaja sobre una copia aislada que incluya el baseline real y el candidato entregado. Evalúa el diff y el binario. Crea tus propios fixtures, secuencias y oráculos antes de leer las aserciones del implementador. Puedes guardar pruebas y mutaciones en tu copia de auditoría. Entrega hallazgos y un veredicto con evidencia reproducible.

## Preparación

1. Registra HEAD, diff y archivos nuevos del baseline y del candidato. Identifica el binario que instalas en cada corrida. No compares contra HEAD limpio si faltan cambios locales de App Attest o Xcode.
2. Lee el contrato de [implementación](IMPLEMENTACION.md), `ContentView.swift`, `FuelPilotModels.swift`, `LocationManager.swift`, scheme y cualquier seam nuevo. Enumera lecturas y escrituras de selección, caché, resultados asíncronos y apertura de Maps. Verifica que los hooks de pruebas pasen por la app normal y solo estén disponibles en pruebas o Debug.
3. Arranca un simulador disponible identificado por UDID y usa DerivedData propia. Compila desde cero el candidato con el comando del plan de implementación, sustituyendo la ruta por `/tmp/fuelpilot-audit-dd`. Instala y lanza el binario. Si hay target, ejecuta `xcodebuild test` con un xcresult nuevo. Usa un simulador dedicado para manipular ubicación y permisos.
4. Repite el repro principal sobre el baseline. Si una prueba nueva requiere seams que el baseline no tenía, porta solo instrumentación y adaptadores de test a una copia, o usa taps manuales equivalentes. Verifica que el rojo sea una violación funcional, como ruta ausente, y no un fallo de compilación, timeout de instalación o URL sin configurar.

## Fixtures y oráculo externo

- Construye ocho o más estaciones con precios, direcciones, IDs y coordenadas distintas. Marca C fuera de ambas ternas y confirma el grupo ordenando las entradas por precio y distancia en tus datos. Incluye dos estaciones con el mismo nombre y precio pero coordenadas distintas. Permuta el orden y IDs en otra corrida. Usa fechas frescas relativas al reloj o controla el reloj mediante el seam. Construye caché vencida y dos versiones del mismo ID con precio actualizado.
- Especifica tiempo, distancia y coordenadas de cada tramo en datos de auditoría. Por ejemplo, 120 s/1.2 km de ida y 65 s/0.8 km de vuelta producen 4 min ida y vuelta y 2.0 km. En modo ruta resta del par de tramos los valores de una ruta directa independiente y redondea los minutos hacia arriba. Usa geometrías claramente separadas para detectar trazos viejos. Comprueba el ahorro con cálculo externo a la implementación, incluyendo el coste de combustible consumido y la referencia elegible.
- Registra tras cada tap el ID esperado, nombre/dirección, precio, estado o métricas, pin seleccionado, geometría visible y nombre/coordenadas/modo recibidos por el límite de Maps. Usa valores esperados de tus fixtures. Un screenshot verifica aspecto y geometría, la accesibilidad ayuda a localizar controles y un spy en el límite comprueba payload. Requiere correspondencia por coordenadas cuando haya nombres repetidos.
- Controla respuestas con barreras o continuaciones y usa expectaciones con timeout para actualizar UI. En carreras, entrega resultados aun después de cancelar para probar que el consumidor rechaza escrituras obsoletas. Corre secuencias repetidas con semillas registradas y recoge el primer fallo.

## Matriz obligatoria

| ID | Procedimiento | Evidencia de aprobación |
|---|---|---|
| A01 | Selecciona A ya calculada, luego B por fila, después A por pin. | Las cinco salidas concuerdan en cada transición. Toca el pin real del mapa, no llames al store desde el test. |
| A02 | Desde A con trazo, toca C fuera de ambas ternas. Abre Navegar antes de liberar rutas. Vuelve y libera la respuesta. Repite eligiendo C desde el otro control. | Identidad, precio, pin y Maps cambian de inmediato. Desaparece el trazo de A. Luego aparecen métricas y trazo de C. Ranking y referencia conservan la población prevista. |
| A03 | Alterna estaciones gemelas por nombre y precio. Cambia orden y valores del fixture. | ID/pin, coordenadas de Maps y geometría distinguen cada una. |
| A04 | Selecciona A→B→C sin resolver, entrega C→B→A. Repite con error tardío de A, y con A→B→A. | Solo la selección vigente decide lo que se muestra. Sin spinners o mensajes de otra estación. Mismo ID/contexto pendiente no dispara trabajo ilimitado. |
| A05 | Inicia cálculo, refresca con el mismo query y devuelve el mismo ID con precio nuevo. Repite quitando ese ID. Libera respuestas viejas al final. | Retención por ID cuando existe, fallback válido cuando desaparece. Nunca vuelve el precio, estado ni la geometría viejos. |
| A06 | Durante rutas pendientes, cambia por separado origen, combustible, modo, destino y una preferencia que afecte el cálculo. Entrega errores y éxitos viejos. | Ningún resultado de un contexto anterior contamina tarjeta, ranking, pin, trazo o estado pendiente. Calcula desde la nueva entrada. |
| A07 | En modo ruta prueba sin destino, con desvío dentro del límite, en igualdad exacta y por encima. Incluye error de tramo y error de ruta directa. | Resumen fiel al contrato, elegibilidad correcta y Maps siempre apunta a la estación, incluso con destino final configurado. |
| A08 | Prueba GPS denegado con `simctl privacy` si el runtime soporta el servicio. Repite sin fix, con error y con ubicación tardía después de elegir zona manual. Simula estados no inducibles con el seam. | Zona manual identificable, espera se limpia al fallar, la zona manual más reciente prevalece y las cinco salidas funcionan cuando hay resultados válidos. Distingue permiso real de estado simulado. |
| A09 | Arranca con caché vencida, fuerza error con caché válida para el query y caduca mientras una ruta está pendiente. | Invoca la acción de navegación y verifica destino estático. Precio/ahorro usan «—», comparación y trazos caducados no reaparecen, y la UI conserva selección válida cuando procede. |
| A10 | Prueba cero estaciones, una, todas filtradas por membresía y cambio de filtro con una selección vigente. | Fallback coherente, cero crash, cero pin fantasma o acción a estación retirada. |
| A11 | Selecciona B y abre navegación desde la fila de A. En Guardadas prueba navegación y «Buscar en esta zona». | Cada CTA directo conserva el destino de su fila. La tarjeta sigue usando la selección efectiva y Guardadas mantiene su flujo existente. |
| A12 | Compara baseline y candidato con mismas dimensiones, contenido, tema y tamaño de texto. Pasa por buscar, GPS manual, mapa/lista y tabs. | Tarjeta, paleta, tipografía, espaciado, controles y jerarquía originales. Solo cambian selección, contenido y estados esperados. |
| A13 | Con el adaptador real de Maps, elige una estación distinta a la primera y toca «Navegar» en la tarjeta. Repite con GPS denegado para FuelPilot. | Apple Maps abre el destino esperado. Si el runtime impide observar Maps, registra el bloqueo exacto y conserva la comprobación separada del payload. No des por aprobado el handoff externo con un spy. |

## Comprobar que las pruebas detectan roturas

En una copia temporal del candidato, aplica una mutación por vez, compila y corre el caso relevante. Restaura cada cambio antes del siguiente. Una mutación debe fallar por una aserción funcional. Si sobrevive, fortalece la prueba o registra la brecha.

1. Cambia el CTA de tarjeta para navegar a la primera estación o al destino final. A01/A03/A07 deben detectar coordenadas incorrectas.
2. Deja la identidad de B pero lee el precio de A. A01/A05 deben fallar por precio.
3. Impide el cálculo fuera de las ternas. A02 debe fallar tras liberar el proveedor.
4. Conserva el trazo anterior o pinta ambos pines como seleccionados. A01/A02 deben fallar en geometría o resaltado.
5. Permite publicar una ruta de contexto viejo o su mensaje de error tardío. A04/A06/A09 deben fallar con el orden controlado.
6. Exige GPS para elegir o navegar. A08 debe fallar usando zona manual con datos.
7. Permite que el ranking reemplace la elección explícita al terminar. A02/A04 deben fallar tras completar el ranking.

Comprueba adicionalmente que la configuración normal usa el proveedor y adaptador reales, que una variante de datos desconocida sigue pasando, que las aserciones leen estado renderizado cuando corresponde y que el éxito no depende de sleeps fijos, de tolerar errores, ni de valores esperados calculados por la misma función bajo prueba. Corre el candidato sin mutaciones de nuevo al final.

## Veredicto y evidencia

Entrega una tabla por caso con esperado, observado, entorno, estado y referencia a evidencia. Separa **Aprobado**, **Falló** y **No verificado**. Para cada fallo incluye gravedad, ruta/función, datos y secuencia exacta, concurrencia si aplica, y repro mínimo. Adjunta build log, xcresult, capturas y evidencia del handoff sin credenciales. Informa mutaciones que la suite detectó y las que sobrevivieron.

El cierre completo exige build e instalación en simulador, recorrido desde lista y pin, coherencia de las cinco salidas, degradación sin GPS, protección frente a carreras y apertura externa observada. Si el entorno impide observar una parte, declara el resultado parcial y explica qué evidencia falta. El build y `swift test` por sí solos no cubren la UI ni Apple Maps.
