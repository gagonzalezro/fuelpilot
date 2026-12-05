# FuelPilot iOS · Mayor ahorro en mi ruta

## Objetivo

Al elegir salida, destino y combustible en el modo **Ruta**, el conductor ve qué estación evaluada ofrece el menor coste estimado de repostar, incluido el combustible del desvío. Puede ver el ahorro estimado, la estación de referencia, los kilómetros y minutos adicionales, y abrir la parada en Apple Maps.

## Búsqueda y cálculo

1. Calcular la ruta directa con MapKit y usar su geometría completa entre salida y destino. Buscar estaciones con el combustible elegido dentro de un corredor de 2 km a cada lado de la ruta. La distancia se mide contra los segmentos de la ruta. La búsqueda cubre el trayecto dentro de la cobertura disponible de FuelCheck, incluidas las paradas a más de 50 km de la salida. Las estaciones solo para socios siguen la preferencia actual.
2. Obtener las estaciones mediante un snapshot autenticado por combustible. Reutilizar la descarga y validación que ya hace el backend. El nuevo intercambio de precios solo requiere el combustible. La app mantiene la geometría y el destino en el dispositivo para filtrar. Conservar la API de estaciones cercanas y sus límites actuales para sus consumidores.
3. Evaluar automáticamente como máximo ocho estaciones con MapKit. Incluir hasta las cuatro de menor precio por litro y hasta las cuatro de menor distancia a la ruta, sin duplicados. Completar los cupos libres con las siguientes estaciones más próximas a la ruta. Resolver empates de preselección por ID de estación. El límite y el corredor son decisiones de esta primera versión para acotar las llamadas de MapKit. Una estación seleccionada manualmente puede calcular su ruta sin entrar en ese ranking.
4. Para cada candidata calcular salida → estación → destino. El desvío de distancia y tiempo es la diferencia frente a la ruta directa, con mínimo cero. Reutilizar `FuelCost` para sumar el importe de la carga y el coste estimado del combustible de los kilómetros adicionales. Excluir de la recomendación las rutas fallidas y los desvíos que superen el máximo configurado. Un desvío igual al máximo es válido.
5. Recomendar la opción válida con menor coste total estimado. Comparar costes al céntimo de AUD. Desempatar por minutos extra, luego distancia extra y finalmente ID. Usar como referencia la estación válida más rápida del mismo conjunto evaluado, con desempate por coste, distancia e ID. Mostrar ahorro como el coste de referencia menos el coste recomendado. Con una única opción válida, identificarla como tal y omitir el importe de ahorro. Si la mejor opción empata en coste con la referencia, indicar que no se encontró ahorro adicional.

## Comportamiento en pantalla

- En Ruta, mantener visible la recomendación principal aunque el conductor seleccione otra estación en la lista o el mapa. Permitir abrir directamente la parada recomendada en Apple Maps con el flujo existente. Identificar la recomendación como la mejor **entre las estaciones evaluadas** y mostrar el número evaluado, especialmente ante fallos parciales.
- Mientras se calcula, indicar el progreso. Sin destino, con precios caducados, sin ruta válida o fuera de cobertura, mostrar el estado correspondiente y omitir la recomendación y el ahorro. Cancelar y descartar resultados pendientes si cambia la salida, el destino, el combustible o las preferencias relevantes. El ahorro previo deja de mostrarse al cambiar de contexto.
- Mantener el comportamiento del modo Cerca, las estaciones guardadas y el historial. Si la navegación registra una recomendación en modo Ruta, usar la ganadora y referencia de esta especificación. No cambiar el contrato del historial.

## Alcance de la estimación

Las cifras utilizan los litros previstos, el consumo configurado y el precio de cada estación. El tiempo actúa como límite del desvío. La estimación no incorpora peajes, descuentos ni coste monetario del tiempo. El resultado depende de la cobertura y vigencia de FuelCheck y de las rutas que devuelva MapKit.
