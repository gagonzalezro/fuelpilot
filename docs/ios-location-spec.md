# FuelPilot iOS · Ubicación actual y origen de la búsqueda

## Problema

La aplicación arranca con Canberra Civic como origen y consulta precios antes de resolver la ubicación del dispositivo. El estado que permite aplicar un resultado de Core Location solo se activa con «Usar GPS». Por eso, incluso con permiso concedido, la primera lista y el origen de la ruta pueden seguir siendo Canberra.

## Comportamiento requerido

1. Al abrir la app en primer plano, resolver la ubicación actual automáticamente. Con permiso concedido, pedir una ubicación a Core Location. Si iOS aún no tiene una decisión, solicitar permiso **al usar la app** y continuar al concederlo. Mostrar «Obteniendo ubicación…» mientras se resuelve. La primera consulta de estaciones y la primera ruta deben esperar un origen válido. Canberra queda disponible si el usuario la elige como cualquier otra zona.
2. Representar el origen como ausente, detectado por el dispositivo o elegido manualmente. El mismo origen alimenta la consulta **Cerca**, el inicio de **En mi ruta**, el indicador del mapa y la etiqueta visible. El mapa puede abrir con una vista general mientras no hay origen. Una ubicación aproximada autorizada se puede usar y debe identificarse como aproximada.
3. Validar coordenadas, precisión horizontal no negativa y antigüedad de la ubicación. Aceptar como reciente una muestra de los últimos 60 segundos y tolerar hasta 5 segundos de desfase hacia el futuro. Una muestra inválida no termina con éxito la búsqueda. Limitar a 15 segundos la espera de un resultado una vez concedido el permiso. Si falla, mostrar el estado y ofrecer reintentar con «Usar GPS» o elegir «Buscar zona».
4. Si el permiso está denegado, restringido o la ubicación del sistema está desactivada, ofrecer «Buscar zona». Cuando corresponda, ofrecer «Abrir Ajustes» como acción explícita. La búsqueda manual tiene que funcionar sin coordenadas previas. Conservar esa elección durante la sesión, incluso al volver de segundo plano. «Usar GPS» vuelve a pedir la ubicación y cambia el origen únicamente al recibir una muestra válida. Un fallo del GPS conserva el origen manual si lo había.
5. Si el usuario elige manualmente una zona mientras espera el GPS, esa elección invalida la petición anterior. Una respuesta tardía, un error o un cambio de autorización de esa petición no puede mover el mapa ni disparar una nueva búsqueda basada en esa ubicación. Al volver a primer plano en modo automático o tras volver de Ajustes con permiso concedido, resolver la ubicación si falta o ya no es reciente. Una revocación de permisos invalida un origen GPS activo y descarta sus resultados.
6. Usar lecturas de ubicación en primer plano según se necesiten. Cerrar la toma de ubicación al resolver, al cancelar o al vencer el tiempo. Conservar el contrato del backend. **Cerca** usa las coordenadas del origen activo para buscar estaciones y **En mi ruta** sigue descargando los precios solo por tipo de combustible. La geometría y el origen de la ruta se calculan en MapKit. Persistencia de preferencias, favoritos e historial mantienen su comportamiento.

## Verificación y entrega

- En el arranque con permiso concedido, la primera consulta de precios debe contener el origen simulado por Core Location. Sin origen válido, los cambios de pestaña, combustible o destino no deben provocar una consulta de estaciones ni calcular una ruta.
- Verificar permisos, espera acotada, elección manual, cancelación de respuestas tardías y retorno desde Ajustes. Verificar que la geometría de ruta y la búsqueda cercana usan el mismo origen visible.
- Terra implementa y crea sus pruebas de desarrollo. Sol audita el candidato entregado con sus propios casos, datos y pruebas. Las evidencias de iOS Simulator y de un dispositivo físico se registran por separado.
