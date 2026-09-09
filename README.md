# FuelPilot

Aplicación personal para comparar combustible en NSW/ACT y abrir la estación elegida en Apple Maps.

## Implementado

- Precios actuales desde FuelCheck, a través de un proxy. U91, P95, P98 y Diesel se filtran sin sustituciones.
- Web instalable: ubicación, selección de zona/destino en mapa, guardadas, preferencias, ida/vuelta y desvío de ruta.
- SwiftUI: búsqueda de zonas/destinos con MapKit, GPS, guardadas, preferencias, cálculo con MKDirections y navegación en Apple Maps.
- Comparación determinística: coste de carga más combustible del desplazamiento, con referencia explícita y hasta seis candidatos. Costco se excluye sin membresía.
- Caché del proveedor de 15 minutos; los datos antiguos no producen recomendaciones. Sin datos ficticios en la app activa.

## Desarrollo web/API

```sh
npm install
cp .env.example .env
npm run build
PORT=4180 npm run dev
```

Abrir http://localhost:4180. El puerto 4173 puede estar ocupado por el prototipo anterior.

El acceso de prueba usa exclusivamente las credenciales publicadas expresamente por API NSW en **Try this API**, recuperadas en el servidor. No se incluyen en el navegador ni en el binario iOS. Para uso continuo configurar `FUELCHECK_API_KEY`, `FUELCHECK_API_SECRET` y desactivar `FUELCHECK_PUBLIC_TRIAL`.

La API descarga un snapshot estatal para todas las búsquedas y combustibles; no envía tu GPS a FuelCheck. Mantiene su fecha real de consulta si falla la actualización. Los servidores comunitarios de rutas OSRM se usan con caché y peticiones seriales, máximo una por segundo por proceso. La entrega es privada para uso individual, no una infraestructura para tráfico público. Para escalar, reemplazar el servicio de rutas y coordinar límites/cachés entre instancias.

## Validación

```sh
npm run typecheck
npm test
swift test
node scripts/verify-live.mjs http://localhost:4180
```

La última orden hace consultas reales y requiere red. Los tests unitarios usan datos sintéticos explícitos. El cálculo web está en `domain.js`; el cálculo iOS en `FuelMath.swift`, con pruebas en ambos entornos.

## iOS

Ver `FuelPilotIOS/README.md`. Necesita firma de Apple para instalar en un iPhone. La navegación con Apple Maps no requiere que FuelPilot tenga su propio entitlement de CarPlay. La escena CarPlay queda preparada aparte, pendiente de aprobación y verificación física.

El diseño anterior se conserva en `docs/prototype/` como referencia, fuera de los assets que se publican.

## Fuentes

- https://api.nsw.gov.au/Product/Index/22
- https://api.nsw.gov.au/Documentation/GenerateHar/22
- https://www.fuelcheck.nsw.gov.au/app
- https://routing.openstreetmap.de/about.html
- https://www.openstreetmap.org/copyright
