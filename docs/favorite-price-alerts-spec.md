# Alertas de precio para estaciones guardadas

Desde **Guardadas** en iOS, el conductor puede pedir un aviso cuando una estación venda un combustible por debajo de su precio objetivo o al mismo precio. Ejemplo: «Avísame cuando E10 en esta estación esté a 175,0 c/L o menos».

## Primera versión

- En cada estación guardada, ofrecer crear, editar y eliminar alertas. Una regla por ID de estación y tipo de combustible. El selector propone el combustible del perfil al crear la regla. Los cambios posteriores del perfil respetan el combustible de cada regla.
- Aceptar precios positivos con hasta un decimal en c/L. Admitir coma o punto decimal. Guardar y comparar en décimas de centavo mediante enteros, conservando la precisión de FuelCheck.
- Guardar las reglas y su estado en el dispositivo. Al quitar una estación de Guardadas, eliminar sus reglas. Editar el objetivo crea un nuevo ciclo de evaluación.
- Pedir permiso de notificaciones al activar la primera alerta. Si iOS lo deniega, conservar la regla e indicar que puede consultar su estado en Guardadas y activar avisos en Ajustes.
- Consultar por la ubicación guardada de la estación con el cliente autenticado de FuelPilot. Comprobar que la respuesta corresponde exactamente a la estación y el combustible. Funciona con el GPS desactivado. Agrupar consultas cuando una misma respuesta sirve para varias reglas.
- Consultar al guardar una regla, al volver a primer plano y con «Revisar precios» en Guardadas. Solicitar también revisiones oportunistas con BGAppRefreshTask mientras existan reglas. Mostrar «Las revisiones en segundo plano dependen de iOS» y la hora del último precio válido. [Apple BackgroundTasks](https://developer.apple.com/documentation/backgroundtasks/choosing-background-strategies-for-your-app).
- Mostrar estación, combustible y precio observado en el aviso. Al tocarlo, abrir Guardadas. Esta versión usa notificaciones locales. Si el piloto requiere monitorización independiente de la actividad de la app, la siguiente versión necesitará un planificador del lado servidor, suscripciones persistentes y APNs.

## Cuándo avisar

Una primera observación válida que cumpla el objetivo puede avisar. Después, avisar una sola vez mientras el precio siga en o por debajo del objetivo. Un precio válido estrictamente superior rearma la regla. Persistir ese estado tras reiniciar. Si el envío falla o el permiso está denegado, mantener visible el precio observado y permitir intentar el aviso en una revisión posterior con precio vigente. Coordinar las revisiones concurrentes y usar identificadores de notificación estables para evitar duplicados.

Una respuesta vencida según el contrato de snapshots, incompleta, de otra estación u otro combustible, fallida o anterior al último dato procesado deja intacto el ciclo de aviso. Una respuesta pendiente de una regla eliminada o reemplazada se descarta. Las consultas usan la autenticación existente y sus tiempos límite.

## Contrato de evaluación

Añadir `PriceAlertEvaluator.swift` al módulo SwiftPM `FuelMath` y al destino iOS. Compartir el evaluador con la app. El valor `PriceAlertState` es Codable, Equatable y tiene un inicializador vacío público. Interfaz pública:

```swift
PriceAlertEvaluator.evaluate(
    targetTenths: Int,
    observedTenths: Int?,
    observedAt: Date,
    isFresh: Bool,
    state: PriceAlertState
) -> (shouldNotify: Bool, nextState: PriceAlertState)
```

La observación ya está restringida a la estación y combustible de la regla. Un valor ausente, no positivo, vencido u observado antes de la última observación procesada devuelve el estado original. Una observación válida actualiza la hora. Cuando `shouldNotify` es verdadero, `nextState` representa el estado posterior a una programación aceptada. El orquestador confirma ese estado solo después de que iOS acepte la programación. Si se deniega o falla la programación, debe preservar la posibilidad de avisar en una revisión posterior. Restaurar el estado al relanzar.

## Aceptación de la entrega

El flujo completo parte de Guardadas, conserva reglas configuradas tras relanzar, muestra actividad sin permiso de notificaciones, y emite avisos locales cuando el dato válido cumple el objetivo. La integración debe compilar en el esquema iOS, y el evaluador debe ejecutarse con SwiftPM. Documentar la diferencia entre una ejecución de fondo simulada y la entrega observada en un iPhone físico. La web y CarPlay quedan fuera de esta versión.
