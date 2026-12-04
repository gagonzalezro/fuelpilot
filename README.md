# FuelPilot

Aplicación personal para comparar combustible en NSW/ACT y abrir la estación elegida en Apple Maps.

## Documentación

- [Mapa de ingeniería: arquitectura, datos, cálculo, seguridad y pruebas](docs/MAPA_INGENIERIA.md).

## Implementado

- Precios actuales desde FuelCheck, a través de un proxy. U91, P95, P98 y Diesel se filtran sin sustituciones.
- Web instalable: ubicación, selección de zona/destino en mapa, guardadas, preferencias, ida/vuelta y desvío de ruta.
- SwiftUI: búsqueda de zonas/destinos con MapKit, GPS, guardadas, preferencias, cálculo con MKDirections y navegación en Apple Maps. No hay WebView ni inicio de sesión de ChatGPT Sites.
- Comparación determinística: coste de carga más combustible del desplazamiento, con referencia explícita y hasta seis candidatos. Costco se excluye sin membresía.
- Caché del proveedor de 15 minutos; los datos antiguos no producen recomendaciones. Sin datos ficticios en la app activa.

## API segura y despliegue

```sh
npm install
cp .env.example .env
npm run build
PORT=4180 npm run dev
```

Abrir http://localhost:4180. El puerto 4173 puede estar ocupado por el prototipo anterior.

El acceso de prueba usa exclusivamente las credenciales publicadas expresamente por API NSW en **Try this API**, recuperadas en el servidor. No se incluyen en el navegador ni en el binario iOS. Para uso continuo configurar `FUELCHECK_API_KEY`, `FUELCHECK_API_SECRET` y desactivar `FUELCHECK_PUBLIC_TRIAL`.

Las rutas privadas (`/api/stations` y `/api/route`) requieren Apple App Attest en producción. El servidor emite retos de un solo uso, registra la clave pública atestada y verifica una aserción ligada al método, ruta, query y reto de cada llamada. Las credenciales de FuelCheck siguen exclusivamente en el servidor.

El runtime de producción es el servidor Node incluido en el `Dockerfile`, con volumen persistente para SQLite (`/data`) y las variables `APP_ATTEST_TEAM_ID`, `APP_ATTEST_BUNDLE_ID`, `APP_ATTEST_DATABASE_PATH` y secretos FuelCheck. El Worker de Cloudflare solo puede servir assets: rechaza deliberadamente estas APIs porque no puede verificar App Attest ni persistir los contadores de aserción.

Una cuenta gratuita de Apple no puede firmar App Attest. Para producción, usa un equipo del Apple Developer Program, habilita App Attest para `com.gustavogonzalez.fuelpilot`, configura el URL HTTPS del servidor en `FUELPILOT_SERVICE_URL` al compilar Release y conserva `APP_ATTEST_ALLOW_DEVELOPMENT=false`.

Para un iPhone físico durante desarrollo, el servidor puede habilitarse de forma explícita y temporal con `FUELPILOT_DEVELOPMENT_ALLOW_UNATTESTED_LAN=true` y un `FUELPILOT_DEVELOPMENT_ACCESS_TOKEN` único de al menos 32 caracteres. Esa excepción requiere el token, solo está compilada en Debug y no se debe ejecutar en un host de producción. El cliente web no puede usar App Attest; antes de exponer precios al PWA necesita su propio esquema de identidad y autorización.

La API descarga un snapshot estatal para todas las búsquedas y combustibles; no envía tu GPS a FuelCheck. Mantiene su fecha real de consulta si falla la actualización. Los servidores comunitarios de rutas OSRM se usan con caché y peticiones seriales, máximo una por segundo por proceso.

## Validación

```sh
npm run typecheck
npm test
swift test
node scripts/verify-live.mjs http://localhost:4180
```

La última orden hace consultas reales y requiere red; ejecútala con `FUELPILOT_DEVELOPMENT_ACCESS_TOKEN` en el entorno. Los tests unitarios usan datos sintéticos explícitos. El cálculo web está en `domain.js`; el cálculo iOS en `FuelMath.swift`, con pruebas en ambos entornos.

## iOS

Ver `FuelPilotIOS/README.md`. Necesita firma de Apple para instalar en un iPhone. La navegación con Apple Maps no requiere que FuelPilot tenga su propio entitlement de CarPlay. La escena CarPlay queda preparada aparte, pendiente de aprobación y verificación física.

El diseño anterior se conserva en `docs/prototype/` como referencia, fuera de los assets que se publican.

## Fuentes

- https://api.nsw.gov.au/Product/Index/22
- https://api.nsw.gov.au/Documentation/GenerateHar/22
- https://www.fuelcheck.nsw.gov.au/app
- https://routing.openstreetmap.de/about.html
- https://www.openstreetmap.org/copyright
