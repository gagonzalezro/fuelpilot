# FuelPilot iOS · Comparación de estaciones y rutas guardadas

## Decisiones de arquitectura

La recomendación automática, la estación elegida y la estación de referencia más rápida cumplen funciones distintas. Mantener el cálculo de coste de FuelPilot y distinguir las dos bases de comparación en la interfaz. Guardar itinerarios en el dispositivo mediante un almacén versionado independiente del historial de aperturas de Apple Maps. El backend y sus contratos quedan fuera del cambio.

## Seleccionar y comparar una estación

- Al tocar **Seleccionar**, expandir un detalle accesible junto a la estación elegida. Mostrar su nombre, coste total estimado, litros y distancia y tiempo de desplazamiento. El botón de un pin puede activar el mismo detalle. Mantener visible la recomendación principal en **En mi ruta**. El botón de navegación de cada detalle abre su propia estación.
- Comparar contra la recomendación automática ya resuelta para el mismo origen, destino, combustible, vehículo y snapshot. Usar `coste recomendado − coste seleccionado` al céntimo de AUD. Un resultado positivo se presenta como «Ahorras A$… frente a [recomendada]», uno negativo como «Cuesta A$… más que [recomendada]» y cero como «Mismo coste». Si es la misma estación, indicar «Es la recomendada». Mostrar, cuando exista una referencia distinta de menor tiempo, el ahorro o sobrecoste frente a ella en una línea secundaria claramente identificada. El resultado de una estación elegida a mano puede mejorar la recomendación entre las evaluadas, sin modificar el conjunto ni la tarjeta automática.
- Reutilizar la ruta calculada cuando exista y calcular bajo demanda la de una elegida fuera de la evaluación automática. Mostrar progreso y estados explícitos para precios vencidos, comparación aún en curso, ausencia de recomendación, ruta no disponible o desvío fuera del máximo. Omitir importes comparativos que carezcan de base válida. Cancelar y rechazar respuestas tardías ante otra selección o un cambio de contexto. Aplicar la comparación tanto en **Cerca de mí** como en **En mi ruta**.

## Historial de búsquedas y rutas favoritas

- En **Mi ruta**, añadir **Búsquedas recientes** y **Rutas favoritas** debajo del itinerario activo. Registrar una búsqueda cuando se solicita explícitamente comparar un itinerario completo, ya sea al elegir un destino, al pulsar **Comparar estaciones en esta ruta** o al abrir un elemento guardado. Si falta una ubicación válida, esperar a que se resuelva para registrar la primera consulta de ese itinerario. Los refrescos, cambios de combustible, reaperturas de pantalla y selección de estaciones por sí solos no crean entradas.
- Guardar destino con nombre y coordenadas y la política de origen. En origen manual guardar nombre y coordenadas elegidas. Para GPS guardar únicamente «Mi ubicación» y resolver una ubicación actual al volver a abrir. El itinerario se restaura con las preferencias de vehículo y combustible activas y consulta precios nuevamente. Las entradas nunca contienen precios, resultados previos, muestras GPS ni polilíneas. No extrapolar que el trayecto se hizo.
- Mantener las 25 búsquedas más recientes ordenadas por última búsqueda. Una repetición del mismo itinerario lo mueve arriba y actualiza su fecha. Usar coordenadas equivalentes a cinco decimales y política de origen como identidad, con dirección del trayecto distinguible. Favoritos independientes, se guardan mediante la acción explícita **Guardar ruta** en el itinerario activo o en una fila reciente. Permitir quitar favoritos desde su fila y eliminar una búsqueda del historial sin borrar un favorito. Evitar duplicados y confirmar el guardado en pantalla.
- Usar datos Codable versionados en persistencia local, reutilizando el patrón del proyecto para el almacén. Un fallo de lectura o escritura debe ser visible, preservar los datos previos y no bloquear el cálculo de estaciones. Conservar los favoritos e historial al relanzar la aplicación. Mantener las estaciones guardadas y el historial de Apple Maps con su contrato actual.

## Aceptación y entrega

- Verificar signo, empate y recomendación idéntica, también con una estación calculada a demanda. Cambiar de selección o contexto durante una respuesta demorada y comprobar que solo se muestra la comparación vigente.
- Verificar creación explícita, deduplicación, relanzamiento, reapertura con precios actuales, independencia entre favoritos e historial y comportamiento con origen manual y GPS. Probar sin depender de una ubicación personal ni de servicios externos.
- Desarrollo y QA aportan sus propias pruebas. La auditoría del arquitecto aplica al candidato congelado tras ambas entregas.

## Plan de entrega

1. Conectar el detalle de fila al store de selección y al resultado de la evaluación automática. Validar el delta de costes y las transiciones mientras se calculan rutas.
2. Incorporar el almacén local de itinerarios y las acciones de «Mi ruta». Reutilizar la resolución de ubicación y la consulta de precios al reabrir. Verificar los flujos de guardado y relanzamiento.
3. Congelar el candidato tras las pruebas de desarrollo. QA valida los dos flujos y registra las condiciones de cada ejecución. El arquitecto prueba el candidato con casos propios y verifica una compilación iOS Release.
