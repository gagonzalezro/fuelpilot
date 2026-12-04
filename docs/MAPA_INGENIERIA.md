# FuelPilot · mapa de ingeniería

**Revisión:** 16 de noviembre de 2026. Basado en el árbol de trabajo local, incluidos cambios sin commit. Es una descripción del código observado, no una certificación de producción. Los diagramas usan Mermaid; un visor compatible los representa gráficamente.

**Leyenda:** «implementado» significa que existe código; «verificado» indica una prueba o evidencia concreta; «no confirmado» indica que no se ha demostrado en esta revisión. Las flechas describen comunicaciones o transformaciones, no implican que todos los servicios estén desplegados.

## 1. Contexto y arquitectura

### 1.1 Contexto del sistema

```mermaid
flowchart LR
    U["Persona conductora"] --> I["FuelPilot iOS<br/>SwiftUI"]
    U --> W["FuelPilot web<br/>PWA"]
    I -->|"Precios: API autorizada"| B["Servicio FuelPilot<br/>Node"]
    W -->|"Precios y rutas: API"| B
    B -->|"Snapshot estatal, sin GPS"| F["FuelCheck NSW / ACT"]
    B -->|"Rutas web: coordenadas"| O["OSRM / OpenStreetMap"]
    I -->|"Búsqueda de lugares y rutas"| M["Apple MapKit"]
    I -->|"Abrir estación"| A["Apple Maps"]
    W -->|"Enlace a estación"| A
    I -. "App Attest: dispositivo compatible" .-> AT["Apple App Attest"]
```

**Limitación decisiva:** la PWA no implementa App Attest ni otro mecanismo de autorización compatible con la API privada de producción. Su interfaz está implementada, pero el acceso funcional a precios y rutas mediante el servidor protegido **no está resuelto**. La excepción de desarrollo es específica y no es una solución de producción para la web. Fuentes: [README](../README.md), [autorización](../backend/auth.ts), [cliente web](../app.js).

### 1.2 Contenedores y componentes

```mermaid
flowchart TB
    subgraph IOS["iOS · iPhone"]
      UI["ContentView · SwiftUI"] --> STORE["FuelPilotStore<br/>estado, selección y orquestación"]
      STORE --> FM["FuelMath<br/>coste y vigencia"]
      STORE --> MK["MapKit / MKDirections"]
      STORE --> AC["AppAttestationClient"]
      STORE --> UD["UserDefaults"]
      AC --> KC["Keychain · identificador de clave"]
    end
    subgraph WEB["Navegador"]
      WUI["HTML / CSS / Leaflet"] --> WA["app.js · estado y orquestación"]
      WA --> DM["domain.js · cálculo"]
      WA --> LS["localStorage"]
      SW["Service Worker · assets"]
    end
    subgraph NODE["Servidor Node"]
      H["handler · API + Zod"] --> AUTH["App Attest / autorización"]
      H --> FS["Servicio FuelCheck<br/>normalización + caché"]
      H --> RS["Servicio de rutas OSRM<br/>cola + caché"]
      AUTH --> DB[("SQLite · claves, contadores y retos")]
    end
    AC --> H
    WA --> H
    FS --> FC["FuelCheck"]
    RS --> OS["OSRM"]
```

El cálculo está implementado por separado en Swift y JavaScript; no es una librería compartida entre plataformas. La API entrega estaciones, no un ranking calculado por servidor. Fuentes: [modelos iOS](../FuelPilotIOS/FuelPilotIOS/FuelPilotModels.swift), [FuelMath](../FuelPilotIOS/FuelPilotIOS/FuelMath.swift), [dominio web](../domain.js), [API](../backend/handler.ts).

## 2. Flujo de datos y motor de cálculo

### 2.1 De FuelCheck a la recomendación

```mermaid
flowchart TD
    F["FuelCheck: estaciones + precios"] --> S["Backend conserva snapshot estatal en memoria<br/>y fecha real de obtención"]
    Q["Consulta: coordenadas, radio, combustible"] --> V["Validación Zod"]
    S --> N["Normalizar: unir por código de estación;<br/>último precio del combustible pedido"]
    V --> N
    N --> X["Excluir registros inválidos,<br/>sin precio o fuera del radio"]
    X --> R["Respuesta: máximo 100 estaciones,<br/>total, fuente, fetchedAt, stale y aviso"]
    R --> FRESH{"¿Snapshot vigente?<br/>Menos de 15 min y no stale"}
    FRESH -->|No| STALE["Sin ranking ni ahorro vigente"]
    FRESH -->|Sí| MEMBER["Excluir estaciones para miembros<br/>si no se habilitó Costco"]
    MEMBER --> C["Candidatos automáticos:<br/>3 más baratas + 3 más cercanas,<br/>sin duplicados"]
    C --> ROUTES["Calcular rutas y coste por candidato"]
    ROUTES --> RANK["Excluir rutas fallidas y<br/>desvíos sobre el límite; ordenar por coste"]
    RANK --> SHOW["Recomendación y comparación<br/>con candidato válido de menor tiempo"]
```

El radio de búsqueda utiliza distancia geográfica, no distancia por carretera. En modo ruta, la búsqueda usa hasta 50 km desde el origen: no explora exhaustivamente todo el corredor. En iOS, seleccionar otra estación visible puede iniciar su cálculo individual, pero no la incorpora al ranking automático. En web, una estación sin ruta evaluada no adquiere automáticamente un cálculo individual al seleccionarla. Fuentes: [FuelCheck](../backend/fuelcheck.ts), [web](../app.js), [iOS](../FuelPilotIOS/FuelPilotIOS/FuelPilotModels.swift).

### 2.2 Modelo conceptual de datos

```mermaid
erDiagram
    SNAPSHOT ||--o{ ESTACION : contiene
    ESTACION ||--o{ PRECIO : "tiene por combustible y fecha"
    PREFERENCIAS ||--|| VEHICULO : describen
    CONSULTA ||--|| PREFERENCIAS : utiliza
    CONSULTA ||--o| DESTINO : incluye
    CONSULTA ||--o{ CANDIDATO : evalua
    ESTACION ||--o{ CANDIDATO : representa
    CANDIDATO ||--o| TRAYECTO : calcula
    TRAYECTO ||--|| COSTE : produce
    CONSULTA ||--o{ ESTACION_GUARDADA : "puede mostrar"
```

Este es un **modelo conceptual**, no un esquema de base de datos: precios y estaciones llegan como snapshot; preferencias y guardadas son locales. El SQLite del servidor corresponde a App Attest, no a un catálogo persistente de estaciones.

### 2.3 Cálculo determinístico

```mermaid
flowchart TD
    P["Precio p en centavos/L"] --> F["Carga = p / 100 × litros"]
    D["Distancia imputada en metros"] --> T["Viaje = distancia / 1000 × consumo L/100 km / 100 × p / 100"]
    P --> T
    F --> TOTAL["Coste total AUD = carga + viaje"]
    T --> TOTAL
    TOTAL --> ORDER["Ordenar candidatos válidos por coste"]
    ORDER --> REF["Referencia = candidato válido de menor tiempo"]
    REF --> SAVE["Ahorro estimado = coste referencia − coste seleccionado"]
```

- **Cerca:** distancia de ida y vuelta al origen. **En ruta:** distancia y tiempo adicionales respecto de la ruta directa, cada uno limitado inferiormente a cero. El candidato que supera el máximo de minutos extra queda fuera del ranking.
- Ejemplo: 40 L a 200 c/L y 10 km imputados con consumo de 8 L/100 km → carga **$80**, viaje **$1,60**, total **$81,60 AUD**. El cálculo valora el combustible del trayecto al precio de la estación elegida; es una aproximación, no el coste histórico del combustible ya en el depósito.
- La referencia es la alternativa válida de **menor tiempo entre las evaluadas**, no necesariamente la estación más cercana ni el precio medio. Una selección manual puede resultar en un ahorro negativo frente a esa referencia.
- El ranking automático no garantiza el óptimo de todas las estaciones: evalúa hasta seis candidatos. No incorpora peajes, descuentos, valor monetario del tiempo, autonomía ni variación real del consumo. OSRM indica que sus rutas web no incluyen tráfico. Las duraciones de MapKit son estimaciones de Apple, no una garantía de viaje.
- El backend admite seis códigos; el selector iOS expone U91, P95, P98 y DL. No se sustituye un combustible por otro.

Fuentes: [dominio web](../domain.js), [cálculo Swift](../FuelPilotIOS/FuelPilotIOS/FuelMath.swift), [orquestación iOS](../FuelPilotIOS/FuelPilotIOS/FuelPilotModels.swift), [rutas](../backend/maps.ts).

## 3. Secuencia, estados y errores

### 3.1 Comparación en iOS

```mermaid
sequenceDiagram
    actor U as Usuario
    participant I as iOS / Store
    participant A as Autorización API
    participant B as Backend
    participant F as FuelCheck
    participant M as MapKit
    U->>I: Elegir origen, combustible y modo
    I->>A: Obtener reto y firmar petición
    A->>B: Verificar autorización
    I->>B: GET /api/stations con parámetros
    alt Snapshot ausente o vencido
        B->>F: Consultar snapshot estatal
        F-->>B: Estaciones y precios
    end
    B-->>I: Estaciones filtradas + fecha y vigencia
    alt Datos vigentes y destino si corresponde
        I->>M: Ruta directa si modo ruta
        loop Hasta seis candidatos automáticos
            I->>M: Origen → estación → origen/destino
            M-->>I: Distancia, duración y geometría
            I->>I: Calcular coste y actualizar estado
        end
        I-->>U: Ranking, referencia y ahorro estimado
    else Sin datos vigentes o sin destino
        I-->>U: Mensaje; sin comparación válida
    end
    U->>I: Seleccionar estación y navegar
    I->>M: Abrir estación en Apple Maps
```

La autorización es una representación simplificada: el registro inicial de una clave es un flujo adicional. En web se solicitan rutas al backend y OSRM; no se usa el cliente App Attest. La navegación abre la **estación**, incluso cuando el cálculo contempla un destino posterior; no se demuestra que Apple Maps reciba automáticamente ese destino final.

### 3.2 Estados observables

```mermaid
stateDiagram-v2
    [*] --> Preparada: origen y preferencias
    Preparada --> Consultando: actualizar
    Consultando --> PreciosVigentes: respuesta válida
    Consultando --> SinServicio: falla sin caché compatible
    Consultando --> PreciosVencidos: falla con caché compatible
    PreciosVigentes --> EsperaDestino: modo ruta sin destino
    PreciosVigentes --> Calculando: comparar candidatos
    EsperaDestino --> Calculando: añadir destino
    Calculando --> Comparacion: una o más rutas válidas
    Calculando --> RutasNoDisponibles: falla de rutas
    PreciosVigentes --> PreciosVencidos: vence snapshot
    Comparacion --> PreciosVencidos: vence snapshot
    PreciosVencidos --> Consultando: actualizar
    SinServicio --> Consultando: reintentar
    RutasNoDisponibles --> Consultando: actualizar
```

Este diagrama resume estados de experiencia, no un enum único de la aplicación. En iOS cada estación tiene además `pending`, `available`, `unavailable` o `exceedsDetourLimit`. Una selección fuera de los candidatos puede tener su propia ruta pendiente o fallida. El GPS puede denegarse y se puede elegir una zona manual; el código parte de Canberra Civic como zona inicial. Una ruta no disponible no impide necesariamente abrir la estación en Maps. Una respuesta anterior se descarta mediante cancelación y controles de generación en iOS; la web usa identificadores de solicitud/cálculo. Fuentes: [iOS](../FuelPilotIOS/FuelPilotIOS/FuelPilotModels.swift), [ubicación](../FuelPilotIOS/FuelPilotIOS/LocationManager.swift), [web](../app.js).

## 4. Seguridad, despliegue y persistencia

### 4.1 Fronteras de confianza y App Attest

```mermaid
sequenceDiagram
    participant I as iOS
    participant A as Apple App Attest
    participant B as API Node
    participant D as SQLite
    Note over I,D: Registro inicial de clave
    I->>B: Solicitar reto de attestation
    B->>D: Guardar reto temporal
    I->>A: Generar y atestar clave
    A-->>I: Attestation
    I->>B: Enviar clave y attestation
    B->>B: Verificar attestation
    B->>D: Registrar clave y consumir reto
    Note over I,D: Cada petición protegida
    I->>B: Solicitar reto de petición
    B->>D: Guardar reto temporal
    I->>A: Firmar método, ruta, query y reto
    A-->>I: Aserción
    I->>B: Solicitud + aserción + reto
    B->>D: Verificar clave, reto y contador creciente
    B-->>I: Respuesta o rechazo
```

Los retos caducan a los cinco minutos y se consumen; el contador protege contra reutilización. El identificador de clave se guarda en Keychain; los secretos FuelCheck permanecen en el servidor. `/api/health` es público; las rutas de datos requieren autorización. Sin configuración compatible, la autorización falla cerrada. La excepción local requiere activación explícita, token y dirección de red privada, y el cliente la incorpora solo en Debug. App Attest verifica integridad/autenticidad de la instalación compatible: no es una cuenta de usuario ni garantiza por sí solo ausencia de abuso. Fuentes: [servidor App Attest](../backend/app-attest.ts), [cliente](../FuelPilotIOS/FuelPilotIOS/AppAttestation.swift), [guardas](../backend/auth.ts), [servidor](../backend/server.ts).

### 4.2 Despliegue previsto

```mermaid
flowchart LR
    PHONE["iPhone · app firmada<br/>URL HTTPS configurada"] --> NODE["Servidor Node · Docker"]
    NODE --> VOL[("Volumen /data<br/>SQLite App Attest")]
    NODE --> SECRETS["Variables de entorno:<br/>credenciales y configuración"]
    NODE --> FC["FuelCheck"]
    NODE --> OSRM["OSRM para web"]
    BROWSER["Navegador"] --> ASSETS["Assets estáticos / PWA"]
    WORKER["Worker Cloudflare opcional"] --> ASSETS
    WORKER -. "API protegida no implementada;<br/>falla cerrada" .-> BROWSER
```

El `Dockerfile` define Node y volumen para SQLite; su existencia no prueba que el servicio esté desplegado. El Worker sirve assets y rechaza las APIs privadas por falta de verificador y persistencia equivalentes. Release requiere equipo Apple con App Attest, configuración del bundle y URL HTTPS; CarPlay propio requiere entitlement y validación. **Despliegue, credenciales propias y operación en producción: no confirmados en esta revisión.** Fuentes: [Dockerfile](../Dockerfile), [Worker](../backend/worker.ts), [README iOS](../FuelPilotIOS/README.md).

### 4.3 Persistencia y caducidad

| Dato | Dónde | Comportamiento y límites |
|---|---|---|
| Preferencias y estaciones guardadas iOS | `UserDefaults` | Persisten localmente; las guardadas son copias, no garantías de precio vigente. |
| Snapshot iOS y contexto de consulta | `UserDefaults` | Se usa como respaldo solo para consulta coincidente y se marca `stale` si falla la actualización. No alimenta recomendaciones vigentes. |
| ID de clave App Attest | Keychain iOS | La clave se gestiona mediante el servicio de Apple; no son credenciales FuelCheck. |
| Preferencias, guardadas y último snapshot web | `localStorage` | Locales al navegador; si falla una consulta coincidente, el snapshot se marca `stale`. No hay sincronización entre dispositivos implementada. |
| Assets web | Cache Storage / Service Worker | Solo assets definidos; excluye `/api/`, no habilita precios offline vigentes. |
| Snapshot de FuelCheck y token | Memoria del proceso Node | Snapshot reutilizado hasta 15 min; conserva fecha real si falla refresh. Se pierde al reiniciar; no es caché compartida entre instancias. |
| Rutas OSRM | Memoria del proceso Node | Caché de una hora, hasta 100 entradas; peticiones serializadas por proceso. |
| Retos y claves registradas App Attest | SQLite en volumen configurado | Retos con caducidad; registro y contador deben sobrevivir reinicios para mantener la verificación. |

Fuentes: [store iOS](../FuelPilotIOS/FuelPilotIOS/FuelPilotModels.swift), [web](../app.js), [service worker](../sw.js), [FuelCheck](../backend/fuelcheck.ts), [mapas](../backend/maps.ts), [App Attest](../backend/app-attest.ts).

## 5. Pruebas, evidencia y limitaciones

### 5.1 Qué evidencia cubre cada capa

```mermaid
flowchart LR
    N["Node: 17 pruebas locales"] --> D["Dominio web, normalización,<br/>caché y guardas"]
    S["Swift: 4 pruebas locales"] --> M["FuelMath y vigencia"]
    U["XCTest UI: código existente"] -. "No ejecutado en esta revisión" .-> UI["Selección y Maps en simulador"]
    H["Evidencia histórica de simulador"] --> SIM["Build y capturas con fixture"]
    DEV["Dispositivo, Apple, FuelCheck real"] -. "No confirmado en esta revisión" .-> E2E["Flujo real extremo a extremo"]
```

| Evidencia | Resultado de esta revisión | Alcance real |
|---|---|---|
| `npm run typecheck` | Aprobado | Comprobación TypeScript; no prueba UI ni proveedor real. |
| `npm test` | 17/17 aprobadas | Datos sintéticos y guardas. Las pruebas de App Attest usan verificadores simulados; no certifican una atestación real de Apple. |
| `swift test` | 4/4 aprobadas | Fórmulas y caducidad de `FuelMath`; no prueba toda la app SwiftUI. |
| XCTest UI | Existen cinco casos en el árbol; **no ejecutados aquí** | Su presencia no demuestra que estén pasando ni el handoff real. |
| Evidencia histórica iOS | Builds y capturas de simulador documentados en [resultado anterior](ios-station-selection/RESULTADO.md) | Esa evidencia usa fixtures en los casos descritos y documenta pruebas interactivas pendientes; no se reejecutó aquí. |
| FuelCheck real, iPhone físico, App Attest Release, Apple Maps y CarPlay | **No confirmados en esta revisión** | Requieren ejecución en su entorno y credenciales/capacidades correspondientes. |

### 5.2 Riesgos y próximos pasos técnicos

1. **PWA bloqueada para producción:** definir identidad/autorización propia antes de ofrecer su API privada; actualmente no puede atestarse como iOS.
2. **Valor de la recomendación:** el ranking es parcial, el coste de viaje es una aproximación y la búsqueda en ruta se centra en el origen. Validar con trayectos representativos y explicar estas limitaciones al usuario.
3. **Dependencia externa y escala:** FuelCheck, MapKit y el OSRM comunitario pueden fallar o limitar llamadas. Cachés, cola y límites son por proceso; revisar coordinación y política del proveedor antes de escalar a varias instancias.
4. **Seguridad de producción:** validar App Attest real con firma Apple, HTTPS, configuración Release y volumen SQLite persistente; probar reinicios, rechazo y recuperación de clave. Evaluar controles operativos y abuso según el despliegue real.
5. **Experiencia completa:** ejecutar pruebas de UI, selección rápida, GPS denegado, caducidad, rutas fallidas y apertura de estación en un iPhone físico. Verificar explícitamente qué recibe Apple Maps y si el destino posterior necesita una solución de navegación distinta.
6. **Paridad y mantenimiento:** los motores Swift y JS son independientes; usar casos de prueba comunes de entrada/salida para detectar divergencias, sin asumir que sus rankings son idénticos en todos los empates.

## Índice de código

- Interfaz y estado iOS: [ContentView.swift](../FuelPilotIOS/FuelPilotIOS/ContentView.swift), [FuelPilotModels.swift](../FuelPilotIOS/FuelPilotIOS/FuelPilotModels.swift), [LocationManager.swift](../FuelPilotIOS/FuelPilotIOS/LocationManager.swift).
- Cálculo: [FuelMath.swift](../FuelPilotIOS/FuelPilotIOS/FuelMath.swift), [domain.js](../domain.js).
- Web: [app.js](../app.js), [sw.js](../sw.js).
- API y proveedores: [handler.ts](../backend/handler.ts), [fuelcheck.ts](../backend/fuelcheck.ts), [maps.ts](../backend/maps.ts).
- Seguridad y runtime: [app-attest.ts](../backend/app-attest.ts), [auth.ts](../backend/auth.ts), [server.ts](../backend/server.ts), [worker.ts](../backend/worker.ts).
- Pruebas: [Node](../tests/), [Swift](../tests/FuelMathTests/), [UI iOS](../FuelPilotIOSUITests/).
