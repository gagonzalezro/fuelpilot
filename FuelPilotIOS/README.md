# FuelPilot iOS

SwiftUI para iOS 17+: estaciones/precios oficiales, GPS, búsquedas MapKit, rutas, guardadas y vehículo. No incorpora un navegador, cookies ni inicio de sesión de ChatGPT Sites.

## Seguridad del servicio

En Release, `AppAttestation.swift` usa Apple App Attest: registra una clave por instalación en el llavero y firma cada petición de precios. El servidor verifica un reto de un solo uso, la aserción y su contador. Las credenciales de FuelCheck no salen del backend.

Requiere un equipo del Apple Developer Program con la capacidad **App Attest** habilitada para `com.gustavogonzalez.fuelpilot`. Un Personal Team gratuito no puede firmar esa capacidad; Xcode lo bloquea de forma explícita.

La excepción Debug requiere dos valores temporales de compilación: `FUELPILOT_SERVICE_URL` y `FUELPILOT_DEVELOPMENT_ACCESS_TOKEN`. Solo se usa para E2E en un dispositivo físico mientras `FUELPILOT_DEVELOPMENT_ALLOW_UNATTESTED_LAN=true` está activo en el backend; nunca debe ir en Release.

## iPhone

1. Conecta y desbloquea el dispositivo, acepta la confianza y habilita Developer Mode si Xcode lo solicita.
2. Abre el proyecto en Xcode, selecciona tu Team en Signing & Capabilities y tu iPhone como destino. La firma automática ya está habilitada.
3. Para el E2E Debug, inicia el backend local con la excepción temporal y compila configurando una URL que el iPhone pueda alcanzar. Si está conectado por USB, CoreDevice puede proporcionar una IPv6 privada directa; si está en la misma Wi-Fi, usa la IP LAN del Mac. Un túnel HTTPS con token efímero queda como último recurso, nunca como despliegue.
4. Ejecuta Run. El bundle ID es `com.gustavogonzalez.fuelpilot`.
5. Permite GPS o busca una zona. Selecciona combustible y estación. Verifica el destino en Apple Maps.

Una compilación Debug no prueba la firma de App Attest de producción. Para ello se necesita el equipo Apple de pago y una URL HTTPS desplegada fuera del Mac.

## CarPlay opcional

La compilación normal no solicita un entitlement de CarPlay. Puede entregar la navegación a Apple Maps.

Para la escena propia, obtener aprobación Apple para `com.apple.developer.carplay-fueling` y perfil compatible. Compilar con:

```sh
xcodebuild -project FuelPilotIOS.xcodeproj -target FuelPilotIOS \
  -configuration Debug SDKROOT=iphoneos \
  INFOPLIST_FILE=FuelPilotIOS/Info-CarPlay.plist \
  CODE_SIGN_ENTITLEMENTS=FuelPilotIOS/Entitlements.plist \
  SWIFT_ACTIVE_COMPILATION_CONDITIONS='DEBUG CARPLAY' \
  DEVELOPMENT_TEAM='<TU_TEAM>' build
```

La lista CarPlay usa el mismo store real. No contiene fixtures. La aprobación del entitlement, la firma y el comportamiento en el coche todavía requieren validación externa.

## Historial automático

Cada solicitud de navegación a una estación guarda localmente una instantánea en «Vehículo → Historial automático». Incluye la estación, preferencias y, cuando están vigentes y disponibles, precio, ruta, recomendación y referencia. Se puede exportar en CSV desde esa pantalla. La apertura de Maps no demuestra que el viaje se haya completado ni que se haya comprado combustible; los importes y litros son estimados. No se guarda un recorrido GPS. Si faltan precios vigentes o ruta, los campos correspondientes quedan vacíos.
