# FuelPilot · Validación en iPhone físico

## Entorno y evidencia

7 de diciembre de 2026, Canberra. iPhone 15 Pro Max con iOS 27.3, conectado y emparejado, Developer Mode activo. Candidato Debug 0.2.1 (2), sobre main en b355cf1 más el diff local de UX-22. Se reutilizó la instalación del candidato del turno anterior. La firma de la app pasó codesign --verify --strict. El runner XCTest falló en build-for-testing por el perfil de com.gustavogonzalez.fuelpilot.uitests.xctrunner. La aplicación arrancó directamente mediante devicectl.

La sesión Debug usó el fixture LAN, su configuración de nombre largo y una suite temporal de preferencias dedicada. Se precargaron el origen y destino sintéticos para comprobar conectividad sin cambiar permisos. El fixture recibió una solicitud U91 a las 13:27:11 AEDT. El plist de esa suite en el iPhone contiene siete estaciones del fixture, consulta vigente, entre ellas Valley Fuel Service Centre · Kings Highway Eastbound a 199 ¢/L y Quick Stop a 215 ¢/L. Los datos se verificaron desde el almacenamiento del dispositivo.

- [Registro de arranque](/tmp/fuelpilot-physical.lycnv5zJ/launch.log)
- [Consulta al fixture](/tmp/fuelpilot-physical.lycnv5zJ/fixture-requests.json)
- [Precios leídos de las preferencias aisladas del iPhone](/tmp/fuelpilot-physical.lycnv5zJ/device-snapshot.json)

## Casos

| Caso | Estado | Evidencia |
|---|---|---|
| Firma, arranque y alcance del fixture | Confirmado | Firma de la app válida. Arranque directo, consulta U91 y snapshot aislado persistido. El runner carece de perfil. |
| Selección en mapa y corredor, indicaciones en Maps y continuación | Bloqueado | La ventana de Duplicación del iPhone pide Touch ID en el Mac. Las métricas de selección y los dos destinos de Maps requieren observar la pantalla. |
| Ubicación nativa | Bloqueado | Falta acceso a la interfaz y a los diálogos del sistema. La ubicación usada para la prueba de conectividad es simulada. |
| Texto máximo y VoiceOver | Bloqueado | Falta acceso a la interfaz. Existe un precio para la estación de nombre largo en la suite de prueba. |
| Avisos y permisos nativos | Bloqueado | Falta acceso a Ajustes, al banner y al Centro de notificaciones. |
| Viaje activo sin conexión | Bloqueado | Requiere elegir primero una parada y verificar la restauración de la interfaz. |
| Release con App Attest y FuelCheck | Bloqueado | La configuración Release del proyecto declara App Attest de producción, con URL de servicio vacía. La URL LAN comprobada pertenece a Debug. |

No se cambiaron permisos de ubicación, notificaciones, VoiceOver ni tamaño de texto en el dispositivo. El [informe de simulador](UX-22.md) conserva por separado la evidencia de selección, apertura y retorno de Maps, restauración sin servicio y enlace de avisos.

## Reanudación con Duplicación del iPhone

El iPhone 15 Pro Max seguía en iOS 27.3, conectado por LAN y con Developer Mode activo. Se conservó el binario Debug 0.2.1 (2) ya instalado. Se repitió la comprobación de firma de la app y se ejecutó build-for-testing. El runner volvió a quedar bloqueado por su perfil de desarrollo. Se usó devicectl para iniciar la app directamente, apuntando al fixture LAN en el puerto 18775 y a la suite de preferencias aislada. No se concedieron permisos ni se cambiaron preferencias de accesibilidad para esta reanudación.

| Caso observado | Estado | Evidencia en el iPhone |
|---|---|---|
| Wi-Fi, firma y arranque directo | Confirmado | CoreDevice informó dispositivo conectado, emparejado, transporte localNetwork y Developer Mode activo. El candidato arrancó y el fixture recibió una consulta U91 a las 13:36:43 AEDT. |
| Viaje de prueba existente | Confirmado | Duplicación mostró Valley Fuel Service Centre · Kings Highway Eastbound, 199.0 ¢/L U91, consulta 13:32 y el botón Continuar a Hotel Queanbeyan de prueba. El registro aislado conserva AUD 79.76, 1 km y 120 s de desvío para esa selección. |
| Destino final en Apple Maps | Confirmado | Al abrir la tarjeta de Maps del iPhone se vio Hotel Queanbeyan de prueba como destino, el icono de automóvil seleccionado y una vista previa de 19 min. Se volvió a FuelPilot con el selector de apps y se observó el mismo viaje. La vista de Maps correspondía al viaje de prueba ya abierto. |
| Cambio de parada por pin y corredor, y destino de estación dentro de Maps | Bloqueado | Se finalizó el viaje ficticio anterior y se preparó otra comparación. La ventana duplicada comenzó a devolver noWindowsAvailable al intentar tocar la comparación. |
| Zona manual en el arranque del fixture | Confirmado | Antes de usar coordenadas precargadas, Mi ruta mostraba Elegir origen y Usar GPS, y Elegir origen abrió Buscar zona. |
| Solicitud, denegación, aproximación, recuperación y fallo de GPS | Bloqueado | Requieren observar y operar los diálogos y Ajustes del iPhone. |
| Texto máximo y VoiceOver | Bloqueado | El nombre largo se leyó en la pantalla a tamaño normal. VoiceOver estaba desactivado. |
| Permisos y enlaces nativos de avisos | Bloqueado | Falta la interacción con Ajustes y el Centro de notificaciones. |
| Viaje activo sin servicio | Bloqueado | Se observó el viaje existente después de relanzar, con el servicio disponible. Falta repetir la restauración con el endpoint inaccesible. |
| Release y producción | Bloqueado | La configuración Release conserva App Attest de producción y carece de URL de servicio. |

Las capturas observadas de FuelPilot y de Maps están en el registro de Duplicación de este chat. No se exportó la captura completa de Maps porque incluía la posición actual en el mapa. Los registros del [runner](/tmp/fuelpilot-physical.lycnv5zJ/runner-signing-current.log), del [fixture](/tmp/fuelpilot-physical.lycnv5zJ/current-fixture-requests.json) y del [viaje aislado](/tmp/fuelpilot-physical.lycnv5zJ/journey-on-device.json) complementan las observaciones.

## Verificación posterior a la selección en Paradas

Se observó en la pantalla física **Valley Fuel Service Centre · Kings Highway Eastbound**, **199.0 ¢/L U91**, **AUD 79.76** y **2 min frente a la ruta directa**. El viaje activo conservaba **Fixture Final Destination**. En la tarjeta de Apple Maps se vio el destino de la estación Valley Fuel, el modo automóvil y la vista previa de **1 h 26 min**, con indicaciones hasta la vía más cercana al punto del fixture. No se inició conducción. Los minutos de Apple Maps corresponden al trayecto real desde su origen. Los 2 min de FuelPilot corresponden al desvío sintético del fixture.

Se relanzó la misma compilación apuntando el servicio de precios al endpoint inaccesible 127.0.0.1:1. En la pantalla se observaron la misma parada, el precio registrado y su fecha de consulta (13:45 AEDT), el destino final y «Continuar a Fixture Final Destination», junto con «Sin precios actualizados» y «Sin conexión con los precios». La red del dispositivo permaneció disponible para Apple Maps. [Viaje conservado tras el relanzamiento sin servicio](/tmp/fuelpilot-physical.lycnv5zJ/journey-restored-without-price-service.json)

### Resultado tras la señal del usuario

Al tocar «Continuar a Fixture Final Destination» desde el viaje restaurado, Apple Maps mostró **Fixture Final Destination** en el campo de destino, con **automóvil** seleccionado y una vista previa de **18 min / 13 km**. Se mantuvo la prueba estacionada. FuelPilot tenía el servicio de precios inaccesible y Apple Maps conservaba su conexión. Las vistas observadas de ambos destinos están en el registro visual de este chat. Se omitió exportar el mapa completo con la posición real.

| Caso | Estado final | Evidencia |
|---|---|---|
| Parada → Maps → FuelPilot → destino final | Confirmado | El registro del iPhone, la pantalla de Paradas y la vista nativa de Maps coinciden en la parada Valley Fuel. Tras regresar, el viaje quedó activo y Continuar abrió el destino final correcto en conducción. |
| Cambio por pin y por corredor | Bloqueado | Se verificaron las cifras de Valley Fuel en Paradas. El control de Duplicación siguió devolviendo noWindowsAvailable en las acciones de toque, por lo que no pude observar los dos cambios de estación. |
| Restauración sin servicio de precios | Confirmado | Mismo viaje tras reiniciar, fecha de consulta visible y mensaje de precios sin actualizar. El botón Continuar abrió Maps. La conectividad de Apple Maps se mantuvo. |
| Ubicación, texto máximo, VoiceOver y avisos | Bloqueado | Se vio la salida manual y el nombre largo a tamaño normal. Las pruebas adicionales requieren interacción con los controles y diálogos del sistema. |
| Release y producción | Bloqueado | Falta una configuración de servicio de producción disponible y autorizada. |

## Selección por pin en la sesión aislada

En el iPhone 15 Pro Max, se seleccionó **Quick Stop** desde su pin partiendo de **Valley Fuel**. El check se movió al pin nuevo y el panel pasó a **215.0 ¢/L, U91, AUD 86.00 y 0 min frente a la ruta directa**. Tras tocar el botón de navegación, Apple Maps mostró **Quick Stop** como destino con automóvil seleccionado y una vista previa de **47 min / 33 km**. No se inició la guía. Esa duración corresponde al recorrido de Apple Maps, independiente del desvío del fixture.

Al volver desde Maps, **Viaje activo** conservaba **Quick Stop** y el destino final. El panel **Paradas** ubicado debajo volvió a marcar **Valley Fuel**. El cambio por fila a Long Interchange y su entrega a Maps siguen pendientes. Duplicación volvió a fallar con `noWindowsAvailable` al intentar bajar al corredor.

## Selección por fila del corredor

En la misma sesión aislada del iPhone 15 Pro Max, la fila de **Long Interchange** quedó marcada con el check y mostró **150.0 ¢/L U91**, **AUD 60.12**, **≈ 11 min frente a la ruta directa** y **Fuera de tu límite**. «Ver decisión» abrió el panel de Long Interchange con las mismas cifras y el aviso **«Supera tu límite de 10 min de desvío»**.

Al pulsar «Abrir en Apple Maps», la tarjeta nativa mostró **Long Interchange** como destino, el modo automóvil seleccionado y una vista previa de **42 min / 43 km**. No se inició la guía. El tiempo real de Maps corresponde a su propio origen y el desvío de FuelPilot al fixture. Con esto quedan confirmadas en el dispositivo físico tanto la selección por pin de Quick Stop como la selección por fila de Long Interchange y sus respectivas entregas a Maps. Sigue abierta la discrepancia observada al volver desde Maps con Quick Stop en Viaje activo y Valley Fuel marcado en Paradas.

## Corrección de selección del viaje activo

Se compiló y firmó Debug sobre `4bb1baa` con el arreglo local de selección. La app se instaló directamente mediante `devicectl`, conservando el contenedor y usando preferencias aisladas para la prueba. No se usó el runner físico.

- **Relaunch físico con servicio de precios inaccesible:** el viaje de prueba guardado en **Long Interchange** apareció tanto en Viaje activo como en Paradas. El precio **150.0 ¢/L U91** se identificó como último conocido, con su fecha original. Paradas indicó «Sin precio vigente · total no disponible». El botón conservó **Fixture Final Destination**.
- **Relaunch físico con fixture disponible:** Long Interchange siguió en ambos paneles después de cargar precios y recalcular, con **150.0 ¢/L U91**, **AUD 60.12**, **≈ 11 min de desvío** y el aviso de límite de **10 min**. El viaje conservó el destino final.
- **Pendiente en el binario corregido:** repetir la entrega nativa a Maps desde el pin de Quick Stop y comprobar el regreso en el mismo proceso. Duplicación devolvió `noWindowsAvailable` al intentar interactuar con los controles tras la instalación. Tampoco se comprobó la pulsación física de Continuar durante la sesión sin servicio. Las aperturas nativas descritas en las secciones anteriores son del binario anterior.
- **Simulador:** la regresión independiente sobre `4bb1baa` mostró Valley Fuel después de relanzar el viaje de Quick Stop y falló en esa comparación. En el candidato corregido pasó el flujo de pin, regreso a primer plano con adaptador de Maps, actualización de precio, desaparición de la estación, restauración sin servicio y continuación al destino. También pasaron los flujos existentes de fila fuera de límite, viaje sin servicio y búsqueda de una parada de reemplazo. [Regresión antes del arreglo](/tmp/fuelpilot-active-selection/red-final/baseline.log) · [Pruebas del candidato](/tmp/fuelpilot-active-selection/green.log)

La compilación Debug final también se firmó, instaló y abrió en el dispositivo. En esa compilación se observó Valley Fuel como recomendación inicial y el cambio a Quick Stop mediante su pin. La última tanda de simulador ejecutó cuatro casos en una sola compilación, todos verdes. Incluyó volver a seleccionar la parada guardada mientras faltaba de los resultados, relanzar sin origen ni servicio y confirmar Long Interchange desde la fila mientras Quick Stop seguía en Viaje activo. [Tanda final de XCTest](/tmp/fuelpilot-active-selection/final.log)

### Regreso de Apple Maps confirmado en el binario final

En el iPhone 15 Pro Max, el pin cambió la selección de Valley Fuel a Quick Stop. Apple Maps abrió **Quick Stop** con automóvil seleccionado y una vista previa de **47 min / 35 km**, sin iniciar la guía. Al regresar por «FuelPilot» en el mismo proceso, **Viaje activo y Paradas mostraron Quick Stop**, el botón conservó **Fixture Final Destination** y Paradas mostró **215.0 ¢/L U91**, **AUD 86.00** y **0 min de desvío**. La hora de consulta cambió de **14:19 a 14:24 AEDT** sin sustituir la parada. Queda cerrada la discrepancia física entre los dos paneles. Los indicadores del pin y la fila después del regreso se verificaron en XCTest. Duplicación devolvió `noWindowsAvailable` al intentar desplazarse para verlos físicamente después del regreso.
